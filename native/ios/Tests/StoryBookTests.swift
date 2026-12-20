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
