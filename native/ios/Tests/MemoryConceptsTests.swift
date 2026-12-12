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

    /// The model reads compressed memory and the first thing said in recent chats, nothing else.
    func testInputIsMemoryAndRecentRequests() {
        var memory = Memory()
        memory.add("Likes the Toronto Maple Leafs", call: nil)
        let log = ChatLog(started: Date(), ended: Date(), trigger: "in_app",
                          lines: [.init(speaker: "Pixie", text: "Hi"), .init(speaker: "You", text: "Play\nFleetwood Mac"),
                                  .init(speaker: "You", text: "Later line")])
        let lines = MemoryConcepts.lines(memory: memory, logs: [log])
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("Memory: ") && lines[0].contains("Maple Leafs"))
        XCTAssertEqual(lines[1], "Request: Play Fleetwood Mac")
        XCTAssertEqual(MemoryConcepts.lines(memory: Memory(), logs: []), [])
        XCTAssertEqual(MemoryConcepts.fingerprint(lines), MemoryConcepts.fingerprint(lines))
        XCTAssertNotEqual(MemoryConcepts.fingerprint(lines), MemoryConcepts.fingerprint(Array(lines.prefix(1))))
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

    /// Before there are concepts of their own, new users see Pixie's starters, short enough
    /// for a bubble.
    func testStartersFillTheOrbitUntilThereAreConcepts() {
        XCTAssertFalse(MemoryConcepts.starters.isEmpty)
        XCTAssertLessThanOrEqual(MemoryConcepts.starters.count, MemoryConcepts.maxConcepts)
        XCTAssertTrue(MemoryConcepts.starters.allSatisfy { $0.label.count <= MemoryConcepts.labelLimit })
        XCTAssertEqual(MemoryConcepts.shortLabel("Play a song by Fleetwood Mac on Spotify"), "Play a song by…")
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
        let ids = (0..<12).map { "Concept \($0)" }
        var previous: [BubbleSwirl.Body]?
        var maxStep = 0.0, deepOverlaps = 0, samples = 0, travelled = 0.0, closestToOrb = Double.infinity
        for frame in 0...(30 * 120) {
            let t = Double(frame) / 30
            let bodies = swirl.step(ids: ids, to: t, in: size)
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

    /// Every starter bubble has its picture in the app, so a new user sees pictures too.
    @MainActor
    func testStartersShipTheirPictures() {
        for starter in MemoryConcepts.starters {
            XCTAssertNotNil(starter.asset.flatMap { UIImage(named: $0) }, starter.label)
        }
    }

    /// The model's description of the picture is kept; old saved concepts use their label.
    func testPictureSubject() {
        let concepts = MemoryConcepts.parse(#"{"concepts":[{"label":"Leafs","image":"a hockey puck","symbol":"star","prompt":"p"}]}"#) { _ in true }
        XCTAssertEqual(concepts.first?.imageSubject, "a hockey puck")
        XCTAssertEqual(MemoryConcept(label: "Lisbon", symbol: "airplane", prompt: "p").imageSubject, "Lisbon")
    }
}
