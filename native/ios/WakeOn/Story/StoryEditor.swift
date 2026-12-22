import Foundation

/// Every change to the book goes through here. It shows at once, and can be taken back.
@MainActor
@Observable
final class StoryEditor {
    var words: StoryWords
    @ObservationIgnored let scanner: StoryScanner
    private struct Then { var words: StoryWords, choice: StoryScanner.Choices }
    private var past: [Then] = []
    /// The place whose photos are being gone through, and the book before the first of them.
    @ObservationIgnored private var trying: (month: Date?, slot: Int, since: Then)?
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

    /// What was remembered came to nothing.
    func forget() { _ = past.popLast() }

    /// A month left without words gets its usual line back.
    func tidy() {
        for (key, line) in words.lines where line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { words.lines[key] = nil }
    }

    /// Done with this globe's photos: the next one is chosen on top of what's there now.
    func settle() { trying = nil }

    private func restore(_ then: Then) {
        scanner.choice = then.choice
        settled = scanner.months
        words = then.words
    }

    /// Puts any photo of the month in a place on its page, or any of the year in the cover's globe
    /// (`page` nil; what hangs there comes from the book). `slot`: 0 the globe, then the ornaments; one
    /// past the last hangs one more.
    /// Going from one to the next doesn't add up: each takes the place of the one that was there at first.
    func put(_ photo: String, at slot: Int = 0, on page: StoryPage?) {
        let before = now
        if trying == nil || trying?.month != page?.start || trying?.slot != slot { trying = (page?.start, slot, before) }
        if let trying { restore(trying.since) }
        place(photo, at: slot, on: page?.start)
        settled = scanner.months
        if now.words != before.words || now.choice != before.choice { past.append(before) }
    }

    /// Two photos of a page, or of the cover (`month` nil), trade places.
    func trade(_ a: Int, _ b: Int, on month: Date?) {
        let book = book
        change { words in
            if let month { if let page = book.pages.first(where: { $0.start == month }) { words.swap(page, a, b) } }
            else { words.swapCover(book, a, b) }
        }
    }

    private func place(_ photo: String, at slot: Int, on start: Date?) {
        let book = book
        guard let start else {
            if slot == 0 { return words.putOnCover(photo, book: book) }
            if let hung = book.cover.firstIndex(of: photo) { return words.swapCover(book, hung, slot) }
            guard slot < StoryPicker.perMonth, slot <= book.cover.count, book.pages.contains(where: { $0.photos.contains(photo) }) else { return }
            words.cover = book.cover.prefix(slot) + [photo] + book.cover.dropFirst(slot + 1)
            return
        }
        guard let page = book.pages.first(where: { $0.start == start }), slot < StoryPicker.perMonth, slot <= page.photos.count else { return }
        let old = slot < page.photos.count ? page.photos[slot] : nil
        guard photo != old else { return }
        if let hung = page.photos.firstIndex(of: photo) { return words.swap(page, hung, slot) }
        let months = scanner.months
        guard let month = months.first(where: { $0.start == start }), let new = scanner.all(in: month).first(where: { $0.id == photo }) else { return }
        // Where there's still room, nothing has to go: the one from the globe hangs at the end.
        let room = page.photos.count < StoryPicker.perMonth && (slot == 0 || old == nil)
        // The others stay, also one so like the new photo that it would be left out beside it.
        scanner.use(new, insteadOf: room ? nil : month.candidates.first { $0.id == old }, keeping: page.photos.filter { $0 != old || room })
        words.follow(from: months, to: scanner.months)
        if room, let now = self.book.pages.first(where: { $0.start == start }), now.photos.contains(photo) {
            // In the order it was in, and then the new one, which changes places.
            words.arrange(start, page.photos.filter(now.photos.contains) + [photo])
            if let now = self.book.pages.first(where: { $0.start == start }), let last = now.photos.firstIndex(of: photo) { words.swap(now, last, slot) }
        }
    }

    /// A scan found others.
    func follow(from before: [StoryPicker.Month], to after: [StoryPicker.Month]) {
        guard after != settled else { return }
        words.follow(from: before, to: after)
    }
}
