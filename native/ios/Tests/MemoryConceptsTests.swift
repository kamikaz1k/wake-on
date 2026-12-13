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

    /// Fresh, often mentioned concepts sit near the orb and are big; stale, one-off ones sit
    /// out by the edge and are small.
    func testFresherAndHeavierBubblesAreNearerAndBigger() {
        let now = Date()
        func concept(_ label: String, daysAgo: Double, mentions: Int) -> MemoryConcept {
            MemoryConcept(label: label, symbol: "star", prompt: "p", sources: (0..<mentions).map {
                .init(kind: .memory, text: "\($0)", date: now.addingTimeInterval(-(daysAgo + Double($0)) * 86_400))
            })
        }
        let specs = BubbleSwirl.layout([concept("Fresh", daysAgo: 0, mentions: 6), concept("Stale", daysAgo: 30, mentions: 1)], now: now)
        XCTAssertLessThan(specs[0].ring, 0.25)
        XCTAssertGreaterThan(specs[1].ring, 0.75)
        XCTAssertGreaterThan(specs[0].radius, 35)
        XCTAssertLessThan(specs[1].radius, 26)
        XCTAssertTrue(specs.allSatisfy { (BubbleSwirl.minRadius...BubbleSwirl.maxRadius).contains($0.radius) })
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

    /// The swirl: bubbles keep moving round the orb, leave it exposed (only brushing its rim),
    /// stay on screen and mostly apart, and never jump (they did at the edges, 2026-12-12).
    func testSwirlKeepsTheOrbClearAndMovesSmoothly() {
        let size = CGSize(width: 393, height: 560)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let swirl = BubbleSwirl()
        let specs = (0..<12).map { BubbleSwirl.Spec(id: "Concept \($0)", ring: Double($0 % 4) / 3, radius: 22 + Double($0 % 5) * 4) }
        var previous: [BubbleSwirl.Body]?
        var maxStep = 0.0, deepOverlaps = 0, samples = 0, travelled = 0.0, closestToOrb = Double.infinity
        for frame in 0...(30 * 120) {
            let t = Double(frame) / 30
            let bodies = swirl.step(specs, to: t, in: size)
            XCTAssertEqual(bodies.count, 12)
            if let previous {
                for (a, b) in zip(previous, bodies) {
                    let step = hypot(a.point.x - b.point.x, a.point.y - b.point.y)
                    maxStep = max(maxStep, step)
                    travelled += step
                }
            }
            if t > 3 {
                for b in bodies {
                    XCTAssertTrue(b.point.x >= b.radius - 2 && b.point.x <= size.width - b.radius + 2, "on screen at t=\(t)")
                    XCTAssertTrue(b.point.y >= b.radius - 2 && b.point.y <= size.height - b.radius + 2, "on screen at t=\(t)")
                    closestToOrb = min(closestToOrb, hypot(b.point.x - center.x, b.point.y - center.y) - b.radius)
                }
                if frame % 15 == 0 {
                    samples += 1
                    for i in bodies.indices { for j in bodies.indices where j > i {
                        let d = hypot(bodies[i].point.x - bodies[j].point.x, bodies[i].point.y - bodies[j].point.y)
                        if d < 0.6 * (bodies[i].radius + bodies[j].radius) { deepOverlaps += 1 }
                    } }
                }
            }
            previous = bodies
        }
        XCTAssertLessThan(maxStep, 4, "a bubble jumped \(maxStep) pt in one frame")
        // The orb (76 pt radius) stays exposed: bubbles reach at most a little over its rim.
        XCTAssertGreaterThan(closestToOrb, BubbleSwirl.orbRadius - 20, "a bubble covered the orb")
        XCTAssertLessThanOrEqual(deepOverlaps, samples / 10, "bubbles sat on top of each other")
        // It keeps swirling: on average a bubble moves several points a second.
        XCTAssertGreaterThan(travelled / 12 / 120, 5)
    }

    /// The wind lulls, gathers and lets go, smoothly and for ever, and still carries the swirl.
    func testBreathLullsAndSurgesWithoutSteps() {
        let values = stride(from: 800_000_000.0, to: 800_000_034, by: 1.0 / 30).map(BubbleSwirl.breath)
        XCTAssertEqual(values.min()!, 0.6, accuracy: 0.01)
        XCTAssertEqual(values.max()!, 1.4, accuracy: 0.01)
        XCTAssertLessThan(zip(values, values.dropFirst()).map { abs($1 - $0) }.max()!, 0.03)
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

    /// A memory that turns up later starts to appear then, not when the screen opened, and every
    /// cloud picture it may use is in the app.
    @MainActor
    func testMemoriesArriveWhenTheyTurnUp() {
        let swirl = BubbleSwirl(), size = CGSize(width: 393, height: 560)
        let first = BubbleSwirl.Spec(id: "a", ring: 0.2, radius: 30), later = BubbleSwirl.Spec(id: "b", ring: 0.6, radius: 30)
        _ = swirl.step([first], to: 1000, in: size)
        let bodies = swirl.step([first, later], to: 1300, in: size)
        XCTAssertLessThan(bodies[0].born, 1001)
        XCTAssertGreaterThan(bodies[1].born, 1300)
        for i in 0..<MemoryNest.clouds { XCTAssertNotNil(UIImage(named: "MemoryCloud\(i)")) }
        for i in 0..<MemoryNest.wisps { XCTAssertNotNil(UIImage(named: "MemoryWisp\(i)")) }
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
}
