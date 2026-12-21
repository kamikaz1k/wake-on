import UIKit
import XCTest
@testable import WakeOn

final class MemoryConceptsTests: XCTestCase {
    /// The model's JSON becomes bubbles: trimmed, deduplicated, capped, and an unknown symbol
    /// falls back to a sparkle instead of an empty bubble.
    func testParseCleansTheModelsConcepts() {
        let json = """
        {"concepts":[
          {"label":" Toronto Maple Leafs ","symbol":"hockey.puck","prompt":"What's new with the Leafs?"},
          {"label":"toronto maple leafs","symbol":"sportscourt","prompt":"Again"},
          {"label":"Made Up","symbol":"not.a.symbol","prompt":"Hi"},
          {"label":"","symbol":"house","prompt":"Empty label"},
          {"label":"A Very Long Concept Label Indeed","symbol":"book","prompt":"x"}
        ]}
        """
        let concepts = MemoryConcepts.parse(json) { $0 != "not.a.symbol" }
        XCTAssertEqual(concepts.map(\.label), ["Toronto Maple Leafs", "Made Up", "A Very Long Concept Lab…"])
        XCTAssertEqual(concepts[1].symbol, "sparkle")
        XCTAssertEqual(concepts[0].prompt, "What's new with the Leafs?")
        XCTAssertTrue(concepts.allSatisfy { $0.label.count <= MemoryConcepts.labelLimit })
        XCTAssertEqual(MemoryConcepts.parse("not json"), [])
        let many = (0..<20).map { #"{"label":"C\#($0)","symbol":"star","prompt":"p"}"# }.joined(separator: ",")
        XCTAssertEqual(MemoryConcepts.parse(#"{"concepts":[\#(many)]}"#) { _ in true }.count, MemoryConcepts.maxConcepts)
    }

    /// The model reads compressed memory and the first thing said in recent chats, nothing else,
    /// each line numbered so a concept can cite it.
    func testInputIsMemoryAndRecentRequests() {
        var memory = Memory()
        memory.add("Likes the Toronto Maple Leafs", call: nil)
        let log = ChatLog(started: Date(timeIntervalSince1970: 1_796_000_000), ended: Date(), trigger: "in_app",
                          lines: [.init(speaker: "Pixie", text: "Hi"), .init(speaker: "You", text: "Play\nFleetwood Mac"),
                                  .init(speaker: "You", text: "Later line")])
        let inputs = MemoryConcepts.inputs(memory: memory, logs: [log])
        let lines = MemoryConcepts.lines(inputs)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("[1] Memory: [") && lines[0].contains("Maple Leafs"))
        XCTAssertTrue(lines[1].hasPrefix("[2] Request ["), lines[1])
        XCTAssertTrue(lines[1].hasSuffix("]: Play Fleetwood Mac"), lines[1])
        XCTAssertEqual(inputs[1].source, .init(kind: .chat, text: "Play Fleetwood Mac", date: log.started, chat: log.id))
        XCTAssertEqual(MemoryConcepts.lines(memory: Memory(), logs: []), [])
        XCTAssertEqual(MemoryConcepts.fingerprint(lines), MemoryConcepts.fingerprint(lines))
        XCTAssertNotEqual(MemoryConcepts.fingerprint(lines), MemoryConcepts.fingerprint(Array(lines.prefix(1))))
    }

    /// A concept keeps the lines it cites (real numbers only, once each, newest first); those
    /// give its freshness and weight.
    func testConceptsKeepTheirSourcesFreshnessAndWeight() {
        let now = Date()
        let old = MemoryConcept.Source(kind: .memory, text: "Likes hockey", date: now.addingTimeInterval(-14 * 86_400))
        let recent = MemoryConcept.Source(kind: .chat, text: "Leafs score", date: now.addingTimeInterval(-3600), chat: UUID())
        let summary = MemoryConcept.Source(kind: .summary, text: "Hockey fan", date: now.addingTimeInterval(-7 * 86_400))
        let inputs = [old, recent, summary].map { MemoryConcepts.Input(line: $0.text, source: $0) }
        let json = #"{"concepts":[{"label":"Leafs","sources":[1,2,2,9,0,3],"image":"a puck","symbol":"star","prompt":"p"},{"label":"Other","sources":[],"image":"x","symbol":"star","prompt":"p"}]}"#
        let concepts = MemoryConcepts.parse(json, inputs: inputs) { _ in true }
        XCTAssertEqual(concepts[0].sources, [recent, summary, old])
        XCTAssertNil(concepts[1].sources)
        XCTAssertEqual(concepts[0].newest, recent.date)
        XCTAssertEqual(concepts[0].freshness(now: now), pow(0.5, 3600 / MemoryConcepts.freshHalfLife), accuracy: 1e-9)
        XCTAssertEqual(concepts[0].weight, 0.75, accuracy: 1e-9) // 1 + 1 + 2 (summary) mentions
        XCTAssertEqual(concepts[1].freshness(now: now), 0.5)
        XCTAssertEqual(concepts[1].weight, 0.3)
        // Saved concepts from before sources existed still load.
        let saved = #"{"label":"A","symbol":"star","prompt":"p"}"#
        XCTAssertNil(try JSONDecoder().decode(MemoryConcept.self, from: Data(saved.utf8)).sources)
    }

    /// The freshest memories circle nearest the orb, and inner rings go round faster.
    func testFresherMemoriesCircleNearerAndFaster() {
        let now = Date()
        func concept(_ label: String, daysAgo: Double, mentions: Int) -> MemoryConcept {
            MemoryConcept(label: label, symbol: "star", prompt: "p", sources: (0..<mentions).map {
                .init(kind: .memory, text: "\($0)", date: now.addingTimeInterval(-(daysAgo + Double($0)) * 86_400))
            })
        }
        let ranked = Orrery.ranked([concept("Stale", daysAgo: 30, mentions: 1), concept("Heavy", daysAgo: 2, mentions: 6),
                                    concept("Fresh", daysAgo: 0, mentions: 1), concept("Light", daysAgo: 2, mentions: 1)], now: now)
        XCTAssertEqual(ranked.map(\.label), ["Fresh", "Heavy", "Light", "Stale"])
        XCTAssertEqual((0..<8).map(Orrery.ring), [0, 0, 1, 1, 1, 2, 2, 2])
        XCTAssertLessThan(Orrery.period(Orrery.radii[0]), Orrery.period(Orrery.radii[1]))
        XCTAssertEqual(Orrery.period(Orrery.radii[0]), Orrery.innerPeriod)
    }

    /// A call only when something changed, and not more than every 20 minutes once there are
    /// concepts to show.
    func testRefreshOnlyWhenChangedAndNotTooOften() {
        let now = Date()
        let saved = MemoryConceptStore.Saved(concepts: [MemoryConcept(label: "A", symbol: "star", prompt: "a")],
                                             fingerprint: "f1", time: now.addingTimeInterval(-60))
        XCTAssertTrue(MemoryConceptStore.needsRefresh(nil, fingerprint: "f1", now: now))
        XCTAssertFalse(MemoryConceptStore.needsRefresh(saved, fingerprint: "f1", now: now))
        XCTAssertFalse(MemoryConceptStore.needsRefresh(saved, fingerprint: "f2", now: now))
        XCTAssertTrue(MemoryConceptStore.needsRefresh(saved, fingerprint: "f2", now: now.addingTimeInterval(20 * 60)))
        var empty = saved
        empty.concepts = []
        XCTAssertTrue(MemoryConceptStore.needsRefresh(empty, fingerprint: "f2", now: now))
    }

    /// Strict JSON schema output, the cheap effort, nothing stored at OpenAI.
    func testRequestAsksForStrictJSON() {
        let body = MemoryConcepts.request(["Memory: a"])
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "low")
        let format = (body["text"] as? [String: Any])?["format"] as? [String: Any]
        XCTAssertEqual(format?["type"] as? String, "json_schema")
        XCTAssertEqual(format?["strict"] as? Bool, true)
    }

    /// No starters: a new user sees only the orb, and memories show up over time.
    @MainActor
    func testNothingFloatsUntilThereAreMemories() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(MemoryConceptStore(url: url).concepts, [])
        XCTAssertEqual(MemoryConcepts.inputs(memory: Memory(), logs: []), [])
    }

    /// The server holds the same prompt for invite codes (server/src/index.js).
    func testServerPromptMatchesTheApp() throws {
        let server = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../server/src/index.js").standardized
        let source = try String(contentsOf: server, encoding: .utf8)
        let escaped = MemoryConcepts.instructions.replacingOccurrences(of: "\"", with: "\\\"")
        XCTAssertTrue(source.contains("const CONCEPT_INSTRUCTIONS = \"\(escaped)\";"))
    }

    /// Out of focus as through a lens: in front of the orb sharp, behind it softer the further
    /// off it is, whatever ring it's on, and never so soft it can't be told what it is.
    func testMemoriesBlurWithDistanceBehindTheOrb() {
        let view = Orrery.Camera(size: CGSize(width: 440, height: 800), elevation: 32, roll: -31, t: 0)
        func body(_ ring: Int, _ turn: Double) -> Orrery.Scene.Body {
            let place = Orrery.Place(angle: turn * 2 * .pi, radius: Orrery.radii[ring], ring: ring, born: 0, fade: 1, picture: 1, light: 0)
            return Orrery.Scene(view: view, concepts: [MemoryConcept(label: "A", symbol: "star", prompt: "p")], places: [place], t: 10).bodies[0]
        }
        for ring in 0..<2 {
            for turn in [0, 0.6, 0.75, 0.9] { XCTAssertEqual(body(ring, turn).spread, 0, "in front, at \(turn)") }
            XCTAssertGreaterThan(body(ring, 0.25).spread, body(ring, 0.1).spread)
        }
        XCTAssertGreaterThan(body(1, 0.25).spread, body(0, 0.25).spread, "further off, softer")
        let furthest = body(1, 0.25)
        XCTAssertGreaterThan(furthest.spread, 1)
        XCTAssertLessThan(furthest.spread, furthest.size * 0.08)
    }

    /// Memories keep circling smoothly, never jump (not even when a fresher one arrives and
    /// the others move out a ring), and the orb stays exposed: only the inner ring passes
    /// behind or in front of it, briefly.
    func testOrbitsMoveSmoothlyAndLeaveTheOrbExposed() {
        let orrery = Orrery(), camera = Orrery.Camera(size: CGSize(width: 393, height: 600), elevation: 32, roll: -31, t: 0)
        var ids = (0..<6).map { "Memory \($0)" }
        var previous: [String: CGPoint] = [:]
        var maxStep = 0.0, covered = 0, frames = 0
        for frame in 0...(30 * 180) {
            let t = 1000 + Double(frame) / 30
            if frame == 30 * 60 { ids.insert("Newest", at: 0) } // everyone moves out a place
            let places = orrery.step(ids, to: t)
            XCTAssertEqual(places.count, ids.count)
            for (id, place) in zip(ids, places) {
                let p = camera.project(place.radius, place.angle).point
                if let last = previous[id] { maxStep = max(maxStep, hypot(p.x - last.x, p.y - last.y)) }
                previous[id] = p
                if hypot(p.x - camera.center.x, p.y - camera.center.y) < Orrery.orbRadius { covered += 1 }
            }
            frames += 1
        }
        XCTAssertLessThan(maxStep, 3, "a memory jumped \(maxStep) pt in one frame")
        XCTAssertLessThan(Double(covered) / Double(frames), 0.15, "memories sat over the orb too often")
        // The newcomer lands in the widest gap of the inner ring, not on anyone.
        let inner = orrery.step(ids, to: 1000 + 180.1).prefix(2).map(\.angle)
        let gap = abs(remainder(inner[0] - inner[1], 2 * .pi))
        XCTAssertGreaterThan(gap, 1)
    }

    /// Seen from straight above the orbits are circles and the plane doesn't rock; edge-on
    /// they're a line. Turned 0° the plane is level.
    func testTiltFromEdgeOnToFlat() {
        let size = CGSize(width: 440, height: 800)
        let above = Orrery.Camera(size: size, elevation: 90, roll: -31, t: 11.75)
        let distances = stride(from: 0.0, to: 6.28, by: 0.3).map { a -> Double in
            let p = above.project(126, a).point
            return hypot(p.x - above.center.x, p.y - above.center.y)
        }
        XCTAssertEqual(distances.min()!, 126, accuracy: 0.01)
        XCTAssertEqual(distances.max()!, 126, accuracy: 0.01)
        let level = Orrery.Camera(size: size, elevation: 0, roll: 0, t: 11.75)
        for a in stride(from: 0.0, to: 6.28, by: 0.3) { XCTAssertEqual(level.project(196, a).point.y, level.center.y, accuracy: 0.01) }
        XCTAssertEqual(Orrery.Camera(size: size, elevation: 32, roll: 0, t: 11.75).elevation * 180 / .pi, 33.4, accuracy: 0.01)
    }

    /// Clouds on the horizon leave on the right and come back on the left only out of sight,
    /// and keep out of the part of the sky where the memories float.
    func testHorizonCloudsWrapOutOfSightAndStayLow() {
        for bank in MemorySky.banks {
            XCTAssertGreaterThanOrEqual(bank.y, 0.8)
            let width = bank.width * 400
            var last = MemorySky.x(bank, at: 800_000_000, across: 400)
            for i in 1...20_000 {
                let x = MemorySky.x(bank, at: 800_000_000 + Double(i) / 30, across: 400)
                if x < last {
                    XCTAssertGreaterThanOrEqual(last, 400 + width / 2 - 1)
                    XCTAssertLessThanOrEqual(x, -width / 2 + 1)
                } else { XCTAssertLessThan(x - last, 1) }
                last = x
            }
        }
    }

    /// A memory that turns up later starts to appear then, not when the screen opened, and the
    /// sky's cloud pictures are in the app.
    @MainActor
    func testMemoriesArriveWhenTheyTurnUp() {
        let orrery = Orrery()
        _ = orrery.step(["a"], to: 1000)
        let places = orrery.step(["b", "a"], to: 1300)
        XCTAssertLessThan(places[1].born, 1001)
        XCTAssertGreaterThanOrEqual(places[0].born, 1300)
        for bank in MemorySky.banks { XCTAssertNotNil(UIImage(named: "MemoryBank\(bank.image)")) }
    }

    /// Pictures: the server makes them in the same style, and both replies are read.
    func testImagePromptMatchesServerAndRepliesAreRead() throws {
        let server = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../server/src/index.js").standardized
        let source = try String(contentsOf: server, encoding: .utf8)
        // The server's prompt with its JavaScript line joins removed: `…" +\n  "…`.
        let joined = source.replacingOccurrences(of: "\" +\n  \"", with: "")
            .replacingOccurrences(of: "` +\n  \"", with: "")
        let expected = MemoryImages.prompt("${subject}")
        XCTAssertTrue(joined.contains("`" + expected + "\";"), "server/src/index.js imagePrompt differs from MemoryImages.prompt")
        XCTAssertTrue(source.contains("const IMAGE_MODEL = \"\(MemoryImages.model)\";"))
        XCTAssertEqual(MemoryImages.imageData(["image": "aGVsbG8="]), Data("hello".utf8))
        XCTAssertEqual(MemoryImages.imageData(["data": [["b64_json": "aGVsbG8="]]]), Data("hello".utf8))
        XCTAssertNil(MemoryImages.imageData(["data": []]))
        XCTAssertEqual(MemoryImages.fileName("A Puck"), MemoryImages.fileName("a puck"))
    }

    /// The model's description of the picture is kept; old saved concepts use their label.
    func testPictureSubject() {
        let concepts = MemoryConcepts.parse(#"{"concepts":[{"label":"Leafs","image":"a hockey puck","symbol":"star","prompt":"p"}]}"#) { _ in true }
        XCTAssertEqual(concepts.first?.imageSubject, "a hockey puck")
        XCTAssertEqual(MemoryConcept(label: "Lisbon", symbol: "airplane", prompt: "p").imageSubject, "Lisbon")
    }

    /// A picture is made seconds after its memory arrives; it used to pop in at full strength
    /// (2026-12-18). It and the memory fade in slowly, with no jump between frames.
    func testNewMemoriesAndTheirPicturesFadeIn() {
        let orrery = Orrery(), frame = 1.0 / 30
        var t = 1000.0
        _ = orrery.step(["old"], to: t, pictured: ["old"])
        XCTAssertEqual(orrery.places["old"]?.picture, 1, "no picture fade for what was already there")
        XCTAssertEqual(orrery.places["old"]?.fade, Orrery.openingFade)

        func run(_ ids: [String], seconds: Double, pictured: Set<String>, value: (Orrery.Place) -> Double) -> [Double] {
            (0..<Int(seconds / frame)).map { _ in
                t += frame
                _ = orrery.step(ids, to: t, pictured: pictured)
                return value(orrery.places["new"]!)
            }
        }
        func assertGentle(_ values: [Double], _ name: String) {
            XCTAssertLessThan(values.first!, 0.02, name)
            XCTAssertEqual(values.last!, 1, accuracy: 0.001, name)
            XCTAssertLessThan(zip(values, values.dropFirst()).map { abs($1 - $0) }.max()!, 0.02, name)
            XCTAssertLessThan(values[Int(1 / frame)], 0.25, "\(name): still faint after a second")
        }
        // The memory arrives with no picture yet, then the picture is made.
        assertGentle(run(["new", "old"], seconds: 5, pictured: ["old"]) { $0.appear(at: t) }, "memory")
        XCTAssertEqual(orrery.places["new"]?.picture, 0)
        assertGentle(run(["new", "old"], seconds: 5, pictured: ["old", "new"]) { Orrery.ease($0.picture) }, "picture")
        // Pushed out to the belt: the picture fades to a light.
        let many = ["a", "b", "c", "d", "e", "new"]
        assertGentle(run(many, seconds: 5, pictured: ["new"]) { Orrery.ease($0.light) }, "light")
        XCTAssertEqual(orrery.places["new"]!.picture, 0, accuracy: 0.001)
    }

    /// With Reduce Motion no more frames come, so everything shows at once.
    func testReduceMotionShowsMemoriesAtOnce() {
        let orrery = Orrery()
        XCTAssertEqual(orrery.step(["a"], to: 1000, frozen: true)[0].appear(at: 1000), 1)
        XCTAssertEqual(orrery.step(["a"], to: 1001, frozen: true, pictured: ["a"])[0].picture, 1)
    }
}
