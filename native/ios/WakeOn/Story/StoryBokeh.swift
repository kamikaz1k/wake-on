import Metal

/// Ornaments out of focus, for less work than averaging them lit at 64 points a pixel
/// (`storyFragment` case 19). Each is lit once, sharp, into its place in a picture of them all, and
/// case 23 averages that picture instead: the same light, as a lookup. With one near ornament on
/// a page this took the iPhone 17 Pro's GPU 5 of a frame's 19.5 ms.
final class StoryBokeh {
    static let side = 1024
    private let device: MTLDevice, pipeline: MTLRenderPipelineState
    /// Two, for a frame to be drawn into one while the GPU may still read the last from the other.
    private var atlases: [MTLTexture] = [], turn = 0

    init?(device: MTLDevice) {
        guard let library = device.makeDefaultLibrary() else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "storyAtlasVertex")
        d.fragmentFunction = library.makeFunction(name: "storyBaubleSharp")
        d.colorAttachments[0].pixelFormat = .rgba16Float
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        (self.device, self.pipeline) = (device, pipeline)
    }

    /// How many texels across an ornament's tile (0…1), at `blur`, for its blur to look as before:
    /// the samples then fall a texel or so apart, where case 19 reads a level as coarse as that.
    static func width(blur: Double, pixels: Double) -> Int {
        let disc = blur * 0.2 / 2.2
        return max(8, Int(min(pixels, 4.52 / disc, 512).rounded(.up)))
    }

    /// `draws` with the blurred ornaments lit into the picture by `commands`, and drawn from it.
    /// Those that don't fit stay as they were. `width`: the screen's, in pixels.
    func prepare(_ draws: [StoryDraw], width: Int, picture: (String?) -> MTLTexture, ornament: MTLTexture, rooms: MTLTexture,
                 into commands: MTLCommandBuffer) -> (draws: [StoryDraw], atlas: MTLTexture?) {
        let blurred = draws.indices.filter { draws[$0].sprite.look.y == StorySprite.Kind.crystal.rawValue && draws[$0].sprite.clip.x > 0.01 }
        guard !blurred.isEmpty else { return (draws, nil) }
        if atlases.isEmpty {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Self.side, height: Self.side, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            atlases = (0..<2).compactMap { _ in device.makeTexture(descriptor: d) }
            guard atlases.count == 2 else { atlases = []; return (draws, nil) }
        }
        turn = (turn + 1) % 2
        let atlas = atlases[turn]
        // Shelves, top down.
        var out = draws, x = 0, y = 0, shelf = 0, lit: [StorySprite] = []
        for i in blurred {
            let s = draws[i].sprite
            let w = Self.width(blur: Double(s.clip.x), pixels: Double(s.place.z) * 2 * Double(width) / 1.2), h = Int((Double(w) * 2.8 / 2.2).rounded(.up))
            if x + w > Self.side { (x, y, shelf) = (0, y + shelf + 2, 0) }
            guard y + h <= Self.side, w <= Self.side else { continue }
            let rect = SIMD4(Float(x), Float(y), Float(w), Float(h)) / Float(Self.side)
            var sharp = s
            sharp.place = rect
            // How far a pixel goes across its tile on the screen: its edges are as soft as they'd be there.
            sharp.clip.z = 1.2 / max(s.place.w * 2 * Float(width), 1)
            lit.append(sharp)
            out[i].sprite.look.y = StorySprite.Kind.lens.rawValue
            out[i].sprite.color = rect
            out[i].texture = Self.key
            (x, shelf) = (x + w + 2, max(shelf, h))
        }
        guard !lit.isEmpty else { return (draws, nil) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = atlas
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        #if DEBUG
        GPUPasses.shared?.attach(pass, "lens")
        #endif
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return (draws, nil) }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(ornament, index: 2)
        encoder.setFragmentTexture(rooms, index: 3)
        var n = 0
        for i in blurred where out[i].texture == Self.key {
            var sprite = lit[n]
            n += 1
            encoder.setVertexBytes(&sprite, length: MemoryLayout<StorySprite>.stride, index: 0)
            encoder.setFragmentTexture(picture(draws[i].texture), index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        return (out, atlas)
    }

    /// What the swapped ornaments' `texture` says.
    static let key = "lens"
}
