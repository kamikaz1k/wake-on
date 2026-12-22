import AVFoundation
import Metal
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

    /// Exchanging a photo changes that one only: where the others are, and what they hang in, stays.
    func testAnExchangedPhotoTakesTheOthersPlace() {
        var before = months()
        before[2].candidates.append(StoryPhoto(id: "new", date: before[2].start))
        var after = before, words = StoryWords()
        words.swap(StoryBook(months: before, words: words).pages[2], ornament: 2)
        let book = StoryBook(months: before, words: words), page = book.pages[2]
        for old in [page.main, page.photos[3]] {
            // As the scanner does it: a chosen photo goes first.
            after[2].candidates = [StoryPhoto(id: "new", date: before[2].start)] + before[2].candidates.filter { $0.id != old && $0.id != "new" }
            var followed = words
            followed.follow(from: before, to: after)
            let now = StoryBook(months: after, words: followed)
            XCTAssertEqual(now.pages[2].photos, page.photos.map { $0 == old ? "new" : $0 })
            XCTAssertEqual(now.pages[2].photos.map(now.design), page.photos.map(book.design))
            let once = followed
            followed.follow(from: before, to: after)
            XCTAssertEqual(followed, once, "following it twice changes nothing")
        }
        // New photos found in a scan come in as usual.
        var none = words
        none.follow(from: before, to: before)
        XCTAssertEqual(none, words)
    }

    /// A scanner with nine photos in every month, best first.
    @MainActor private func editor(_ photosPerMonth: Int = 9) async throws -> StoryEditor {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let photos = StoryPicker.months(endingAt: Date()).enumerated().flatMap { m, start in
            (0..<photosPerMonth).map { StoryPhoto(id: "m\(m)p\($0)", date: start.addingTimeInterval(Double($0) * 40_000), look: 1 - Double($0) / 20) }
        }
        try PropertyListEncoder().encode(photos).write(to: folder.appendingPathComponent("photos.plist"))
        let scanner = StoryScanner(folder: folder)
        await scanner.restore()
        return StoryEditor(words: StoryWords(), scanner: scanner)
    }

    /// The builder: any place on a page, by itself, and the others never move.
    @MainActor func testAnyPlaceCanBeChangedFromTheBuilder() async throws {
        let editor = try await editor(), first = editor.book, page = first.pages[4]
        var want = page.photos
        want[3] = "m4p7"
        editor.put("m4p7", at: 3, on: page)
        XCTAssertEqual(editor.book.pages[4].photos, want)
        want[3] = "m4p8"
        editor.put("m4p8", at: 3, on: page)
        XCTAssertEqual(editor.book.pages[4].photos, want, "the one tried before is gone again")
        // Another place, straight after.
        want[1] = "m4p7"
        editor.put("m4p7", at: 1, on: editor.book.pages[4])
        XCTAssertEqual(editor.book.pages[4].photos, want)
        want.swapAt(1, 4)
        editor.trade(1, 4, on: page.start)
        XCTAssertEqual(editor.book.pages[4].photos, want)
        want.swapAt(0, 2)
        editor.put(want[0], at: 0, on: editor.book.pages[4])
        XCTAssertEqual(editor.book.pages[4].photos, want, "one that hangs there trades places")
        // The cover's ornaments come from the book.
        let other = try XCTUnwrap(first.pages[7].photos.last)
        var cover = editor.book.cover
        cover[2] = other
        editor.put(other, at: 2, on: nil)
        XCTAssertEqual(editor.book.cover, cover)
        editor.put("m1p9", at: 2, on: nil)
        XCTAssertFalse(editor.book.cover.contains("m1p9"))
        while editor.canUndo { editor.undo() }
        XCTAssertEqual(editor.book, first)
    }

    /// Tapping through a month's photos: each takes the first one's place, and nothing else moves.
    @MainActor func testPhotosAreGoneThroughInAMonthsGlobe() async throws {
        let editor = try await editor(), first = editor.book, page = first.pages[4]
        XCTAssertEqual(page.photos.count, 5)
        editor.put("m4p7", on: page)
        XCTAssertEqual(editor.book.pages[4].photos, ["m4p7"] + page.photos.dropFirst())
        editor.put("m4p8", on: page)
        XCTAssertEqual(editor.book.pages[4].photos, ["m4p8"] + page.photos.dropFirst(), "the one tried before is gone again")
        editor.put(page.photos[2], on: page)
        XCTAssertEqual(editor.book.pages[4].main, page.photos[2])
        XCTAssertEqual(Set(editor.book.pages[4].photos), Set(page.photos), "one on the page trades places")
        XCTAssertEqual(editor.book.pages[5], first.pages[5])
        // What they hang in stays too.
        XCTAssertEqual(page.photos.map(editor.book.design), page.photos.map(first.design))
        // Back one at a time, all the way.
        editor.undo()
        XCTAssertEqual(editor.book.pages[4].main, "m4p8")
        editor.undo()
        XCTAssertEqual(editor.book.pages[4].main, "m4p7")
        editor.undo()
        XCTAssertEqual(editor.book, first)
        XCTAssertFalse(editor.canUndo)
        // Once settled, the next is chosen on top of it.
        editor.put("m4p7", on: page)
        editor.settle()
        editor.put(page.photos[1], on: editor.book.pages[4])
        XCTAssertEqual(Set(editor.book.pages[4].photos), Set(["m4p7"] + page.photos.dropFirst()))
    }

    /// The view hears of the new months as well; by then the words have gone along.
    @MainActor func testChangesAreFollowedOnce() async throws {
        let editor = try await editor(), before = editor.scanner.months, page = editor.book.pages[2]
        editor.put("m2p8", on: page)
        let words = editor.words
        editor.follow(from: before, to: editor.scanner.months)
        XCTAssertEqual(editor.words, words)
        let changed = editor.scanner.months
        editor.undo()
        editor.follow(from: changed, to: editor.scanner.months)
        XCTAssertEqual(editor.words, StoryWords())
    }

    @MainActor func testAPhotoJoinsAMonthWithRoom() async throws {
        let editor = try await editor(3), page = editor.book.pages[6]
        // Three photos, all on the page; one taken out leaves room.
        editor.scanner.choice = StoryScanner.Choices(rejected: [page.photos[2]], chosen: [])
        let two = editor.book.pages[6]
        XCTAssertEqual(two.photos.count, 2)
        editor.put(page.photos[2], on: two)
        XCTAssertEqual(editor.book.pages[6].main, page.photos[2])
        XCTAssertEqual(Set(editor.book.pages[6].photos), Set(page.photos), "nothing had to go")
    }

    /// In the builder an ornament is exchanged also where there's room; the empty place adds one.
    @MainActor func testOneMoreIsHungInTheEmptyPlace() async throws {
        let editor = try await editor(4), page = editor.book.pages[6]
        editor.scanner.choice = StoryScanner.Choices(rejected: [page.photos[2], page.photos[3]], chosen: [])
        let two = editor.book.pages[6]
        editor.put(page.photos[2], at: 1, on: two)
        XCTAssertEqual(editor.book.pages[6].photos, [two.main, page.photos[2]])
        editor.undo()
        XCTAssertEqual(editor.book.pages[6], two)
        editor.put(page.photos[3], at: 2, on: two)
        XCTAssertEqual(editor.book.pages[6].photos, two.photos + [page.photos[3]])
        editor.put(page.photos[2], at: 2, on: two)
        XCTAssertEqual(editor.book.pages[6].photos, two.photos + [page.photos[2]], "trying another doesn't add up")
    }

    @MainActor func testWordsAndLooksCanBeTakenBack() async throws {
        let editor = try await editor()
        editor.change { $0.style = .palace }
        editor.change { $0.style = .palace }
        editor.change { $0.hangAll(in: .crystal) }
        editor.remember()
        for letter in "Hi" { editor.words.title += String(letter) }
        editor.undo()
        XCTAssertEqual(editor.words.title, "Our Year")
        editor.undo()
        XCTAssertNil(editor.words.allOrnaments)
        editor.undo()
        XCTAssertEqual(editor.words, StoryWords(), "choosing the same again isn't a change")
        XCTAssertFalse(editor.canUndo)
    }

    /// Christmas Eve by the phone's own clock; the owner's builds have it already.
    func testItOpensOnChristmasEve() throws {
        for zone in ["America/Toronto", "Asia/Tokyo", "Pacific/Honolulu"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let eve = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24)))
            XCTAssertFalse(StoryGate.isOpen(eve.addingTimeInterval(-1), mine: false, calendar: calendar), zone)
            XCTAssertTrue(StoryGate.isOpen(eve, mine: false, calendar: calendar), zone)
            XCTAssertTrue(StoryGate.isOpen(eve.addingTimeInterval(40 * 86400), mine: false, calendar: calendar), "and stays")
            XCTAssertTrue(StoryGate.isOpen(eve.addingTimeInterval(-9 * 86400), mine: true, calendar: calendar))
            // A phone set to another calendar counts other years.
            var buddhist = Calendar(identifier: .buddhist)
            buddhist.timeZone = calendar.timeZone
            XCTAssertFalse(StoryGate.isOpen(eve.addingTimeInterval(-1), mine: false, calendar: buddhist))
        }
    }

    /// Before there's a book: a globe with nothing in it, and what's been found hanging by it.
    func testTheFirstScreensGlobeIsEmpty() {
        let book = StoryBook.empty(StoryWords(), hanging: ["one", "two"])
        XCTAssertTrue(book.pages.isEmpty)
        XCTAssertEqual(book.cover, ["", "one", "two"])
        XCTAssertNotEqual(book.design("one"), book.design("two"))
        XCTAssertNotNil(StoryStage(book: book, height: 2868.0 / 1320).moment(at: 0), "the globe is there")
    }

    /// The box stands where the globe stood, so neither globe nor its glass is drawn.
    func testTheTableIsBareForTheGift() {
        for style in GlobeStyle.allCases {
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words)
            func count(_ bare: Bool) -> Int { StoryStage(book: book, height: 2868.0 / 1320, bare: bare).draws(at: 3, t: 0, stir: 0, sinceEnd: 0) { _ in 1 }.count }
            if style == .classic { XCTAssertLessThan(count(true), count(false)) } else { XCTAssertLessThanOrEqual(count(true), count(false)) }
        }
    }

    /// The words stay clear of the beads and of the stand, on every phone.
    func testWhereTheWordsAre() {
        for (width, height) in [(440.0, 956.0), (402, 874), (390, 844), (375, 667)] {
            let y = StoryStage(book: StoryBook(months: months(), words: StoryWords()), height: height / width).textY
            XCTAssertGreaterThan(y, 0.63); XCTAssertLessThanOrEqual(y, height / width / 2 - 0.1)
        }
    }

    /// Holding the globe or the words changes them; beside them there's nothing to hold.
    func testWhatCanBeHeld() {
        for style in GlobeStyle.allCases {
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words), stage = StoryStage(book: book, height: 2868.0 / 1320)
            for page in [0, 5] {
                let ball = stage.place(at: Double(page))
                XCTAssertEqual(stage.part(at: (ball.x, ball.y), page: page), .globe, "\(style)")
                XCTAssertEqual(stage.part(at: (0, 0.74), page: page), .words, "\(style)")
                XCTAssertEqual(stage.part(at: (0, 0.58), page: page), .stand, "\(style)")
                XCTAssertNil(stage.part(at: (0.47, 0.5), page: page), "\(style)")
            }
            XCTAssertNil(stage.part(at: (0, 0.1), page: book.count - 1), "the tree isn't a globe")
            XCTAssertEqual(stage.part(at: (0, 0.74), page: book.count - 1), .words)
        }
    }

    /// The globe on the main screen: the page's globe in the outline of the picture that ships.
    func testTheGlobeIsCutFromItsPage() throws {
        let page = try XCTUnwrap(StoryArt.canvas(900, 1956))
        page.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        page.fill(CGRect(x: 0, y: 0, width: 900, height: 1956))
        let image = try XCTUnwrap(page.makeImage())
        for style in GlobeStyle.allCases {
            let cut = try XCTUnwrap(StoryKeepsake.cut(image, style), "\(style) has its picture"), w = cut.width, h = cut.height
            XCTAssertEqual(Double(w) / Double(h), StoryKeepsake.shape, accuracy: 0.005)
            let canvas = try XCTUnwrap(StoryArt.canvas(w, h)), data = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
            canvas.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
            func alpha(_ x: Double, _ y: Double) -> UInt8 { data[Int(y * Double(w)) * canvas.bytesPerRow + Int(x * Double(w)) * 4 + 3] }
            let ball = StoryKeepsake.ball(style)
            for (x, y, seen) in [(0.5, ball.y, true), (0.5 - ball.r * 0.93, ball.y, true), (0.5, ball.y - ball.r * 0.93, true), (0.5, ball.y - ball.r * 1.06, false), (0.01, ball.y - ball.r, false), (0.99, ball.y - ball.r, false)] where y > 0 {
                XCTAssertEqual(alpha(x, y) > 128, seen, "\(style) \(x) \(y)")
            }
        }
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

    /// Nothing on any page of any style touches anything else, the globe or the screen's edge.
    func testNothingHangsInTheWay() throws {
        for style in GlobeStyle.allCases where style != .classic {
            if style != .classic, let device = MTLCreateSystemDefaultDevice() { XCTAssertEqual(Double(try GlobeDesign(style, device: device).info.yc), style.rise, accuracy: 0.01) }
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words)
            for height in [16.0 / 9, 2622.0 / 1206, 2868.0 / 1320] {
                let stage = StoryStage(book: book, height: height), globe = stage.place(at: 1)
                for (i, page) in book.pages.enumerated() {
                    let hung = stage.ornaments(of: page).map(\.hung), flakes = stage.flakes(page: i + 1, t: 0).map(\.hung), all = hung + flakes
                    XCTAssertGreaterThanOrEqual(flakes.count, 1, "\(style) \(height) \(page.month)")
                    for (n, a) in all.enumerated() {
                        let place = "\(style) \(height) month \(page.month), \(n)"
                        XCTAssertLessThan(abs(a.x) + a.r, 0.5, place)
                        XCTAssertGreaterThan(hypot(a.x - globe.x, a.y - globe.y), globe.r + a.r, place + ": clear of the glass")
                        for b in all.dropFirst(n + 1) {
                            XCTAssertGreaterThan(hypot(a.x - b.x, a.y - b.y), a.r + b.r + 0.02, place + ": room between")
                            XCTAssertGreaterThan(abs(a.x - b.x), a.y < b.y ? a.r : b.r, place + ": no thread across")
                        }
                    }
                }
            }
        }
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
        func run(ready: (Double) -> Double, still: Bool = false) -> (hid: Double, whole: Double) {
            var storm = StoryStorm(), t = 0.0, hid = 0.0
            while !storm.over, t < 60 {
                storm.step(1 / 60, ready: ready(t), still: still)
                t += 1 / 60
                if storm.covers { hid = t; XCTAssertEqual(storm.share(still: still), 1, "hides everything"); XCTAssertEqual(storm.wind, 1) }
            }
            XCTAssertLessThan(storm.share(still: still), 0.02, "nothing left to vanish at once")
            return (hid, t)
        }
        XCTAssertEqual(run(ready: { _ in 1 }).hid, StoryStorm.least, accuracy: 0.05)
        XCTAssertEqual(run(ready: { $0 < 4 ? 0.9 : 1 }).hid, 4, accuracy: 0.05)
        XCTAssertEqual(run(ready: { _ in 0.5 }).hid, StoryStorm.most, accuracy: 0.05)
        let calm = run(ready: { _ in 1 }, still: true)
        XCTAssertLessThan(calm.whole - calm.hid, 1.2, "Reduce Motion: a short fade")
    }

    /// The storm is simulated: it fills the room and hides the page, its snow goes round the globe
    /// and not through it, and once it clears the snow comes down and lies on the table.
    @MainActor func testTheStormsSnowIsReal() throws {
        let renderer = try XCTUnwrap(StoryRenderer()), height = 2.17, globe = (x: 0.0, y: 0.1, r: 0.3)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StoryRenderer.format, width: 220, height: 477, mipmapped: false)
        d.usage = .renderTarget
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: d))
        func frame(_ storm: StoryStorm, _ dt: Double) throws -> (pixels: [UInt8], flakes: [(p: SIMD4<Float>, v: SIMD4<Float>)]) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            let commands = try XCTUnwrap(renderer.encode([], to: pass, height: height, storm: (storm, globe, .ormolu, dt, false)))
            commands.commit(); commands.waitUntilCompleted()
            XCTAssertNil(commands.error)
            var pixels = [UInt8](repeating: 0, count: 220 * 477 * 4)
            target.getBytes(&pixels, bytesPerRow: 880, from: MTLRegionMake2D(0, 0, 220, 477), mipmapLevel: 0)
            let flakes = try XCTUnwrap(renderer.air).flakes.contents().bindMemory(to: (SIMD4<Float>, SIMD4<Float>).self, capacity: StormAir.count)
            return (pixels, (0..<StormAir.count).map { (flakes[$0].0, flakes[$0].1) })
        }
        func through(_ f: [(p: SIMD4<Float>, v: SIMD4<Float>)]) -> Int { f.filter { $0.p.w == 0 && simd_distance(SIMD3($0.p.x, $0.p.y, $0.p.z), SIMD3(0, 0.1, 1)) < 0.299 }.count }
        var storm = StoryStorm(), shot = try frame(storm, 0)
        XCTAssertTrue(stride(from: 3, to: shot.pixels.count, by: 4).allSatisfy { shot.pixels[$0] >= 254 }, "nothing shows through, from the first frame")
        for _ in 0..<60 { storm.step(1 / 60, ready: 0, still: false); shot = try frame(storm, 1 / 60) }
        XCTAssertTrue(shot.flakes.allSatisfy { $0.p.w == 0 && $0.p.x.isFinite && $0.v.y.isFinite }, "it never runs out")
        XCTAssertEqual(through(shot.flakes), 0, "none inside the glass")
        let sideways = shot.flakes.map { Double($0.v.x) }, mean = sideways.reduce(0, +) / Double(sideways.count)
        XCTAssertLessThan(mean, -0.4, "the wind carries it")
        XCTAssertGreaterThan((sideways.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(sideways.count)).squareRoot(), 0.12, "each its own way")
        while !storm.over { storm.step(1 / 60, ready: 1, still: false); if !storm.over { shot = try frame(storm, 1 / 60); XCTAssertEqual(through(shot.flakes), 0) } }
        let lying = shot.flakes.filter { $0.p.w > 0 }
        XCTAssertGreaterThan(lying.count, 500, "some of it settled")
        XCTAssertTrue(lying.allSatisfy { abs($0.p.y - 0.64) < 1e-4 }, "on the table")
        XCTAssertLessThan(shot.pixels.max() ?? 255, 12, "and the page is clear")
        print("storm lying", lying.count, "blown away", shot.flakes.filter { $0.p.w < 0 }.count)
    }

    /// Trying photos on doesn't add up: each begins from the book as it was saved.
    func testTryingAPhotoOnTheCoverLeavesTheBookAlone() {
        let saved = StoryWords(), months = months()
        func book(_ words: StoryWords) -> StoryBook { StoryBook(months: months, words: words) }
        func tried(_ id: String) -> StoryWords { var words = saved; words.putOnCover(id, book: book(saved)); return words }
        _ = tried("one")
        XCTAssertEqual(book(tried("two")).cover, ["two"] + book(saved).cover.dropFirst())
        XCTAssertNil(saved.coverPick)
    }

    /// Any photo of the year can be in the cover's globe, and stays there whatever else changes.
    @MainActor func testTheCoverPhotoCanBePicked() throws {
        var words = StoryWords(), months = months()
        func book() -> StoryBook { StoryBook(months: months, words: words) }
        let usual = book().cover
        XCTAssertEqual(usual.first, book().pages.last?.main, "the last month's, until then")
        words.putOnCover("elsewhere", book: book())
        XCTAssertEqual(book().cover, ["elsewhere"] + usual.dropFirst())
        XCTAssertFalse(book().pages.contains { $0.photos.contains("elsewhere") }, "the months stay as they were")
        XCTAssertEqual(StoryRenderer.needs(book(), 0).globe, ["elsewhere"])
        words.style = .classic
        XCTAssertEqual(StoryRenderer.needs(book(), 0).globe, ["elsewhere"], "Winter Hills too")
        // Brought out by tapping an ornament, it hangs in its place, and can be brought back.
        words.swapCover(book(), ornament: 1)
        XCTAssertEqual(book().cover[0], usual[2]); XCTAssertEqual(book().cover[2], "elsewhere")
        words.hangAll(in: nil)
        XCTAssertNotNil(book().designs["elsewhere"])
        words.putOnCover("elsewhere", book: book())
        XCTAssertEqual(book().cover, ["elsewhere"] + usual.dropFirst())
        // A hanging photo leaves the book: the globe keeps the one that was picked.
        let gone = usual[1]
        for m in months.indices { months[m].candidates.removeAll { $0.id == gone } }
        XCTAssertEqual(book().cover.first, "elsewhere"); XCTAssertFalse(book().cover.contains(gone))
        // Saved, and read again; what was saved before there was such a choice still reads.
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)), words)
        XCTAssertNil(try JSONDecoder().decode(StoryWords.self, from: Data("{}".utf8)).coverPick)
        // Another takes its place and nothing is left of it; then back to the usual one.
        words.putOnCover("another", book: book())
        XCTAssertFalse(book().cover.contains("elsewhere"))
        words.putOnCover(nil, book: book())
        XCTAssertEqual(book().cover.first, book().pages.last?.main)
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
        XCTAssertFalse(book().cover.contains("gone"), "not with a photo that's no longer in the book")
        XCTAssertEqual(book().cover.first, before.cover[3], "the globe keeps its photo")
        XCTAssertEqual(Set(book().cover).count, 5)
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
                // The cover's hang as January's do.
                let first = stage.ornaments(of: StoryPage(month: 1, start: .distantPast, photos: book.cover, line: ""))[0]
                let cover = stage.ornament(at: (first.x, first.y), position: 0)
                XCTAssertEqual(cover?.ornament, style == .classic ? nil : 0)
                XCTAssertNil(stage.ornament(at: (first.x, first.y), position: Double(book.count - 1)), "nothing to put it in on the tree's page")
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
