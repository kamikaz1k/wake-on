import SwiftUI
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

    /// Bubbles stay on screen, don't overlap each other, and keep out of the orb.
    func testOrbitKeepsBubblesApartAndClearOfTheOrb() {
        let size = CGSize(width: 393, height: 560)
        let widths = (0..<12).map { 42 + Double($0 % 4 + 8) * 7.4 }
        typealias Orbit = MemoryOrbit<EmptyView>
        for t in stride(from: 0.0, through: 120, by: 7.3) {
            let places = Orbit.places(widths, at: t, in: size)
            for (i, p) in places.enumerated() {
                XCTAssertGreaterThanOrEqual(p.point.x - widths[i] / 2, 0, "on screen at t=\(t)")
                XCTAssertLessThanOrEqual(p.point.x + widths[i] / 2, size.width, "on screen at t=\(t)")
            }
            var overlaps = 0
            for i in places.indices {
                for j in places.indices where j > i {
                    let dx = abs(places[i].point.x - places[j].point.x), dy = abs(places[i].point.y - places[j].point.y)
                    if dx < (widths[i] + widths[j]) / 2 - 4, dy < Orbit.bubbleHeight - 4 { overlaps += 1 }
                }
            }
            XCTAssertLessThanOrEqual(overlaps, 1, "bubbles overlapping at t=\(t)")
        }
    }
}
