import ImageIO
import Metal

/// The book's trim, made ahead of time by scripts/trim (Resources/Globes/trim.globe): the fir
/// garland and the tree's page as Blender drew them, with their lights apart so they can come on,
/// the blown-glass ornament a photo hangs in, and cut crystal (the snowflakes and the star)
/// traced into tables the shader looks things up in.
enum StoryTrim {
    /// The pictures `StoryRenderer` draws by these names. Slow: call it off the main thread.
    static func textures(device: MTLDevice) throws -> [String: MTLTexture] {
        let file = try GlobeFile("trim")
        func size(_ name: String) throws -> (w: Int, h: Int) {
            guard let part = file.parts[name] else { throw GlobeFile.Failure.damaged(name) }
            return (part.w, part.h)
        }
        /// A photograph, with `alpha` beside it when it has holes.
        func photo(_ name: String, alpha: String? = nil) throws -> MTLTexture {
            let (w, h) = try size(name)
            guard let source = CGImageSourceCreateWithData(try file.data(name) as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let canvas = StoryArt.canvas(w, h), let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) else { throw GlobeFile.Failure.damaged(name) }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let alpha {
                try file.data(alpha).withUnsafeBytes { (cover: UnsafeRawBufferPointer) in
                    for i in 0..<w * h {
                        let a = cover[i]
                        // The colour is already over black; never more of it than there's cover.
                        for c in 0..<3 { pixels[i * 4 + c] = min(pixels[i * 4 + c], a) }
                        pixels[i * 4 + 3] = a
                    }
                }
            }
            guard let texture = GlobeInside.texture(device, Data(bytesNoCopy: pixels, count: w * h * 4, deallocator: .none), w, h, .bgra8Unorm) else { throw GlobeFile.Failure.damaged(name) }
            return texture
        }
        func table(_ name: String, _ format: MTLPixelFormat, bytes: Int) throws -> MTLTexture {
            let (w, h) = try size(name)
            guard let texture = GlobeInside.texture(device, try file.data(name), w, h, format, bytes: bytes) else { throw GlobeFile.Failure.damaged(name) }
            return texture
        }
        return ["garland": try photo("garland", alpha: "garlandAlpha"), "garland-lights": try photo("garlandLights"),
                "scene": try photo("scene"), "scene-lights": try photo("sceneLights"), "scene-star": try photo("sceneStar"),
                "crystal": try table("crystal", .rgba8Unorm, bytes: 4), "ornament": try photo("ornament", alpha: "ornamentAlpha"),
                "rooms": try table("rooms", .rgba8Unorm, bytes: 4)]
    }
}

extension GlobeStyle {
    /// How the room's light falls on the garland: its colour, how much shadow the wall shows
    /// behind it, and how strong the fairy lights look in it.
    var trim: (light: SIMD3<Float>, shadow: Double, lamps: Double) {
        switch self {
        case .ormolu: (SIMD3(1.00, 0.92, 0.80), 0.34, 1)
        case .hearth: (SIMD3(0.98, 0.84, 0.68), 0.34, 1)
        case .palace: (SIMD3(0.74, 0.84, 1.00), 0.30, 1)
        case .delft: (SIMD3(1.10, 1.10, 1.07), 0.30, 0.6)
        case .classic: Self.night
        }
    }
    /// How bright the room is that clear glass mirrors all over, against the picture's own.
    var veil: Double {
        switch self {
        case .delft: 0.9
        case .ormolu: 0.30
        case .hearth, .palace: 0.26
        case .classic: 0.16
        }
    }
    /// Out of doors at dusk, which is also where the tree stands.
    static let night = (light: SIMD3<Float>(0.60, 0.72, 0.98), shadow: 0.0, lamps: 1.15)
    /// Which of the rooms in the "rooms" picture lights the crystal. As `ROOMS` in scripts/trim/crystal.js.
    var room: Double { Double([GlobeStyle.ormolu, .hearth, .palace, .delft, .classic].firstIndex(of: self) ?? 0) }
    /// Caps and wire: gold in the warm rooms, silver in the cool ones.
    var gilt: Bool { self == .ormolu || self == .hearth || self == .classic }
}
