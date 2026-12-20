import XCTest
import simd
@testable import WakeOn

/// Looking closer at the tree's page: where things end up under the fingers, the limits, and
/// how it comes to rest.
final class StoryZoomTests: XCTestCase {
    private let half = 2868.0 / 1320 / 2

    private func settled(_ zoom: inout StoryZoom, from now: Double) {
        for i in 1...600 { zoom.step(now + Double(i) / 60) }
        XCTAssertFalse(zoom.moving, "it comes to rest")
    }

    func testWhatIsUnderTheFingersStaysThere() {
        var zoom = StoryZoom(half: half)
        let anchor = SIMD2(0.2, -0.3), under = zoom.point(at: anchor)
        for m in [1.2, 1.7, 2.4, 3.1] {
            zoom.pinch(m, about: anchor, now: 0)
            XCTAssertEqual(zoom.scale, m, accuracy: 1e-9)
            XCTAssertEqual(simd_distance(zoom.place(under), anchor), 0, accuracy: 1e-9, "at \(m)")
        }
        zoom.release(now: 0)
        XCTAssertEqual(zoom.scale, 3.1, accuracy: 1e-9, "within its limits it stays as it was let go")
        XCTAssertTrue(zoom.zoomed)
        // And a second pinch starts from there.
        zoom.pinch(0.5, about: .zero, now: 1)
        XCTAssertEqual(zoom.scale, 1.55, accuracy: 1e-9)
    }

    func testItGivesAtItsLimitsAndComesBack() {
        var zoom = StoryZoom(half: half)
        zoom.pinch(0.4, about: .zero, now: 0)
        XCTAssertLessThan(zoom.scale, 1, "smaller than the page, a little")
        XCTAssertGreaterThan(zoom.scale, 0.6)
        zoom.release(now: 0)
        settled(&zoom, from: 0)
        XCTAssertEqual(zoom.scale, 1)
        XCTAssertEqual(zoom.offset, .zero)
        XCTAssertFalse(zoom.zoomed)

        zoom.pinch(20, about: SIMD2(0.1, 0.4), now: 10)
        XCTAssertGreaterThan(zoom.scale, StoryZoom.most)
        XCTAssertLessThan(zoom.scale, StoryZoom.most + 2, "never far past the most")
        zoom.release(now: 10)
        settled(&zoom, from: 10)
        XCTAssertEqual(zoom.scale, StoryZoom.most)

        // Dragged past the page's edge it follows less and less, and returns to the edge.
        let reach = StoryZoom.reach(StoryZoom.most, half: half)
        zoom.pan(.zero, now: 20)
        zoom.pan(SIMD2(5, 0), now: 20)
        XCTAssertGreaterThan(zoom.offset.x, reach.x)
        XCTAssertLessThan(zoom.offset.x, reach.x + 1)
        let near = zoom.offset.x
        zoom.pan(SIMD2(10, 0), now: 20)
        XCTAssertGreaterThan(zoom.offset.x, near, "further still")
        XCTAssertLessThan(zoom.offset.x - near, 1)
        zoom.release(velocity: SIMD2(3, 0), now: 20)
        settled(&zoom, from: 20)
        XCTAssertEqual(zoom.offset.x, reach.x, accuracy: 1e-9)
    }

    func testAPanCarriesOnAndStopsAtTheEdge() {
        var zoom = StoryZoom(half: half)
        zoom.tapTwice(at: .zero, now: 0, still: true)
        XCTAssertEqual(zoom.scale, StoryZoom.tapped)
        // A drag is known for one a little after it began: the page moves from there, without a jump.
        zoom.pan(SIMD2(0.02, 0.01), now: 1)
        XCTAssertEqual(zoom.offset, .zero)
        zoom.pan(SIMD2(0.12, 0.05), now: 1)
        XCTAssertEqual(zoom.offset.x, 0.10, accuracy: 1e-9, "the page follows the finger")
        XCTAssertEqual(zoom.offset.y, 0.04, accuracy: 1e-9)
        zoom.release(velocity: SIMD2(0.4, 0), now: 1)
        zoom.step(1.1)
        let soon = zoom.offset.x
        XCTAssertGreaterThan(soon, 0.10, "it carries on")
        settled(&zoom, from: 1)
        XCTAssertEqual(zoom.offset.x, 0.10 + 0.4 / StoryZoom.slowing, accuracy: 1e-3, "as far as its speed takes it")
        // Thrown hard, it stops at the edge and not beyond.
        zoom.pan(.zero, now: 20)
        zoom.release(velocity: SIMD2(40, 40), now: 20)
        var furthest = SIMD2<Double>(0, 0)
        for i in 1...600 { zoom.step(20 + Double(i) / 60); furthest = simd_max(furthest, zoom.offset) }
        let reach = StoryZoom.reach(StoryZoom.tapped, half: half)
        XCTAssertEqual(zoom.offset.x, reach.x, accuracy: 1e-9)
        XCTAssertEqual(zoom.offset.y, reach.y, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(furthest.x, reach.x + 1e-9)
        // With Reduce Motion it's simply there.
        zoom.pan(.zero, now: 40)
        zoom.pan(SIMD2(-0.2, 0), now: 40)
        zoom.release(velocity: SIMD2(-1, 0), now: 40, still: true)
        XCTAssertFalse(zoom.moving)
    }

    func testAPanDoesNothingAtTheWholePage() {
        var zoom = StoryZoom(half: half)
        zoom.pan(SIMD2(0.3, 0.1), now: 0)
        XCTAssertEqual(zoom.offset, .zero, "a swipe is left to turn the page")
        XCTAssertFalse(zoom.zoomed)
        zoom.release(velocity: SIMD2(2, 0), now: 0)
        XCTAssertEqual(zoom, StoryZoom(half: half))
    }

    func testTwoTapsGoInOnTheSpotAndBackOut() {
        var zoom = StoryZoom(half: half)
        let spot = SIMD2(0.1, 0.2)
        zoom.tapTwice(at: spot, now: 0)
        XCTAssertTrue(zoom.zoomed, "at once a drag moves the page")
        settled(&zoom, from: 0)
        XCTAssertEqual(zoom.scale, StoryZoom.tapped)
        XCTAssertEqual(simd_distance(zoom.place(spot), spot), 0, accuracy: 1e-9, "the spot stays where it was tapped")
        // Near a corner the page's edge stops at the screen's.
        zoom.tapTwice(at: spot, now: 5)
        settled(&zoom, from: 5)
        XCTAssertEqual(zoom, StoryZoom(half: half))
        zoom.tapTwice(at: SIMD2(0.49, half - 0.01), now: 10, still: true)
        XCTAssertGreaterThanOrEqual(zoom.place(SIMD2(0.5, half)).x, 0.5)
        XCTAssertGreaterThanOrEqual(zoom.place(SIMD2(0.5, half)).y, half)
        XCTAssertEqual(simd_distance(zoom.place(SIMD2(0.49, half - 0.01)), SIMD2(0.49, half - 0.01)), 0, accuracy: 1e-9)
        // Wherever it's pinched to and let go, the page's edges end up at the screen's or beyond.
        zoom.pinch(1.2, about: SIMD2(-0.5, -half), now: 11)
        zoom.pinch(0.5, about: SIMD2(-0.5, -half), now: 11)
        zoom.release(now: 11)
        settled(&zoom, from: 11)
        for corner in [SIMD2(0.5, half), SIMD2(-0.5, -half)] { let at = zoom.place(corner); XCTAssertGreaterThanOrEqual(abs(at.x), 0.5 - 1e-9); XCTAssertGreaterThanOrEqual(abs(at.y), half - 1e-9) }
        // VoiceOver's zoom doubles and halves, within the limits.
        zoom.reset()
        zoom.nudge(closer: true, now: 0, still: true); XCTAssertEqual(zoom.scale, 2)
        zoom.nudge(closer: true, now: 0, still: true); XCTAssertEqual(zoom.scale, 4)
        zoom.nudge(closer: true, now: 0, still: true); XCTAssertEqual(zoom.scale, 4)
        zoom.nudge(closer: false, now: 0, still: true); zoom.nudge(closer: false, now: 0, still: true); zoom.nudge(closer: false, now: 0, still: true)
        XCTAssertEqual(zoom, StoryZoom(half: half))
    }

    /// Everything on the tree's page moves as one, so what hangs on the tree stays on it.
    func testThePageMovesAsOne() {
        var words = StoryWords()
        words.style = .hearth
        let months = StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: (0..<5).map { StoryPhoto(id: "m\(m)p\($0)", date: start) }, total: 5)
        }
        let book = StoryBook(months: months, words: words), stage = StoryStage(book: book, height: 2 * half)
        let draws = stage.draws(at: Double(book.count - 1), t: 3, stir: 0, sinceEnd: 100) { _ in 1 }
        var zoom = StoryZoom(half: half)
        XCTAssertEqual(zoom.apply(draws).count, draws.count, "untouched at the whole page")
        zoom.tapTwice(at: SIMD2(0.1, 0.05), now: 0, still: true)
        let detail = SIMD4(-0.48, -0.70, 0.48, 0.58), close = zoom.apply(draws, detail: detail, shown: 1)
        XCTAssertEqual(close.count, draws.count + 1, "and the finer picture of the tree")
        let scene = try! XCTUnwrap(draws.first { $0.texture == "scene" }), s = Float(zoom.scale), o = SIMD2<Float>(Float(zoom.offset.x), Float(zoom.offset.y))
        var seen = 0
        for (before, after) in zip(draws, close.filter { $0.texture != "scene-detail" }) {
            let kind = StorySprite.Kind(rawValue: before.sprite.look.y)
            if kind == .backdrop || kind == .grade { XCTAssertEqual(before.sprite.place, after.sprite.place, "the sky and the lens stay"); continue }
            // Where it was on the tree's picture, it still is.
            let was = (before.sprite.place.xy - scene.sprite.place.xy), isNow = (after.sprite.place.xy - (o + s * scene.sprite.place.xy)) / s
            XCTAssertEqual(simd_distance(was, isNow), 0, accuracy: 1e-5)
            XCTAssertEqual(after.sprite.place.z, before.sprite.place.z * s, accuracy: 1e-5)
            seen += 1
        }
        XCTAssertGreaterThan(seen, 30, "tree, lights, ornaments, threads, star, letter")
        // The finer picture lies exactly over its part of the tree's.
        let fine = try! XCTUnwrap(close.first { $0.texture == "scene-detail" }), whole = try! XCTUnwrap(close.first { $0.texture == "scene" })
        XCTAssertEqual(fine.sprite.place.x - fine.sprite.place.z, whole.sprite.place.x + s * Float(detail.x), accuracy: 1e-5)
        XCTAssertEqual(fine.sprite.place.y + fine.sprite.place.w, whole.sprite.place.y + s * Float(detail.w), accuracy: 1e-5)
        XCTAssertEqual(fine.sprite.look.z, 1, accuracy: 1e-5, "all of it by this close")
        // The garland is out of the way.
        XCTAssertEqual(try XCTUnwrap(close.first { $0.texture == "garland" }).sprite.look.z, 0)
    }
}

private extension SIMD4 where Scalar == Float { var xy: SIMD2<Float> { SIMD2(x, y) } }
