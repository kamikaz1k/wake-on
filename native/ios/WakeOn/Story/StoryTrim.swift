import ImageIO
import Metal

/// The book's trim, made ahead of time by scripts/trim (Resources/Globes/trim.globe): the fir
/// garland and the tree's page as Blender drew them, with their lights apart so they can come on,
/// the five ornaments a photo can hang in, and cut crystal (the snowflakes and the star)
/// traced into tables the shader looks things up in.
enum StoryTrim {
    /// The tree that's in the file (scripts/trim/looks.js chose it): where on its page the star
    /// and the ends of boughs to hang things from are, and the part there's a finer picture of.
    struct Tree: Decodable { var star: [Double], foot: [Double], hooks: [[Double]], detail: [Double]? }
    /// A dressed garland (arrange.js): its picture's height over its width, and how low it reaches
    /// at every hundredth of a screen from the page's middle out. A plain swag has none.
    struct Garland: Decodable { var shape: Double, under: [Double] }
    private struct Told: Decodable { var tree: Tree?, garland: Garland? }
    private static let told = (try? GlobeFile("trim")).flatMap { try? JSONDecoder().decode(Told.self, from: $0.json) }
    static let tree = told?.tree, garland = told?.garland
    /// Whether the file has that finer picture.
    static let fine = ((try? GlobeFile("trim"))?.parts["sceneDetail"]) != nil
    /// The tree alone, much finer, for looking closer (`StoryZoom`). Large and slow: off the main thread, and only when wanted.
    static func detail() -> CGImage? {
        guard let file = try? GlobeFile("trim"), let data = try? file.data("sceneDetail"), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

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
        // What can stand at the top of the tree; one that's missing leaves the crystal star there.
        var all = ["garland": try photo("garland", alpha: "garlandAlpha"), "garland-lights": try photo("garlandLights"), "garland-rim": try photo("garlandRim"),
                "garland-far": try photo("garlandFar", alpha: "garlandFarAlpha"), "garland-far-lights": try photo("garlandFarLights"),
                "scene": try photo("scene"), "scene-lights": try photo("sceneLights"), "scene-star": try photo("sceneStar"),
                "crystal": try table("crystal", .rgba8Unorm, bytes: 4), "ornament": try photo("ornament", alpha: "ornamentAlpha"),
                "rooms": try table("rooms", .rgba8Unorm, bytes: 4)]
        for name in TreeTop.allCases.compactMap(\.picture) where file.parts[name] != nil { all[name] = try photo(name, alpha: name + "-alpha") }
        return all
    }
}

extension GlobeStyle {
    /// How the room's light falls on the garland: the colour of the lamp in front, the colour of
    /// the room's own light, which comes from behind and catches the needles round its edge, and
    /// how strong the fairy lights look in it. The garland hangs across the room, well clear of
    /// the far wall, so it throws no shadow there.
    var trim: (light: SIMD3<Float>, rim: SIMD3<Float>, lamps: Double) {
        switch self {
        case .ormolu: (SIMD3(0.98, 0.90, 0.78), SIMD3(0.50, 0.36, 0.22), 1)
        case .hearth: (SIMD3(0.96, 0.82, 0.66), SIMD3(0.48, 0.30, 0.15), 1)
        case .palace: (SIMD3(0.74, 0.84, 1.00), SIMD3(0.32, 0.42, 0.62), 1)
        case .delft: (SIMD3(1.06, 1.06, 1.03), SIMD3(0.75, 0.75, 0.72), 0.6)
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
    static let night = (light: SIMD3<Float>(0.60, 0.72, 0.98), rim: SIMD3<Float>(0.30, 0.42, 0.75), lamps: 1.15)
    /// Which of the rooms in the "rooms" picture lights the crystal. As `ROOMS` in scripts/trim/crystal.js.
    var room: Double { Double([GlobeStyle.ormolu, .hearth, .palace, .delft, .classic].firstIndex(of: self) ?? 0) }
    /// Caps and wire: gold in the warm rooms, silver in the cool ones.
    var gilt: Bool { self == .ormolu || self == .hearth || self == .classic }
}
