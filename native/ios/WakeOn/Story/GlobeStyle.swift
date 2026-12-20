import Foundation
import MetalKit
import UIKit

/// How the book's snow globe looks. `classic` is the painted one among the hills; the others are
/// baked by scripts/globes/bake.js and drawn by `GlobeScene`.
enum GlobeStyle: String, Codable, CaseIterable, Identifiable {
    case classic, ormolu, hearth, palace, delft
    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: "Winter Hills"
        case .ormolu: "Gold"
        case .hearth: "Walnut"
        case .palace: "Blue Enamel"
        case .delft: "Porcelain"
        }
    }

    /// For the words, which lie on the table. Only porcelain stands on something pale.
    var ink: SIMD3<Float> { self == .delft ? StoryStage.rgb(0x1B2C55) : StoryStage.rgb(0xFFF3DC) }
    var pale: Bool { self == .delft }

    /// How high the ball's middle is above the table, in its radii: each stand has its own height.
    var rise: Double {
        switch self {
        case .classic: 0
        case .ormolu: 1.8
        case .hearth: 1.7
        case .palace: 2.06
        case .delft: 1.92
        }
    }

    fileprivate var font: String {
        switch self {
        case .hearth: "Copperplate-Bold"
        case .palace: "Didot-Bold"
        default: "SnellRoundhand-Bold"
        }
    }
}

/// A baked file: a list of its parts, then the parts.
struct GlobeFile {
    struct Part: Decodable { var at: Int, length: Int, bytes: Int, w: Int, h: Int, scale: Float }
    private struct Parts: Decodable { var parts: [String: Part] }
    enum Failure: Error { case damaged(String) }
    let json: Data
    let parts: [String: Part]
    private let body: Data

    init(_ name: String) throws {
        guard let url = Bundle.main.url(forResource: name, withExtension: "globe") else { throw Failure.damaged(name) }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let length = Int(data.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        json = data.subdata(in: 4..<4 + length)
        body = data.subdata(in: 4 + length..<data.count)
        parts = try JSONDecoder().decode(Parts.self, from: json).parts
    }

    func data(_ name: String) throws -> Data {
        guard let part = parts[name] else { throw Failure.damaged(name) }
        let data = try (body.subdata(in: part.at..<part.at + part.length) as NSData).decompressed(using: .zlib) as Data
        guard data.count == part.bytes else { throw Failure.damaged(name) }
        return data
    }
}

/// One design, as the GPU wants it.
struct GlobeDesign {
    struct Material: Decodable { var alb, patina, wearCol: [Float]; var metal, rough, coat, coatRough, patinaAmt, wear, aniso, roughVar, grain: Float }
    struct Table: Decodable { var kind: Float; var a, b: [Float]; var rough, spec, dof: Float }
    struct Info: Decodable {
        struct Plate: Decodable { var mat: Material; var r, y0, y1, half, slope, pxu: Float }
        struct Body: Decodable { var mat: Material; var rep, length: Float }
        struct Feet: Decodable { var mat: Material }
        struct Lights: Decodable { var dir, col: [Float]; var bokehR: Float }
        struct Text: Decodable { var size, spacing, ty, coat: Double; var upper, oval: Bool; var ink: String }
        var yc, height, footR, collarY: Float
        var plate: Plate, body: Body, feet: Feet?, lights: Lights, text: Text, table: Table
        var tableLight, keyDir, keyCol, rim, baseCol, glow, key, amb, mix, glitter: [Float]
        var emis, glassRefl, exposure, bloom: Float
    }

    /// Matches `GlobeM` in GlobeShaders.metal.
    struct Uniforms { var alb, patina, wear, a, b, c, plate, grid, ink: SIMD4<Float> }
    struct Part {
        var uniforms: Uniforms
        var shape: MTLBuffer, index: MTLBuffer
        var relief, color, material: MTLTexture?
    }

    let style: GlobeStyle
    let info: Info
    let body: Part, plate: Part, feet: Part?
    let room, background, caustic: MTLTexture
    /// Direction and size, colour and size of disc, for each small light.
    let lights: [SIMD4<Float>]
    /// The room behind the table, as a camera sees it. Without it, a plain blur of `room`.
    let plates: GlobeRoom?
    var parts: [Part] { [body, plate] + (feet.map { [$0] } ?? []) }

    init(_ style: GlobeStyle, device: MTLDevice) throws {
        let file = try GlobeFile(style.rawValue)
        info = try JSONDecoder().decode(Info.self, from: file.json)
        self.style = style
        func texture(_ name: String, _ format: MTLPixelFormat, _ stride: Int, levels: [String] = []) throws -> MTLTexture {
            let names = levels.isEmpty ? [name] : levels, first = file.parts[names[0]]!
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: first.w, height: first.h, mipmapped: false)
            d.mipmapLevelCount = names.count
            guard let texture = device.makeTexture(descriptor: d) else { throw GlobeFile.Failure.damaged(name) }
            for (level, name) in names.enumerated() {
                let part = file.parts[name]!
                try file.data(name).withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, part.w, part.h), mipmapLevel: level, withBytes: $0.baseAddress!, bytesPerRow: part.w * stride) }
            }
            return texture
        }
        /// With mips, so the ornament doesn't sparkle.
        func mipped(_ name: String, _ format: MTLPixelFormat) throws -> MTLTexture {
            let part = file.parts[name]!, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: part.w, height: part.h, mipmapped: true)
            guard let texture = device.makeTexture(descriptor: d), let queue = device.makeCommandQueue(), let commands = queue.makeCommandBuffer(),
                  let blit = commands.makeBlitCommandEncoder() else { throw GlobeFile.Failure.damaged(name) }
            try file.data(name).withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, part.w, part.h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: part.w * 4) }
            if texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
            blit.endEncoding()
            commands.commit()
            return texture
        }
        func buffer(_ data: Data) throws -> MTLBuffer {
            guard let buffer = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { throw GlobeFile.Failure.damaged("buffer") }
            return buffer
        }
        func grid(_ nu: Int, _ nv: Int) throws -> MTLBuffer {
            var index: [UInt32] = []
            index.reserveCapacity(nu * nv * 6)
            for j in 0..<nv { for i in 0..<nu {
                let a = UInt32(j * (nu + 1) + i), c = a + UInt32(nu + 1)
                index += [a, a + 1, c, a + 1, c + 1, c]
            } }
            return try index.withUnsafeBytes { try buffer(Data($0)) }
        }
        func uniforms(_ m: Material, textured: Bool, plate: Bool) -> Uniforms {
            Uniforms(alb: Self.v(m.alb, m.metal), patina: Self.v(m.patina, m.rough), wear: Self.v(m.wearCol, m.coat),
                     a: SIMD4(m.coatRough, m.patinaAmt, m.wear, m.aniso), b: SIMD4(m.roughVar, m.grain, textured ? 1 : 0, plate ? 1 : 0),
                     c: .zero, plate: .zero, grid: .zero, ink: .zero)
        }
        let (nu, nv) = (420, file.parts["profile"]!.w - 1)
        var b = uniforms(info.body.mat, textured: true, plate: false)
        b.c = SIMD4(file.parts["relief"]!.scale, info.body.rep, info.body.length, 0)
        b.grid = SIMD4(Float(nu), Float(nv), 0, 0)
        body = Part(uniforms: b, shape: try buffer(file.data("profile")), index: try grid(nu, nv),
                    relief: try mipped("relief", .rg16Snorm), color: try mipped("color", .rgba8Unorm), material: try mipped("material", .rgba8Unorm))
        let p = info.plate, size = file.parts["plateRelief"]!
        var q = uniforms(p.mat, textured: true, plate: true)
        q.c = SIMD4(size.scale, Float(size.w) / p.pxu, Float(size.h) / p.pxu, 0)
        q.plate = SIMD4(p.r, p.y0, p.y1, p.half)
        q.grid = SIMD4(160, 64, p.slope, 0)
        let ink = StoryStage.rgb(UInt32(info.text.ink.dropFirst(), radix: 16) ?? 0)
        q.ink = SIMD4(pow(ink.x, 2.2), pow(ink.y, 2.2), pow(ink.z, 2.2), Float(info.text.coat))
        plate = Part(uniforms: q, shape: body.shape, index: try grid(160, 64),
                     relief: try mipped("plateRelief", .rg16Snorm), color: try mipped("plateColor", .rgba8Unorm), material: try mipped("plateMaterial", .rgba8Unorm))
        feet = try info.feet.map { Part(uniforms: uniforms($0.mat, textured: false, plate: false), shape: try buffer(file.data("feet")), index: try buffer(file.data("feetIndex"))) }
        room = try texture("room", .rgb9e5Float, 4, levels: (0...6).map { "room\($0)" })
        background = try texture("background", .rgb9e5Float, 4)
        // Single floats can't be filtered everywhere: halves.
        let floats = try file.data("caustic").withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: 128, height: 96, mipmapped: false)
        guard let c = device.makeTexture(descriptor: d) else { throw GlobeFile.Failure.damaged("caustic") }
        floats.map { Float16($0) }.withUnsafeBytes { c.replace(region: MTLRegionMake2D(0, 0, 128, 96), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 256) }
        caustic = c
        let l = info.lights
        var lights: [SIMD4<Float>] = []
        for i in stride(from: 0, to: l.dir.count, by: 4) {
            lights.append(SIMD4(l.dir[i], l.dir[i + 1], l.dir[i + 2], l.dir[i + 3]))
            lights.append(SIMD4(l.col[i], l.col[i + 1], l.col[i + 2], l.col[i + 3]))
        }
        self.lights = lights
        plates = try? GlobeRoom(style, device: device)
    }

    static func v(_ a: [Float], _ w: Float) -> SIMD4<Float> { SIMD4(a[0], a[1], a[2], w) }

    /// The words for the plate, white on black, the right way up.
    func engraving(_ words: String) -> CGImage? {
        let text = info.text, w = CGFloat(plate.color!.width), h = CGFloat(plate.color!.height), words = text.upper ? words.uppercased() : words
        var size = h * text.size
        func line() -> NSAttributedString {
            NSAttributedString(string: words, attributes: [.font: UIFont(name: style.font, size: size) ?? .boldSystemFont(ofSize: size),
                                                           .foregroundColor: UIColor.white, .kern: size * text.spacing])
        }
        let most = w * (text.oval ? (text.upper ? 0.56 : 0.62) : 0.7)
        if line().size().width > most { size *= most / line().size().width }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
            let line = line(), box = line.size()
            line.draw(at: CGPoint(x: (w - box.width + size * text.spacing) / 2, y: h * text.ty - box.height / 2))
        }.cgImage
    }
}

/// The room the globe's table stands in, far out of focus: path-traced by scripts/trim/room.js
/// through the book's lens (`StoryLens`) and packed by rooms.js into plates.globe. Two plates, the
/// far wall and what stands in the middle of the room, pass at their own speeds as the pages
/// turn; the small lamps are a list, each drawn as the disc the lens makes of it.
struct GlobeRoom {
    /// A plate: how far away what's on it is (metres), the tangents its sides are at, and the
    /// light of its white.
    struct Plate: Decodable { var depth, from, to, scale: Float }
    struct Info: Decodable {
        /// Where the camera stood along its walk, the tangents of the plates' top and bottom, the
        /// eye's height; the lens: how far it's focused, a screen's width there, its `StoryLens.aperture`.
        var at, top, bottom, eye, focus, width, aperture: Float
        var wall, mid: Plate
        /// Eight numbers a lamp: x, how far, height, how far its plate is; red, green, blue, how much is cut off.
        var lamps: [Float]
    }
    private struct Rooms: Decodable { var rooms: [String: Info] }
    let info: Info
    let wall, mid: MTLTexture
    /// The wall's lamps first, then those in the middle of the room.
    let lamps: MTLBuffer?
    let count: (wall: Int, mid: Int)

    init(_ style: GlobeStyle, device: MTLDevice) throws {
        let file = try GlobeFile("plates"), name = style.rawValue
        guard let info = try JSONDecoder().decode(Rooms.self, from: file.json).rooms[name] else { throw GlobeFile.Failure.damaged(name) }
        self.info = info
        /// A JPEG's pixels, four bytes each.
        func pixels(_ part: String) throws -> (Data, Int, Int) {
            guard let size = file.parts[part], let source = CGImageSourceCreateWithData(try file.data(part) as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let canvas = StoryArt.canvas(size.w, size.h), let data = canvas.data else { throw GlobeFile.Failure.damaged(part) }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: size.w, height: size.h))
            return (Data(bytes: data, count: size.w * size.h * 4), size.w, size.h)
        }
        func texture(_ part: String, alpha: String? = nil) throws -> MTLTexture {
            var (data, w, h) = try pixels(part)
            if let alpha {
                let cover = try pixels(alpha).0
                for i in 0..<w * h { data[i * 4 + 3] = cover[i * 4 + 1] }
            }
            guard let texture = GlobeInside.texture(device, data, w, h, .bgra8Unorm) else { throw GlobeFile.Failure.damaged(part) }
            return texture
        }
        wall = try texture(name + "Wall")
        mid = try texture(name + "Mid", alpha: name + "MidAlpha")
        var rows = stride(from: 0, to: info.lamps.count - 7, by: 8).map { i in (SIMD4(info.lamps[i], info.lamps[i + 1], info.lamps[i + 2], info.lamps[i + 3]), SIMD4(info.lamps[i + 4], info.lamps[i + 5], info.lamps[i + 6], info.lamps[i + 7])) }
        let far = rows.filter { $0.0.w == info.wall.depth }, near = rows.filter { $0.0.w != info.wall.depth }
        rows = far + near
        count = (far.count, near.count)
        lamps = rows.isEmpty ? nil : rows.flatMap { [$0.0, $0.1] }.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
    }

    /// For the shaders: `GlobeRoomU`. `along`: how far the camera has walked, in screen widths. `eye`: its height, metres.
    func uniforms(along: Double, eye: Float) -> [SIMD4<Float>] {
        [SIMD4(info.at, info.top, info.bottom, info.eye), SIMD4(info.focus, info.width, info.aperture, Float(along) * info.width),
         SIMD4(info.wall.depth, info.wall.from, info.wall.to, info.wall.scale), SIMD4(info.mid.depth, info.mid.from, info.mid.to, info.mid.scale), SIMD4(eye, 0, 0, 0)]
    }
    /// A ball's radius in metres: the globe is as large beside the room as it is on the screen.
    var radius: Float { info.width * 0.36 }
    /// The table top's height.
    static let table: Float = 0.75
}

/// What stands in the ball for one photo: the trees and lamp every globe has, the photo on an
/// arched card, and its people in front of it. Layers go from the back to the front.
struct GlobeInside {
    struct Layer { var z: Float, thick: Float, rect: SIMD4<Float>, texture: MTLTexture, glow: MTLTexture? = nil, card = false, photo = false }
    var layers: [Layer]
    /// Where snow can lie on someone's head and shoulders: how high, and whether it's there at all.
    var top: MTLTexture

    /// The part every globe shares.
    struct Trees {
        struct Info: Decodable {
            struct Layer: Decodable { var name: String, z: Float, rect: [Float], thick: Float, tops: [Float] }
            struct Lamp: Decodable { var pos, col: [Float], r: Float }
            var layers: [Layer], lights: [Lamp]
        }
        let info: Info
        let layers: [Layer]
        /// Their outlines, for snow to lie on.
        var walls: [(z: Float, thick: Float, tops: [Float])] { info.layers.map { ($0.z, $0.thick, $0.tops) } }
        var lamps: [(SIMD4<Float>, SIMD4<Float>)] { info.lights.map { (GlobeDesign.v($0.pos, $0.r), GlobeDesign.v($0.col, 0)) } }

        init(device: MTLDevice) throws {
            let file = try GlobeFile("theatre"), info = try JSONDecoder().decode(Info.self, from: file.json)
            func texture(_ name: String) throws -> MTLTexture {
                let part = file.parts[name]!
                guard let texture = GlobeInside.texture(device, try file.data(name), part.w, part.h, .rgba8Unorm) else { throw GlobeFile.Failure.damaged(name) }
                return texture
            }
            self.info = info
            layers = try info.layers.map { Layer(z: $0.z, thick: $0.thick, rect: SIMD4($0.rect[0], $0.rect[1], $0.rect[2], $0.rect[3]), texture: try texture($0.name), glow: try texture($0.name + "Glow")) }
        }
    }

    static func texture(_ device: MTLDevice, _ data: Data, _ w: Int, _ h: Int, _ format: MTLPixelFormat, bytes: Int = 4) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: true)
        guard let texture = device.makeTexture(descriptor: d), let commands = device.makeCommandQueue()?.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return nil }
        data.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * bytes) }
        if texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
        commands.commit()
        return texture
    }

    static func texture(_ device: MTLDevice, _ image: CGImage) -> MTLTexture? {
        guard let canvas = StoryArt.canvas(image.width, image.height) else { return nil }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return canvas.data.flatMap { texture(device, Data(bytes: $0, count: image.width * image.height * 4), image.width, image.height, .bgra8Unorm) }
    }

    static let personAt = (z: Float(0.14), thick: Float(0.04))
    static let person = SIMD4<Float>(-0.69, -0.73, 1.38, 1.38)

    /// `photo` nil: a blank card, until there is one.
    init?(photo: CGImage?, people: CGImage?, trees: Trees, device: MTLDevice) {
        // With nobody to stand in front, the photo itself comes forward.
        let alone = photo != nil && people == nil, rect: SIMD4<Float> = alone ? SIMD4(-0.80, -0.72, 1.60, 1.48) : SIMD4(-0.87, -0.72, 1.74, 1.60)
        guard let card = StoryArt.card(photo, shape: CGFloat(rect.w / rect.z)).flatMap({ Self.texture(device, $0) }) else { return nil }
        layers = trees.layers + [Layer(z: alone ? -0.16 : -0.50, thick: 0.02, rect: rect, texture: card, card: true, photo: true)]
        var tops = trees.walls
        if let people, let texture = Self.texture(device, people) {
            layers.append(Layer(z: Self.personAt.z, thick: Self.personAt.thick, rect: Self.person, texture: texture, photo: true))
            tops.append((Self.personAt.z, Self.personAt.thick, Self.tops(people)))
        }
        layers.sort { $0.z < $1.z }
        guard let top = Self.texture(Self.walls(tops), device: device) else { return nil }
        self.top = top
    }

    /// The cut-out's top edge, for 256 places across the ball; -9 where there's nobody.
    static func tops(_ people: CGImage) -> [Float] {
        let n = 256
        guard let canvas = StoryArt.canvas(n, n) else { return [] }
        canvas.draw(people, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return tops { column in (0..<n).first { data[($0 * n + Int(column * Float(n))) * 4 + 3] > 128 }.map { Float($0) / Float(n) } }
    }

    /// `highest`: how far down the picture (0…1) the first of them is, that far across it.
    static func tops(_ highest: (Float) -> Float?) -> [Float] {
        (0..<256).map { i in
            let u = ((Float(i) + 0.5) / 128 - 1 - person.x) / person.z
            guard u >= 0, u < 1 else { return -9 }
            return highest(u).map { person.y + person.w * (1 - $0) } ?? -9
        }
    }

    /// Thin walls with the layers' outlines, seen from above.
    static func walls(_ tops: [(z: Float, thick: Float, tops: [Float])], on map: [SIMD2<Float>]? = nil, rows: Range<Int> = 0..<256) -> [SIMD2<Float>] {
        let n = 256
        var map = map ?? [SIMD2<Float>](repeating: .zero, count: n * n)
        for j in rows {
            let z = (Float(j) + 0.5) / 128 - 1
            for wall in tops where abs(z - wall.z) < wall.thick && wall.tops.count == n {
                for i in 2..<n - 2 {
                    let x = (Float(i) + 0.5) / 128 - 1, t = wall.tops[i], l = wall.tops[i - 2], r = wall.tops[i + 2]
                    // Snow doesn't hold on anything steep.
                    if t > max(ground(x, z), map[j * n + i].x * map[j * n + i].y - 9 * (1 - map[j * n + i].y)), l > -8, r > -8, abs(r - l) < 0.05 { map[j * n + i] = SIMD2(t, 1) }
                }
            }
        }
        return map
    }

    /// People with this outline, where `map` has only the trees, in a texture that had others.
    static func place(_ people: [Float], on map: [SIMD2<Float>], in texture: MTLTexture) {
        let n = 256, rows = Int((personAt.z - personAt.thick + 1) * 128) - 1..<Int((personAt.z + personAt.thick + 1) * 128) + 2
        let map = walls([(personAt.z, personAt.thick, people)], on: map, rows: rows)
        map.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, rows.lowerBound, n, rows.count), mipmapLevel: 0, withBytes: $0.baseAddress! + rows.lowerBound * n * 8, bytesPerRow: n * 8) }
    }

    static func texture(_ map: [SIMD2<Float>], device: MTLDevice) -> MTLTexture? {
        let n = 256, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: n, height: n, mipmapped: false)
        let texture = device.makeTexture(descriptor: d)
        map.withUnsafeBytes { texture?.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 8) }
        return texture
    }

    /// As `groundY` in GlobeShaders.metal.
    static func ground(_ x: Float, _ z: Float) -> Float {
        -0.705 + 0.17 * (x * x + z * z) + 0.026 * sin(3.1 * x + 1.3) * cos(2.3 * z) + 0.016 * sin(5.7 * x - 2 * z + 0.6)
    }
}
