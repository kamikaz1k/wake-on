import Metal
import UIKit
import XCTest
@testable import WakeOn

/// The ornate snow globes. `GLOBE_OUT=<folder>` (TEST_RUNNER_GLOBE_OUT for xcodebuild) saves what's
/// drawn, and page turns frame by frame; `GLOBE_PHOTO` and `GLOBE_PEOPLE` use those pictures.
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

    /// One frame of it.
    private func frame(_ scene: GlobeScene, _ inside: GlobeInside, words: MTLTexture? = nil, turn: GlobeTurn = GlobeTurn(), dt: Double = 1.0 / 30,
                       width: Int, height: Int) throws -> MTLTexture {
        let commands = try XCTUnwrap(queue.makeCommandBuffer())
        let texture = scene.draw(inside, seen: 1, words: words, turn: turn, dt: dt, width: width, height: height, place: place, into: commands)
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        return try XCTUnwrap(texture)
    }
    private lazy var queue = MTLCreateSystemDefaultDevice()!.makeCommandQueue()!

    /// What was drawn: the colour in the middle of the ball, and how many pixels across its
    /// middle are green, which is how wide the person in it looks. `keep`: saved under that name.
    private func look(_ scene: GlobeScene, _ t: MTLTexture, keep: String? = nil) throws -> (r: Int, g: Int, b: Int, green: Int) {
        let bytes = t.width * 4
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
        let row = buffer.contents().assumingMemoryBound(to: UInt8.self) + Int(y) * bytes, p = row + t.width / 2 * 4
        return (Int(p[2]), Int(p[1]), Int(p[0]), (0..<t.width).filter { Int(row[$0 * 4 + 1]) > Int(row[$0 * 4 + 2]) + 40 }.count)
    }

    /// Draws `seconds` of it and looks at the end. None: as it stands, with the snow lying.
    private func draw(_ scene: GlobeScene, _ inside: GlobeInside, words: MTLTexture? = nil, turn: GlobeTurn = GlobeTurn(), seconds: Double = 0.1,
                      width: Int = 300, height: Int = 650, keep: String? = nil) throws -> (r: Int, g: Int, b: Int, green: Int) {
        var texture: MTLTexture?
        for _ in 0..<max(Int(seconds * 30), 1) { texture = try frame(scene, inside, words: words, turn: turn, dt: seconds > 0 ? 1.0 / 30 : 0, width: width, height: height) }
        return try look(scene, XCTUnwrap(texture), keep: keep)
    }

    private func book(_ style: GlobeStyle = .ormolu) -> StoryBook {
        var words = StoryWords()
        words.style = style
        return StoryBook(months: StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: [StoryPhoto(id: "m\(m)", date: start)], total: 1)
        }, words: words)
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
            let turned = GlobeTurn(yaw: .pi, mist: 1, clear: 0)
            let half = try draw(scene, both, words: words, turn: turned, width: w, height: h, keep: "\(style)-half")
            let gone = try draw(scene, red, words: words, turn: turned, width: w, height: h, keep: "\(style)-half-alone")
            guard photo == nil, people == nil else { continue }
            XCTAssertGreaterThan(alone.r, alone.g + 60, "\(style): the photo")
            XCTAssertGreaterThan(front.g, front.r + 40, "\(style): someone in front of it")
            XCTAssertLessThan(abs(half.r - half.g), 45, "\(style): nothing but mist half way round, where the photo changes")
            XCTAssertLessThan(abs(gone.r - gone.g), 45, "\(style): nor of a photo that stood alone")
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

    /// A page turns the stand once round. What's in the ball is flat, so it only sways, and the
    /// photo changes half way, in the mist.
    func testPagesTurnTheGlobe() throws {
        let book = book(), stage = StoryStage(book: book, height: 2.17)
        XCTAssertEqual(try XCTUnwrap(stage.moment(at: 2)).turn, GlobeTurn(yaw: 4 * .pi))
        XCTAssertEqual(try XCTUnwrap(stage.moment(at: 2.5)).turn.yaw, 5 * .pi, accuracy: 1e-9)
        XCTAssertEqual(stage.moment(at: 2.49)?.index, 2)
        XCTAssertEqual(stage.moment(at: 2.51)?.index, 3)
        XCTAssertEqual(stage.contents(1).photo, "m0")
        XCTAssertEqual(stage.contents(0).photo, "m11", "the cover")
        XCTAssertEqual(stage.moment(at: 12)?.alpha, 1)
        XCTAssertEqual(stage.moment(at: 13)?.alpha, 0, "the tree stands outside")
        XCTAssertEqual(stage.moment(at: 13)?.turn, GlobeTurn(yaw: 24 * .pi), "and the globe is at rest as it goes")
        // It fits between the ornaments and the words, on a phone and in the film.
        for height in [16.0 / 9, 2868.0 / 1320] {
            let place = try XCTUnwrap(StoryStage(book: book, height: height).moment(at: 1)).place, r = height / place.frame
            XCTAssertTrue((0.28...0.40).contains(r), "\(r)")
            XCTAssertEqual(place.middle * r, 0.59, accuracy: 1e-9)
        }
        XCTAssertNil(StoryStage(book: self.book(.classic), height: 2.17).moment(at: 2))
    }

    /// Seen through the ball, a flat photo turned far round is a squashed face and a bent card.
    /// So wherever a finger stops the page, the people are close to facing the reader or hidden.
    func testNobodyIsSeenSquashedAsThePageTurns() async throws {
        let stage = StoryStage(book: book(), height: 2.17)
        var before = try XCTUnwrap(stage.moment(at: -0.25))
        for step in -15...840 {
            let position = Double(step) / 64, now = try XCTUnwrap(stage.moment(at: position)), turn = now.turn
            XCTAssertLessThanOrEqual(abs(turn.sway), 0.35, "at \(position)")
            XCTAssertLessThan(abs(turn.sway - before.turn.sway), 0.05, "no jump at \(position)")
            XCTAssertLessThan(max(abs(turn.mist - before.turn.mist), abs(turn.clear - before.turn.clear)), 0.1, "no jump at \(position)")
            if now.index != before.index { XCTAssertEqual(max(turn.clear, before.turn.clear), 0, "the photo changes unseen, at \(position)") }
            if step % 64 == 0 { XCTAssertEqual(turn, GlobeTurn(yaw: turn.yaw), "at rest on the page, at \(position)") }
            before = now
        }
        // And as it's drawn: the person stays as wide as facing you, until the mist hides them.
        let kit = try XCTUnwrap(GlobeKit(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))), scene = try await scene(.palace, kit)
        let inside = try XCTUnwrap(GlobeInside(photo: plain(.red), people: someone, trees: kit.trees, device: kit.device))
        let facing = try draw(scene, inside, seconds: 0).green
        XCTAssertGreaterThan(facing, 40)
        for part in [0.0625, 0.125, 0.25, 0.75, 0.875, 0.9375] {
            // Without the mist they go into, to see how they stand.
            var turn = try XCTUnwrap(stage.moment(at: 3 + part)).turn
            (turn.mist, turn.clear) = (0, 1)
            let seen = try draw(scene, inside, turn: turn, seconds: 0).green
            XCTAssertGreaterThan(seen, facing * 8 / 10, "\(seen) of \(facing) across, \(part) of the way round")
        }
        let hidden = try draw(scene, inside, turn: XCTUnwrap(stage.moment(at: 3.5)).turn, seconds: 0)
        XCTAssertEqual(hidden.green, 0, "nobody to see half way")
    }

    /// Somebody with a face, on a card with a grid, so that anything squashed or bent shows.
    private func portrait(_ shirt: UIColor, _ wall: UIColor) -> (card: CGImage, person: CGImage) {
        let card = picture { c, s in
            c.setFillColor(wall.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: s, height: s))
            c.setStrokeColor(UIColor.white.withAlphaComponent(0.5).cgColor)
            c.setLineWidth(s / 170)
            for i in 1..<8 { c.stroke(CGRect(x: s * CGFloat(i) / 8, y: -9, width: s * 2, height: s * 2)); c.stroke(CGRect(x: -9, y: s * CGFloat(i) / 8, width: s * 2, height: s * 2)) }
        }
        let person = picture { c, s in
            c.setFillColor(shirt.cgColor)
            c.fillEllipse(in: CGRect(x: s * 0.2, y: -s * 0.35, width: s * 0.6, height: s * 0.9))
            c.setFillColor(UIColor(red: 0.93, green: 0.74, blue: 0.6, alpha: 1).cgColor)
            c.fillEllipse(in: CGRect(x: s * 0.36, y: s * 0.48, width: s * 0.28, height: s * 0.32))
            c.setFillColor(UIColor(white: 0.12, alpha: 1).cgColor)
            for x in [0.44, 0.56] { c.fillEllipse(in: CGRect(x: s * x - s * 0.018, y: s * 0.655, width: s * 0.036, height: s * 0.036)) }
            c.setStrokeColor(UIColor(red: 0.6, green: 0.15, blue: 0.15, alpha: 1).cgColor)
            c.setLineWidth(s * 0.012)
            c.addArc(center: CGPoint(x: s * 0.5, y: s * 0.60), radius: s * 0.06, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false)
            c.strokePath()
        }
        return (card, person)
    }

    /// Nothing is checked here: with `GLOBE_OUT` it saves page turns frame by frame, to be looked at.
    /// `film-`: a turn as the video makes it. `drag-`: a finger going slowly half way, staying
    /// there, and going back. `swipe-`: back through three pages in a hurry. `GLOBE_STYLES` (comma
    /// separated) for fewer than all four.
    func testPageTurnsForTheEye() async throws {
        guard env["GLOBE_OUT"] != nil else { throw XCTSkip("only draws pictures") }
        let kit = try XCTUnwrap(GlobeKit(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))), stage = StoryStage(book: book(), height: 2.17)
        let photo = file("GLOBE_PHOTO"), people = file("GLOBE_PEOPLE"), a = portrait(.systemTeal, .systemIndigo), b = portrait(.systemOrange, .systemGreen)
        let insides = try [(photo ?? a.card, people ?? a.person), (b.card, b.person)].map { try XCTUnwrap(GlobeInside(photo: $0.0, people: $0.1, trees: kit.trees, device: kit.device)) }
        let (w, h) = (480, 1040), wanted = env["GLOBE_STYLES"]?.split(separator: ",").map(String.init)
        for style in Self.styles where wanted?.contains(style.rawValue) ?? true {
            let scene = try await scene(style, kit), words = ["March", "April"].map { scene.design.engraving($0).flatMap { GlobeInside.texture(kit.device, $0) } }
            func show(_ position: Double, keep: String?) throws {
                let moment = try XCTUnwrap(stage.moment(at: position)), texture = try frame(scene, insides[moment.index % 2], words: words[moment.index % 2], turn: moment.turn, width: w, height: h)
                if let keep { _ = try look(scene, texture, keep: keep) }
            }
            for _ in 0..<30 { try show(3, keep: nil) }
            for i in 0...80 { try show(3 + StoryStage.ease(Double(i) / 30 / StoryTiming.turn), keep: i % 3 == 0 ? String(format: "film-\(style)-%02d", i / 3) : nil) }
            for i in 0...300 {
                let t = Double(i) / 30, position = 4 - 0.5 * (t < 4 ? t / 4 : t < 6 ? 1 : max(1 - (t - 6) / 4, 0))
                try show(position, keep: i % 15 == 0 ? String(format: "drag-\(style)-%02d", i / 15) : nil)
            }
            for i in 0...80 { try show(6 - 3 * StoryStage.ease(Double(i) / 45), keep: i % 4 == 0 ? String(format: "swipe-\(style)-%02d", i / 4) : nil) }
        }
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
