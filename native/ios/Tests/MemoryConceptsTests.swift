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

    /// Bubbles stay on screen and apart, keep out of the orb, and never jump: shown positions
    /// move at most a few points a frame (they jumped at the screen's edges, 2026-12-12).
    func testOrbitKeepsBubblesApartAndMovesSmoothly() {
        let size = CGSize(width: 393, height: 560)
        let r = OrbitLayout.diameter / 2
        let motion = OrbitMotion()
        let ids = (0..<12).map { "c\($0)" }
        var previous: [OrbitLayout.Place]?
        var maxStep = 0.0, overlaps = 0
        for frame in 0...(30 * 120) {
            let t = Double(frame) / 30
            let shown = motion.follow(OrbitLayout.places(count: 12, at: t, in: size), ids: ids, at: t, snap: false)
            for p in shown {
                XCTAssertTrue(p.point.x >= r && p.point.x <= size.width - r, "on screen at t=\(t)")
                XCTAssertTrue(p.point.y >= r && p.point.y <= size.height - r, "on screen at t=\(t)")
            }
            if let previous {
                for (a, b) in zip(previous, shown) { maxStep = max(maxStep, hypot(a.point.x - b.point.x, a.point.y - b.point.y)) }
            }
            if frame % 15 == 0 {
                for i in shown.indices { for j in shown.indices where j > i {
                    if hypot(shown[i].point.x - shown[j].point.x, shown[i].point.y - shown[j].point.y) < OrbitLayout.diameter * 0.8 { overlaps += 1 }
                } }
            }
            previous = shown
        }
        XCTAssertLessThan(maxStep, 6, "a bubble jumped \(maxStep) pt in one frame")
        // The speed cap lets two bubbles pass over each other briefly (drawn by depth, so one
        // goes in front); about 4% of samples in 120 s. More would mean the push-apart broke.
        XCTAssertLessThanOrEqual(overlaps, 12, "bubbles mostly overlapping, \(overlaps) times in 120 s")
    }

    /// Pictures: the server makes them in the same style, and both replies are read.
    func testImagePromptMatchesServerAndRepliesAreRead() throws {
        let server = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../server/src/index.js").standardized
        let source = try String(contentsOf: server, encoding: .utf8)
        let prompt = MemoryImages.prompt("SUBJECT")
        let parts = prompt.components(separatedBy: "SUBJECT")
        XCTAssertTrue(source.contains("A small round app-style illustration of ${subject}" + parts[1].prefix(30)))
        XCTAssertTrue(source.contains(String(parts[1].suffix(40))))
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
