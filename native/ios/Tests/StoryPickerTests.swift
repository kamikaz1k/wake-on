import XCTest
@testable import WakeOn

final class StoryPickerTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Toronto")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private func photo(_ id: String, _ date: Date, look: Double = 0, faces: Int = 0, print: [Float]? = nil) -> StoryPhoto {
        StoryPhoto(id: id, date: date, faces: faces, faceQuality: faces > 0 ? 0.5 : 0, look: look,
                   print: print.map { $0.withUnsafeBytes { Data($0) } })
    }

    func testInDecemberTheYearIsJanuaryToDecember() {
        let months = StoryPicker.months(endingAt: at(12, 18), calendar: calendar)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months.first, at(1, 1, 0))
        XCTAssertEqual(months.last, at(12, 1, 0))
    }

    func testAMomentEndsWithAPauseOrAMove() {
        var away = photo("away", at(7, 1, 12, 40))
        var here = photo("here", at(7, 1, 12, 30))
        (here.latitude, here.longitude, away.latitude, away.longitude) = (43.65, -79.38, 43.80, -79.38)
        let moments = StoryPicker.moments([photo("evening", at(7, 1, 19)), away, here, photo("noon", at(7, 1, 12))])
        XCTAssertEqual(moments.map { $0.map(\.id) }, [["noon", "here"], ["away"], ["evening"]])
    }

    /// A party with thirty photos mustn't fill the month.
    func testPicksSpreadOverDifferentMoments() {
        let party = (0..<30).map { photo("party\($0)", at(5, 10, 14, $0), look: 0.9, faces: 3) }
        let others = [3, 8, 15, 22].map { photo("day\($0)", at(5, $0), look: 0.1) }
        let month = StoryPicker.year(party + others, now: at(12, 18), calendar: calendar)[4]
        XCTAssertEqual(month.total, 34)
        XCTAssertEqual(month.picks.filter { $0.id.hasPrefix("party") }.count, 1)
        XCTAssertEqual(month.picks.count, 5)
        XCTAssertEqual(month.picks.map(\.date), month.picks.map(\.date).sorted())
    }

    func testNearDuplicatesAreLeftOut() {
        let shots = [photo("a", at(3, 1, 12, 0), look: 0.5, print: [1, 0]), photo("b", at(3, 1, 12, 5), look: 0.6, print: [1, 0.1]),
                     photo("c", at(3, 1, 12, 6), look: 0.1, print: [0, 1])]
        XCTAssertEqual(StoryPicker.ranked(shots).map(\.id), ["b", "c"])
        XCTAssertEqual(StoryPicker.ranked([photo("x", at(3, 1), look: 0.2), photo("y", at(3, 1, 12, 0, second: 3))]).map(\.id), ["x"])
    }

    func testTheSameShotOnAnotherDayIsLeftOut() {
        let shots = [photo("a", at(3, 1), look: 0.5, print: [1, 0]), photo("again", at(3, 9), look: 0.4, print: [1, 0.1]),
                     photo("c", at(3, 20), look: 0.1, print: [0, 1])]
        XCTAssertEqual(StoryPicker.ranked(shots).map(\.id), ["a", "c"])
    }

    /// Swapping a photo out used to bring back its near-identical twin.
    func testASwapBringsInTheNextInLineNotATwin() {
        var photos = (1...7).map { (day: Int) -> StoryPhoto in
            var print = [Float](repeating: 0, count: 8)
            print[day] = 1
            return photo("day\(day)", at(6, day), look: 1 - Double(day) / 10, print: print)
        }
        photos.append(photo("twin", at(6, 1, 12, 1), look: 0.85, print: [0.1, 1, 0, 0, 0, 0, 0, 0]))
        func picks(_ rejected: Set<String>) -> [String] {
            StoryPicker.year(photos, now: at(12, 18), rejected: rejected, calendar: calendar)[5].picks.map(\.id)
        }
        XCTAssertEqual(picks([]), ["day1", "day2", "day3", "day4", "day5"])
        XCTAssertEqual(picks(["day1"]), ["day2", "day3", "day4", "day5", "day6"])
        XCTAssertEqual(picks(["day1", "day6"]), ["day2", "day3", "day4", "day5", "day7"])
    }

    func testAPhotoTheUserChoseIsInTheBook() {
        var photos = (1...8).map { photo("day\($0)", at(6, $0), look: 1 - Double($0) / 10) }
        photos[7].utility = true
        // Swapped out earlier, looks like a receipt, scores last: still the user's choice.
        let month = StoryPicker.year(photos, now: at(12, 18), rejected: ["day2", "day8"], chosen: ["day8"], calendar: calendar)[5]
        XCTAssertEqual(month.picks.map(\.id), ["day1", "day3", "day4", "day5", "day8"])
        XCTAssertEqual(Set(month.candidates.map(\.id)).count, month.candidates.count)
    }

    /// A month of 1,500 photos is ranked quickly enough to swap without a wait.
    func testABigMonthIsRankedQuickly() {
        let photos: [StoryPhoto] = (0..<1500).map { (i: Int) -> StoryPhoto in
            let print: [Float] = (0..<768).map { (n: Int) -> Float in sin(Float(i * 7 + n)) / 20 }
            let date = at(8, 1 + i % 28, 8 + i % 12, i % 60)
            return photo("p\(i)", date, look: Double(i % 97) / 97, print: print)
        }
        let started = Date()
        XCTAssertFalse(StoryPicker.ranked(photos).isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testPeopleAndFavouritesComeFirstAndReceiptsNever() {
        var favourite = photo("favourite", at(6, 1)), receipt = photo("receipt", at(6, 2), look: 1, faces: 1)
        favourite.favorite = true
        receipt.utility = true
        let june = StoryPicker.year([photo("view", at(6, 3), look: 0.4), photo("us", at(6, 4), look: 0.1, faces: 2), favourite, receipt],
                                    now: at(12, 18), calendar: calendar)[5]
        XCTAssertEqual(june.candidates.map(\.id), ["favourite", "us", "view"])
    }

    func testSwappingBringsInTheNextBest() {
        let photos = (1...7).map { photo("p\($0)", at(2, $0), look: 1 - Double($0) / 10) }
        let picks = { (out: Set<String>) in StoryPicker.year(photos, now: self.at(12, 18), rejected: out, calendar: self.calendar)[1].picks.map(\.id) }
        XCTAssertEqual(picks([]), ["p1", "p2", "p3", "p4", "p5"])
        XCTAssertEqual(picks(["p2"]), ["p1", "p3", "p4", "p5", "p6"])
    }

    func testThePhotoPermissionSaysPhotosArentUploaded() throws {
        let reason = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String)
        XCTAssertTrue(reason.contains("aren’t uploaded"))
    }
}
