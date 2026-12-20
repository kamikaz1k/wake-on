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
            for page in book.pages {
            let places = StoryStage(book: book, height: height).ornaments(of: page)
            XCTAssertEqual(places.map(\.photo), Array(page.photos.dropFirst()))
            XCTAssertEqual(places.filter(\.near).count, 1, "not all in one plane")
            XCTAssertEqual(places.filter(\.behind).count, 1)
            // They are all one size, so how large each looks and how far it's blurred follow from how far it is.
            for p in places { XCTAssertEqual(p.r * p.distance, StoryStage.ornamentSize, accuracy: 1e-9) }
            XCTAssertTrue(places.allSatisfy { ($0.blur > 0) == ($0.near || $0.behind) }, "the two under the garland are in focus")
            XCTAssertEqual(Set(places.map(\.r)).count, places.count, "no two look the same size")
            XCTAssertLessThan(places.map(\.r).max()! / places.map(\.r).min()!, 1.75, "but not too different")
            for p in places {
                XCTAssertLessThan(abs(p.x) + p.r, 0.5)
                XCTAssertGreaterThan(hypot(p.x - StoryStage.globe.x, p.y - StoryStage.globe.y), StoryStage.globe.r * 0.9)
            }
            }
        }
    }

    /// The book opens in a blizzard, which waits for what's behind it, but not for ever.
    func testTheStormClearsWhenThePageIsThere() {
        func run(ready: @escaping (Double) -> Double, still: Bool = false) -> (hid: Double, whole: Double) {
            var storm = StoryStorm(), t = 0.0, hid = 0.0
            XCTAssertFalse(storm.draws(height: 2.17, style: .ormolu, still: still).isEmpty, "there from the first frame")
            while !storm.over, t < 60 {
                storm.step(1 / 60, ready: ready(t), height: 2.17, still: still)
                t += 1 / 60
                if storm.covers { hid = t }
                let draws = storm.draws(height: 2.17, style: .ormolu, still: still)
                XCTAssertTrue(draws.allSatisfy { $0.texture == nil && $0.sprite.place.x.isFinite && $0.sprite.place.w > 0 }, "needs no pictures")
                if storm.covers {
                    XCTAssertEqual(draws[0].sprite.look.z, 1, "hides everything")
                    if !still { XCTAssertGreaterThan(draws.count, 250, "the air stays full") }
                }
            }
            XCTAssertTrue(storm.draws(height: 2.17, style: .ormolu, still: still).allSatisfy { $0.sprite.look.z < 0.02 }, "nothing left to vanish at once")
            return (hid, t)
        }
        XCTAssertEqual(run(ready: { _ in 1 }).hid, StoryStorm.least, accuracy: 0.05)
        XCTAssertEqual(run(ready: { $0 < 4 ? 0.9 : 1 }).hid, 4, accuracy: 0.05)
        XCTAssertEqual(run(ready: { _ in 0.5 }).hid, StoryStorm.most, accuracy: 0.05)
        let calm = run(ready: { _ in 1 }, still: true)
        XCTAssertLessThan(calm.whole - calm.hid, 1.2, "Reduce Motion: a short fade")
    }

    /// What the page in view needs is known, so it can come first.
    @MainActor func testWhatAPageNeeds() {
        let book = StoryBook(months: months(), words: StoryWords())
        let page = StoryRenderer.needs(book, 1), cover = StoryRenderer.needs(book, 0)
        XCTAssertEqual(page.globe + page.small, book.pages[0].photos)
        XCTAssertEqual(cover.globe + cover.small, book.cover)
        XCTAssertEqual(StoryRenderer.needs(book, book.count - 1).small, book.pages.map(\.main))
    }

    /// Tapping an ornament swaps it with the globe's photo; the others stay where they hang.
    func testAnOrnamentChangesPlacesWithTheGlobe() throws {
        var words = StoryWords()
        func page() -> StoryPage { StoryBook(months: months(), words: words).pages[3] }
        let start = page().photos
        words.swap(page(), ornament: 1)
        XCTAssertEqual(page().photos, [start[2], start[1], start[0], start[3], start[4]])
        words.swap(page(), ornament: 3)
        XCTAssertEqual(page().photos, [start[4], start[1], start[0], start[3], start[2]])
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)), words)
        // Photos that aren't the month's any more don't come back.
        words.orders[StoryWords.key(page().start)]?[2] = "gone"
        XCTAssertEqual(Set(page().photos), Set(start))
        XCTAssertEqual(page().main, start[4])
    }

    /// The cover is the first page anyone sees: its ornaments can be put in its globe too.
    func testTheCoversOrnamentsSwapToo() throws {
        var words = StoryWords()
        func book() -> StoryBook { StoryBook(months: months(), words: words) }
        let before = book()
        XCTAssertEqual(before.cover.count, 5)
        words.swapCover(before, ornament: 2)
        XCTAssertEqual(book().cover, [before.cover[3], before.cover[1], before.cover[2], before.cover[0], before.cover[4]])
        XCTAssertEqual(book().pages, before.pages, "the months keep theirs")
        XCTAssertEqual(StoryStage(book: book(), height: 2.17).contents(0).photo, before.cover[3])
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)), words)
        words.cover[1] = "gone"
        XCTAssertEqual(book().cover, before.cover, "not with a photo that's no longer in the book")
    }

    /// All five designs on every page, whatever is swapped; one photo, a page or the whole book can
    /// be changed, and it is remembered.
    func testPhotosHangInAMixOfDesignsUntilChosen() throws {
        var words = StoryWords()
        func book() -> StoryBook { StoryBook(months: months(), words: words) }
        let mixed = book()
        for page in mixed.pages { XCTAssertEqual(Set(page.photos.map(mixed.design)), Set(OrnamentDesign.allCases)) }
        XCTAssertGreaterThan(Set(mixed.pages.map { mixed.design($0.main) }).count, 3, "the tree has a mix too")
        XCTAssertTrue(words.hung(.book, nil, photo: nil, page: 1, of: mixed))
        words.swap(mixed.pages[2], ornament: 1)
        XCTAssertEqual(book().designs, mixed.designs, "swapping changes no design")

        let one = mixed.pages[3].photos[2], other = OrnamentDesign.allCases.first { $0 != mixed.design(one) }!
        words.hang([one], in: other, book: book())
        XCTAssertEqual(book().designs.filter { mixed.designs[$0.key] != $0.value }, [one: other], "only that one")
        XCTAssertTrue(words.hung(.photo, other, photo: one, page: 4, of: book()))
        XCTAssertFalse(words.hung(.book, nil, photo: nil, page: 4, of: book()))

        words.hang(book().hung(on: 6), in: .crystal, book: book())
        XCTAssertEqual(Set(book().pages[5].photos.map(book().design)), [.crystal])
        XCTAssertEqual(book().pages[6].photos.map(book().design), mixed.pages[6].photos.map(mixed.design), "not the next page")
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)), words)

        words.hangAll(in: .silvered)
        XCTAssertEqual(Set(book().designs.values), [.silvered], "the whole book, the ones chosen before too")
        words.hang(book().hung(on: 6), in: nil, book: book())
        XCTAssertEqual(Set(book().pages[5].photos.map(book().design)).count, 5, "one page mixed again")
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)), words)
        words.hangAll(in: nil)
        XCTAssertEqual(book().designs, mixed.designs)
        XCTAssertNil(try JSONDecoder().decode(StoryWords.self, from: Data("{}".utf8)).allOrnaments, "a book from before is a mix")
    }

    /// Every ornament on every page answers a finger a little off its middle, or on its neck.
    func testEveryOrnamentCanBeTapped() {
        for style in GlobeStyle.allCases {
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words)
            for height in [16.0 / 9, 2868.0 / 1320] {
                let stage = StoryStage(book: book, height: height)
                for index in 1..<(book.count - 1) {
                    for (i, o) in stage.ornaments(of: book.pages[index - 1]).enumerated() {
                        for (dx, dy) in [(0.0, 0.0), (0.6, 0.0), (-0.6, 0.0), (0.0, 0.7), (0.0, -1.2)] {
                            let hit = stage.ornament(at: (o.x + dx * o.r, o.y + dy * o.r), position: Double(index))
                            XCTAssertTrue(hit?.page == index && hit?.ornament == i, "\(style) page \(index) ornament \(i) at \(dx), \(dy)")
                        }
                    }
                    XCTAssertNil(stage.ornament(at: (0, 0.2), position: Double(index)), "the globe itself is for shaking")
                }
                let cover = stage.ornament(at: (0.35, 0.6 - height / 2), position: 0)
                XCTAssertEqual(cover?.ornament, style == .classic ? nil : 0)
                XCTAssertNil(stage.ornament(at: (0.35, 0.6 - height / 2), position: Double(book.count - 1)), "nothing to put it in on the tree's page")
            }
        }
    }

    /// It leaves its thread, vanishes in the globe's snow, and the other one comes out where it went in.
    func testTheFlightIntoTheGlobe() {
        let book = StoryBook(months: months(), words: StoryWords())
        typealias Flight = StoryStage.Flight
        let start = Flight.going(4, 1, after: 0), there = Flight.going(4, 1, after: Flight.there), back = Flight.returning(4, 1, after: 0)
        XCTAssertEqual(start, Flight(page: 4, ornament: 1))
        XCTAssertEqual(there, Flight(page: 4, ornament: 1, away: 1, alpha: 0, mist: 1))
        XCTAssertEqual(back, there, "nothing jumps when the photo changes")
        XCTAssertEqual(Flight.returning(4, 1, after: Flight.back), start, "nor when it's back")
        func crystals(_ flight: Flight?) -> [SIMD4<Float>] {
            StoryStage(book: book, height: 2.17, flight: flight).draws(at: 4, t: 9, stir: 0, sinceEnd: 0) { _ in 1 }.map(\.sprite)
                .filter { $0.look.y == StorySprite.Kind.crystal.rawValue && abs($0.place.x) < 0.5 }.map(\.place).sorted { $0.x < $1.x }
        }
        for (a, b) in zip(crystals(nil), crystals(start)) { XCTAssertLessThan(simd_distance(a, b), 1e-5) }
        XCTAssertNotNil(crystals(there).first { abs($0.x) < 0.001 && $0.z > 0.3 }, "as large as the globe, in its middle")
        XCTAssertEqual(StoryStage(book: book, height: 2.17, flight: there).moment(at: 4)?.turn.clear, 0)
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
