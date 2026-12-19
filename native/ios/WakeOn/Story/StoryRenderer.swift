import MetalKit

/// Draws the book with Metal, on screen or into the film, and looks after its pictures.
@MainActor
final class StoryRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private struct Picture { var texture: MTLTexture; var since: Double }
    private var pictures: [String: Picture] = [:]
    private var asked: Set<String> = []
    static let format = MTLPixelFormat.bgra8Unorm
    /// Seconds a picture takes to fade in.
    static let fade = 1.2

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "storyVertex")
        d.fragmentFunction = library.makeFunction(name: "storyFragment")
        let color = d.colorAttachments[0]!
        color.pixelFormat = Self.format
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    /// How much of a picture shows, fading in from when it was ready.
    func shown(_ key: String, now: Double) -> Double {
        pictures[key].map { StoryStage.ease((now - $0.since) / Self.fade) } ?? 0
    }

    func has(_ key: String) -> Bool { pictures[key] != nil }

    /// `still`: no fade, for words that change while they show.
    func set(_ key: String, _ image: CGImage?, still: Bool = false) {
        guard let image, let canvas = StoryArt.canvas(image.width, image.height) else { return }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: image.width, height: image.height, mipmapped: true)
        d.usage = .shaderRead
        guard let data = canvas.data, let texture = device.makeTexture(descriptor: d) else { return }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: image.width * 4)
        if let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        pictures[key] = Picture(texture: texture, since: still ? -.infinity : CACurrentMediaTime())
    }

    /// Makes everything the book needs that isn't there yet, the globes first.
    /// `progress`: 0…1.
    func prepare(_ book: StoryBook, progress: (Double) -> Void = { _ in }) async {
        for (key, image) in [("garland", StoryArt.garland), ("tree", StoryArt.tree)] where !has(key) {
            set(key, await Task.detached(priority: .userInitiated) { image() }.value)
        }
        words(book)
        let globes = book.pages.map(\.main), small = globes + book.pages.flatMap { $0.photos.dropFirst() }
        let total = Double(globes.count + small.count)
        var done = 0.0
        for id in globes where !Task.isCancelled {
            if asked.insert("main-\(id)").inserted {
                if let globe = await StoryArt.globe(id) {
                    set("main-\(id)", globe.photo)
                    set("cut-\(id)", globe.people)
                } else {
                    asked.remove("main-\(id)")
                }
            }
            done += 1
            progress(done / total)
        }
        for id in small where !Task.isCancelled {
            if asked.insert("small-\(id)").inserted {
                if let image = await StoryArt.small(id) { set("small-\(id)", image) } else { asked.remove("small-\(id)") }
            }
            done += 1
            progress(done / total)
        }
    }

    private var written: [String: String] = [:]

    /// Draws the words that changed.
    func words(_ book: StoryBook) {
        func write(_ key: String, _ text: String, _ image: () -> CGImage?) {
            guard written[key] != text else { return }
            let first = written.updateValue(text, forKey: key) == nil
            set(key, image(), still: !first)
        }
        write("cover", book.title + "\n" + book.dedication) { StoryArt.cover(book) }
        write("letter", book.letter) { StoryArt.letter(book.letter) }
        write("plate-year", "\(book.year)") { StoryArt.plate("\(book.year)") }
        for page in book.pages {
            write("line-\(page.month)", page.line) { StoryArt.line(page.line) }
            write("plate-\(page.month)", page.name) { StoryArt.plate(page.name) }
        }
    }

    /// Nil when there's nothing to draw into.
    func encode(_ draws: [StoryDraw], to pass: MTLRenderPassDescriptor, height: Double) -> MTLCommandBuffer? {
        let sprites = draws.map(\.sprite)
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass),
              let data = device.makeBuffer(bytes: sprites, length: MemoryLayout<StorySprite>.stride * sprites.count) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(data, offset: 0, index: 0)
        var h = Float(height)
        encoder.setVertexBytes(&h, length: 4, index: 1)
        // Runs that share a picture go together.
        var start = 0
        while start < draws.count {
            var end = start + 1
            while end < draws.count, draws[end].texture == draws[start].texture { end += 1 }
            let texture = draws[start].texture.flatMap { pictures[$0]?.texture } ?? blank
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: end - start, baseInstance: start)
            start = end
        }
        encoder.endEncoding()
        return buffer
    }

    /// Clear, for sprites without a picture.
    private lazy var blank: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: 1, height: 1, mipmapped: false)
        let texture = device.makeTexture(descriptor: d)
        var zero: UInt32 = 0
        texture?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
        return texture
    }()
}
