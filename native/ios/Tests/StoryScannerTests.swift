import XCTest
@testable import WakeOn

/// The first scan can take an hour, so its findings must not be lost or redone.
@MainActor
final class StoryScannerTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSavedPicksShowWithoutAScan() async throws {
        let folder = try folder()
        let saved = (0..<7).map { StoryPhoto(id: "p\($0)", date: Date().addingTimeInterval(Double(-$0))) }
        try PropertyListEncoder().encode(saved).write(to: folder.appendingPathComponent("photos.plist"))
        let scanner = StoryScanner(folder: folder)
        XCTAssertEqual(scanner.state, .idle)
        await scanner.restore()
        XCTAssertEqual(scanner.state, .ready)
        XCTAssertEqual(scanner.months.map(\.total).reduce(0, +), 7)
    }

    func testAChosenPhotoTakesThePlaceOfAPickAndIsRemembered() async throws {
        let folder = try folder()
        let start = StoryPicker.months(endingAt: Date())[5]
        let saved = (0..<9).map { StoryPhoto(id: "p\($0)", date: start.addingTimeInterval(Double($0) * 86_400), look: 1 - Double($0) / 10) }
        try PropertyListEncoder().encode(saved).write(to: folder.appendingPathComponent("photos.plist"))
        let scanner = StoryScanner(folder: folder)
        await scanner.restore()
        XCTAssertEqual(scanner.all(in: scanner.months[5]).count, 9)
        scanner.use(saved[8], insteadOf: saved[1])
        XCTAssertEqual(scanner.months[5].picks.map(\.id), ["p0", "p2", "p3", "p4", "p8"])
        let again = StoryScanner(folder: folder)
        await again.restore()
        XCTAssertEqual(again.months, scanner.months)
        // Taking it back brings back what was there, now and next time.
        again.choice = StoryScanner.Choices(rejected: [], chosen: [])
        XCTAssertEqual(again.months[5].picks.map(\.id), ["p0", "p1", "p2", "p3", "p4"])
        let third = StoryScanner(folder: folder)
        await third.restore()
        XCTAssertEqual(third.months, again.months)
    }

    func testNothingSavedWaitsForTheFirstScan() async throws {
        let scanner = StoryScanner(folder: try folder())
        await scanner.restore()
        XCTAssertEqual(scanner.state, .idle)
    }

    /// As the first version saved them. If this fails, everyone's scan starts over.
    func testPhotosSavedByTheFirstVersionStillRead() throws {
        let first: [[String: Any]] = [["id": "a", "date": Date(), "favorite": true, "faces": 2, "faceQuality": 0.5,
                                       "look": 0.1, "utility": false, "pet": false]]
        let data = try PropertyListSerialization.data(fromPropertyList: first, format: .binary, options: 0)
        XCTAssertEqual(try PropertyListDecoder().decode([StoryPhoto].self, from: data).first?.faces, 2)
    }

    func testOnlyNewAndEditedPhotosAreLookedAt() {
        let then = Date(timeIntervalSince1970: 1000), now = Date(timeIntervalSince1970: 2000)
        let saved = StoryPhoto(id: "a", date: then, modified: then)
        XCTAssertTrue(StoryScanner.needsLook(nil, modified: then, edited: false))
        XCTAssertFalse(StoryScanner.needsLook(saved, modified: then, edited: true))
        XCTAssertFalse(StoryScanner.needsLook(saved, modified: now, edited: false), "a new favourite or album")
        XCTAssertTrue(StoryScanner.needsLook(saved, modified: now, edited: true))
    }
}
