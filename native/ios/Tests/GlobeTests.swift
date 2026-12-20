import Metal
import UIKit
import XCTest
@testable import WakeOn

/// The ornate snow globes. `GLOBE_OUT=<folder>` (TEST_RUNNER_GLOBE_OUT for xcodebuild) saves what's
/// drawn; `GLOBE_PHOTO` and `GLOBE_PEOPLE` use those pictures.
@MainActor
final class GlobeTests: XCTestCase {
    private static let styles = GlobeStyle.allCases.filter { $0 != .classic }
    private let place = GlobePlace(frame: 5.8, middle: 1.65)
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func picture(_ size: Int = 512, _ draw: (CGContext, CGFloat) -> Void) -> CGImage {
        let canvas = StoryArt.canvas(size, size)!
        draw(canvas, CGFloat(size))
        return canvas.makeImage()!
    }
    private func plain(_ color: UIColor) -> CGImage { picture { c, s in c.setFillColor(color.cgColor); c.fill(CGRect(x: 0, y: 0, width: s, height: s)) } }
    /// Someone with a round head and round shoulders.
    private var someone: CGImage {
        picture { c, s in
            c.setFillColor(UIColor(red: 0.1, green: 0.6, blue: 0.2, alpha: 1).cgColor)
            c.fillEllipse(in: CGRect(x: s * 0.36, y: s * 0.48, width: s * 0.28, height: s * 0.32))
            c.fillEllipse(in: CGRect(x: s * 0.2, y: -s * 0.35, width: s * 0.6, height: s * 0.9))
        }
    }
    private func file(_ key: String) -> CGImage? { env[key].flatMap { UIImage(contentsOfFile: $0)?.cgImage } }

    private func scene(_ style: GlobeStyle, _ kit: GlobeKit) async throws -> GlobeScene {
        let ready = await kit.load(style)
        XCTAssertTrue(ready, "\(style)")
        return try XCTUnwrap(GlobeScene(XCTUnwrap(kit.design(style)), kit: kit, quality: .live))
    }

    /// Draws `seconds` of it and returns the colour in the middle of the ball at the end.
    private func draw(_ scene: GlobeScene, _ inside: GlobeInside, words: MTLTexture? = nil, yaw: Double = 0, seconds: Double = 0.1,
                      width: Int = 300, height: Int = 650, keep: String? = nil) throws -> (r: Int, g: Int, b: Int) {
        let queue = try XCTUnwrap(scene.kit.device.makeCommandQueue())
        var texture: MTLTexture?
        for _ in 0..<max(Int(seconds * 30), 1) {
            let commands = try XCTUnwrap(queue.makeCommandBuffer())
            texture = scene.draw(inside, seen: 1, words: words, yaw: yaw, dt: 1 / 30, width: width, height: height, place: place, into: commands)
            commands.commit()
            commands.waitUntilCompleted()
            XCTAssertNil(commands.error)
        }
        let t = try XCTUnwrap(texture), bytes = t.width * 4
        let buffer = try XCTUnwrap(t.device.makeBuffer(length: bytes * t.height)), commands = try XCTUnwrap(queue.makeCommandBuffer())
        let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
        blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: bytes, destinationBytesPerImage: bytes * t.height)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let keep, let folder = env["GLOBE_OUT"], let canvas = StoryArt.canvas(t.width, t.height), let data = canvas.data {
            memcpy(data, buffer.contents(), bytes * t.height)
            let image = try XCTUnwrap(canvas.makeImage())
            try UIImage(cgImage: image).pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(keep + ".png"))
        }
        let y = Double(t.height) / 2 - (Double(scene.design.info.yc) - place.middle) / place.frame * Double(t.height)
        let p = buffer.contents().assumingMemoryBound(to: UInt8.self) + Int(y) * bytes + t.width / 2 * 4
        return (Int(p[2]), Int(p[1]), Int(p[0]))
    }

    func testEveryStyleShowsThePhotoAndItsPeople() async throws {
        let kit = try XCTUnwrap(GlobeKit(device: XCTUnwrap(MTLCreateSystemDefaultDevice())))
        let photo = file("GLOBE_PHOTO"), people = file("GLOBE_PEOPLE"), behind = photo.flatMap { photo in people.flatMap { StoryArt.without($0, photo: photo) } }
        let red = try XCTUnwrap(GlobeInside(photo: photo ?? plain(.red), people: nil, trees: kit.trees, device: kit.device))
        let both = try XCTUnwrap(GlobeInside(photo: behind ?? photo ?? plain(.red), people: people ?? someone, trees: kit.trees, device: kit.device))
        let (w, h) = env["GLOBE_OUT"] == nil ? (300, 650) : (800, 1733)
        for style in Self.styles {
            let scene = try await scene(style, kit)
            let words = scene.design.engraving("September").flatMap { GlobeInside.texture(kit.device, $0) }
            XCTAssertNotNil(words)
            let alone = try draw(scene, red, words: words, width: w, height: h, keep: "\(style)-photo")
            let front = try draw(scene, both, words: words, width: w, height: h, keep: "\(style)-people")
            let back = try draw(scene, both, words: words, yaw: .pi, width: w, height: h, keep: "\(style)-back")
            guard photo == nil, people == nil else { continue }
            XCTAssertGreaterThan(alone.r, alone.g + 60, "\(style): the photo")
            XCTAssertGreaterThan(front.g, front.r + 40, "\(style): someone in front of it")
            XCTAssertLessThan(abs(back.r - back.g), 45, "\(style): plain paper from behind, where the photo changes")
        }
    }

    func testShakenSnowFliesAndSettles() async throws {
        let kit = try XCTUnwrap(GlobeKit(device: XCTUnwrap(MTLCreateSystemDefaultDevice())))
        let scene = try await scene(.palace, kit)
        let inside = try XCTUnwrap(GlobeInside(photo: file("GLOBE_PHOTO") ?? plain(.blue), people: file("GLOBE_PEOPLE") ?? someone, trees: kit.trees, device: kit.device))
        let (w, h) = env["GLOBE_OUT"] == nil ? (60, 130) : (600, 1300)
        _ = try draw(scene, inside, seconds: 1, width: w, height: h)
        XCTAssertGreaterThan(scene.resting(), 0.95, "starts lying down")
        scene.shake()
        _ = try draw(scene, inside, seconds: 1.4, width: w, height: h, keep: "shake-1")
        XCTAssertLessThan(scene.resting(), 0.3, "flies")
        _ = try draw(scene, inside, seconds: 4, width: w, height: h, keep: "shake-5")
        _ = try draw(scene, inside, seconds: 13, width: w, height: h, keep: "shake-18")
        XCTAssertGreaterThan(scene.resting(), 0.85, "settles")
    }

    /// The people stand in front of the card, so they're painted out of it.
    func testPeopleAreTakenOffTheCard() throws {
        let photo = picture { c, s in
            c.setFillColor(UIColor.blue.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            c.draw(someone, in: CGRect(x: 0, y: 0, width: s, height: s))
        }
        let card = try XCTUnwrap(StoryArt.without(someone, photo: photo)), canvas = try XCTUnwrap(StoryArt.canvas(64, 64))
        canvas.draw(card, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let data = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
        for (x, y) in [(32, 24), (32, 50), (5, 5)] {
            let p = data + (y * 64 + x) * 4
            XCTAssertGreaterThan(p[0], 170, "blue at \(x), \(y)")
            XCTAssertLessThan(p[1], 60, "no green at \(x), \(y)")
            XCTAssertEqual(p[3], 255)
        }
    }

    /// One globe turns once round for each page, and changes its photo while its back is to you.
    func testPagesTurnTheGlobe() throws {
        let months = StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: [StoryPhoto(id: "m\(m)", date: start)], total: 1)
        }
        var words = StoryWords()
        let book = StoryBook(months: months, words: words), stage = StoryStage(book: book, height: 2.17)
        XCTAssertEqual(try XCTUnwrap(stage.moment(at: 2)).yaw, 4 * .pi, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(stage.moment(at: 2.5)).yaw, 5 * .pi, accuracy: 1e-9)
        XCTAssertEqual(stage.moment(at: 2.49)?.index, 2)
        XCTAssertEqual(stage.moment(at: 2.51)?.index, 3)
        XCTAssertEqual(stage.contents(1).photo, "m0")
        XCTAssertEqual(stage.contents(0).photo, "m11", "the cover")
        XCTAssertEqual(stage.moment(at: 12)?.alpha, 1)
        XCTAssertEqual(stage.moment(at: 13)?.alpha, 0, "the tree stands outside")
        // It fits between the ornaments and the words, on a phone and in the film.
        for height in [16.0 / 9, 2868.0 / 1320] {
            let place = try XCTUnwrap(StoryStage(book: book, height: height).moment(at: 1)).place, r = height / place.frame
            XCTAssertTrue((0.28...0.40).contains(r), "\(r)")
            XCTAssertEqual(place.middle * r, 0.59, accuracy: 1e-9)
        }
        words.style = .classic
        XCTAssertNil(StoryStage(book: StoryBook(months: months, words: words), height: 2.17).moment(at: 2))
    }

    /// Words saved before there were styles, or by a version with more of them, still open.
    func testTheStyleIsKept() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var words = StoryWords()
        words.style = .delft
        words.save(to: file)
        XCTAssertEqual(StoryWords.load(from: file).style, .delft)
        try Data(#"{"title":"Us","dedication":"d","letter":"Hi","lines":{"2026-01":"x"},"mains":{}}"#.utf8).write(to: file)
        XCTAssertEqual(StoryWords.load(from: file).title, "Us")
        XCTAssertEqual(StoryWords.load(from: file).lines, ["2026-01": "x"])
        XCTAssertEqual(StoryWords.load(from: file).style, .ormolu)
        try Data(#"{"title":"Us","style":"glacier"}"#.utf8).write(to: file)
        XCTAssertEqual(StoryWords.load(from: file).title, "Us")
    }
}
