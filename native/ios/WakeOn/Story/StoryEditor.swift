import Foundation

/// Every change to the book goes through here. It shows at once, and can be taken back.
@MainActor
@Observable
final class StoryEditor {
    var words: StoryWords
    @ObservationIgnored let scanner: StoryScanner
    private struct Then { var words: StoryWords, choice: StoryScanner.Choices }
    private var past: [Then] = []
    /// The globe whose photos are being gone through, and the book before the first of them.
    @ObservationIgnored private var trying: (month: Date?, since: Then)?
    /// The months as they were left here: the words go with them already.
    @ObservationIgnored private var settled: [StoryPicker.Month]?

    init(words: StoryWords = .load(), scanner: StoryScanner = .shared) { (self.words, self.scanner) = (words, scanner) }

    var book: StoryBook { StoryBook(months: scanner.months, words: words) }
    var canUndo: Bool { !past.isEmpty }
    private var now: Then { Then(words: words, choice: scanner.choice) }

    func change(_ change: (inout StoryWords) -> Void) {
        var new = words
        change(&new)
        guard new != words else { return }
        remember()
        trying = nil
        words = new
    }

    /// What's typed next is one change, however many letters it has.
    func remember() {
        past.append(now)
        if past.count > 60 { past.removeFirst() }
    }

    func undo() {
        guard let last = past.popLast() else { return }
        trying = nil
        restore(last)
    }

    /// Done with this globe's photos: the next one is chosen on top of what's there now.
    func settle() { trying = nil }

    private func restore(_ then: Then) {
        scanner.choice = then.choice
        settled = scanner.months
        words = then.words
    }

    /// Puts any photo of the month in its globe, or any of the year in the cover's (`page` nil). Going
    /// from one to the next doesn't add up: each takes the place of the one that was there at first.
    func put(_ photo: String, on page: StoryPage?) {
        let before = now
        if trying == nil || trying?.month != page?.start { trying = (page?.start, before) }
        if let trying { restore(trying.since) }
        place(photo, on: page?.start)
        settled = scanner.months
        if now.words != before.words || now.choice != before.choice { past.append(before) }
    }

    private func place(_ photo: String, on start: Date?) {
        let book = book
        guard let start else { return words.putOnCover(photo, book: book) }
        guard let page = book.pages.first(where: { $0.start == start }), photo != page.main else { return }
        if let hung = page.photos.firstIndex(of: photo) { return words.swap(page, ornament: hung - 1) }
        let months = scanner.months
        guard let month = months.first(where: { $0.start == start }), let new = scanner.all(in: month).first(where: { $0.id == photo }) else { return }
        // Where there's still room, nothing has to go: the one that was in the globe hangs by it.
        let room = page.photos.count < StoryPicker.perMonth
        scanner.use(new, insteadOf: room ? nil : month.candidates.first { $0.id == page.main })
        words.follow(from: months, to: scanner.months)
        if room, let page = self.book.pages.first(where: { $0.start == start }), let hung = page.photos.firstIndex(of: photo), hung > 0 { words.swap(page, ornament: hung - 1) }
    }

    /// A scan found others.
    func follow(from before: [StoryPicker.Month], to after: [StoryPicker.Month]) {
        guard after != settled else { return }
        words.follow(from: before, to: after)
    }
}
