import AVFoundation
import XCTest
@testable import WakeOn

final class StoryBookTests: XCTestCase {
    private func months(_ photosPerMonth: Int = 5) -> [StoryPicker.Month] {
        StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: (0..<photosPerMonth).map { StoryPhoto(id: "m\(m)p\($0)", date: start) }, total: photosPerMonth)
        }
    }

    func testEveryMonthWithPhotosGetsAPage() {
        var months = months()
        months[3].candidates = []
        let book = StoryBook(months: months, words: StoryWords())
        XCTAssertEqual(book.pages.count, 11)
        XCTAssertEqual(book.count, 13)
        XCTAssertFalse(book.pages.contains { $0.line.isEmpty })
    }

    func testTheUsersWordsAndGlobePhotoAreUsed() {
        let months = months(), key = StoryWords.key(months[2].start)
        var words = StoryWords()
        words.lines[key] = "We got snowed in."
        words.mains[key] = "m2p3"
        let page = StoryBook(months: months, words: words).pages[2]
        XCTAssertEqual(page.line, "We got snowed in.")
        XCTAssertEqual(page.photos, ["m2p3", "m2p0", "m2p1", "m2p2", "m2p4"])
        words.mains[key] = "swapped out since"
        XCTAssertEqual(StoryBook(months: months, words: words).pages[2].main, "m2p0")
    }

    func testWordsAreKept() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var words = StoryWords()
        words.letter = "Hi"
        words.save(to: file)
        XCTAssertEqual(StoryWords.load(from: file), words)
    }

    /// The video turns each page once, in time with whole bars, and rests on each.
    func testTheFilmVisitsEveryPage() {
        let timing = StoryTiming(count: 14)
        XCTAssertEqual(timing.length / (12 * StoryMusic.bar), 4, accuracy: 1e-9, "four verses")
        XCTAssertEqual(StoryMusic.melody.map(\.1).reduce(0, +), 72)
        for page in 0..<14 { XCTAssertEqual(timing.position(at: (Double(page) + 0.6) * StoryTiming.page), Double(page), accuracy: 1e-9) }
        XCTAssertEqual(timing.position(at: timing.length), 13)
        XCTAssertGreaterThan(timing.sinceEnd(at: timing.length), 12, "time to read the letter")
    }

    func testFacesStayInTheCrop() {
        let size = CGSize(width: 4000, height: 3000), face = CGRect(x: 3500, y: 200, width: 300, height: 400)
        let crop = StoryArt.square(around: [face], in: size)
        XCTAssertTrue(crop.contains(face))
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(crop))
        XCTAssertEqual(StoryArt.square(around: [], in: size), CGRect(x: 500, y: 0, width: 3000, height: 3000))
    }

    /// The ornaments you tap are the ones drawn, and none covers the globe's middle.
    func testOrnamentsHangOnThePage() {
        let book = StoryBook(months: months(), words: StoryWords())
        for height in [16.0 / 9, 2868.0 / 1320] {
            let places = StoryStage(book: book, height: height).ornaments(of: book.pages[0], t: 3)
            XCTAssertEqual(places.map(\.photo), Array(book.pages[0].photos.dropFirst()))
            for p in places {
                XCTAssertLessThan(abs(p.x) + p.r, 0.5)
                XCTAssertGreaterThan(hypot(p.x - StoryStage.globe.x, p.y - StoryStage.globe.y), StoryStage.globe.r * 0.9)
            }
        }
    }

    /// An iPhone's GPU takes as long as it's given, so its time alone must not cost detail.
    func testTheGlobeKeepsItsDetailUntilFramesAreLate() {
        var pace = GlobePace()
        for _ in 0..<1980 { pace.spent(0.016); _ = pace.frame(after: 1 / 60) }
        XCTAssertEqual(pace.detail, 0.9, accuracy: 0.001)
        for _ in 0..<90 { pace.spent(0.02); _ = pace.frame(after: 1 / 30) }
        let less = pace.detail
        XCTAssertLessThan(less, 0.8)
        for _ in 0..<1980 { pace.spent(0.016); _ = pace.frame(after: 1 / 60) }
        XCTAssertLessThan(pace.detail, 0.9, "what was too much isn't tried again")
        XCTAssertGreaterThanOrEqual(pace.detail, less)
    }

    /// A mask with steps in it gives a smooth outline, and the paper round it is only a thin line.
    func testCutOutsHaveAFineSmoothEdge() throws {
        let side = 512, steps = 8, photo = try XCTUnwrap(StoryArt.canvas(side, side)), small = try XCTUnwrap(StoryArt.canvas(side, side))
        photo.setFillColor(UIColor.red.cgColor)
        photo.fill(CGRect(x: 0, y: 0, width: side, height: side))
        small.setFillColor(UIColor.black.cgColor)
        small.fill(CGRect(x: 0, y: 0, width: side, height: side))
        small.setFillColor(UIColor.white.cgColor)
        for y in stride(from: 0, to: side, by: steps) { for x in stride(from: 0, to: side, by: steps) where hypot(Double(x - 256), Double(y - 256)) < 150 {
            small.fill(CGRect(x: x, y: y, width: steps, height: steps))
        } }
        let cut = try XCTUnwrap(StoryArt.trimmed(XCTUnwrap(photo.makeImage()), to: CIImage(cgImage: XCTUnwrap(small.makeImage()))))
        let canvas = try XCTUnwrap(StoryArt.canvas(side, side))
        canvas.draw(cut, in: CGRect(x: 0, y: 0, width: side, height: side))
        let data = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
        // Along the middle row from the left: nothing, a little paper, then the photo.
        let row = (0..<256).map { x in (green: data[(256 * side + x) * 4 + 1], alpha: data[(256 * side + x) * 4 + 3]) }
        let paper = row.filter { $0.green > 110 }.count
        XCTAssertTrue((1...5).contains(paper), "\(paper) pixels of paper")
        XCTAssertEqual(row[0].alpha, 0)
        XCTAssertEqual(row[200].alpha, 255)
        XCTAssertGreaterThan(row.filter { (30...225).contains($0.alpha) }.count, 1, "soft, not a staircase")
    }

    /// Someone sliced by the photo's top or side would stand in the globe with a straight edge.
    func testPeopleCutOffByThePhotoAreNoticed() throws {
        func people(_ rect: CGRect) throws -> Bool {
            let canvas = try XCTUnwrap(StoryArt.canvas(512, 512))
            canvas.setFillColor(UIColor.red.cgColor)
            canvas.fillEllipse(in: rect)   // y up
            return StoryArt.cutOff(try XCTUnwrap(canvas.makeImage()))
        }
        XCTAssertFalse(try people(CGRect(x: 100, y: -200, width: 300, height: 600)), "cut by the bottom only: that's under the snow")
        XCTAssertTrue(try people(CGRect(x: 100, y: 100, width: 300, height: 600)), "top")
        XCTAssertTrue(try people(CGRect(x: -150, y: 100, width: 300, height: 300)), "left")
        XCTAssertTrue(try people(CGRect(x: 350, y: 100, width: 300, height: 300)), "right")
        // It looks further out in steps, stays in the photo, and stops at its edge.
        let size = CGSize(width: 1200, height: 1800)
        var crop = CGRect(x: 0, y: 1200, width: 600, height: 600), steps = 0
        while let more = StoryArt.wider(crop, in: size) {
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(more))
            (crop, steps) = (more, steps + 1)
        }
        XCTAssertEqual(crop.width, 1200)
        XCTAssertEqual(steps, 3)
    }

    @MainActor
    func testAShortFilmHasPictureAndSound() async throws {
        let renderer = try XCTUnwrap(StoryRenderer())
        for style in [GlobeStyle.classic, .hearth] {
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words)
            await renderer.prepare(book)
            let url = try await StoryFilm.make(book, with: renderer, seconds: 6...7.5) { _ in }
            defer { try? FileManager.default.removeItem(at: url) }
            let asset = AVURLAsset(url: url)
            let length = try await asset.load(.duration).seconds
            XCTAssertEqual(length, 1.5, accuracy: 0.1)
            let size = try await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 1080, height: 1920))
            let sound = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(sound.count, 1)
        }
    }
}
