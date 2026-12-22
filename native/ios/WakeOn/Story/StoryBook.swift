import Foundation

/// One month's page: its photos, the one in the globe first, and its line of story.
struct StoryPage: Equatable {
    /// 1…12.
    var month: Int
    var start: Date
    var photos: [String]
    var line: String
    var main: String { photos[0] }
    var name: String { Calendar.current.monthSymbols[month - 1] }
}

/// What a photo hangs in. Numbers 1 to 5 of the gallery of designs (scripts/trim/options).
enum OrnamentDesign: String, Codable, CaseIterable, Identifiable {
    case glass, crystal, medallion, jewelled, silvered
    var id: Self { self }
    var name: String {
        switch self {
        case .glass: "Clear Glass"
        case .crystal: "Cut Crystal"
        case .medallion: "Medallion"
        case .jewelled: "Jewelled Frame"
        case .silvered: "Silvered Glass"
        }
    }
}

/// What stands at the top of the tree.
enum TreeTop: String, Codable, CaseIterable, Identifiable {
    case crystal, gold, starlight, snowflake, bow
    var id: Self { self }
    var name: String {
        switch self {
        case .crystal: "Crystal Star"
        case .gold: "Gold Star"
        case .starlight: "Starlight"
        case .snowflake: "Snowflake"
        case .bow: "Velvet Bow"
        }
    }
    /// Its picture in trim.globe; crystal is drawn as it's looked at.
    var picture: String? { self == .crystal || self == .snowflake ? nil : "top-\(rawValue)" }
}

/// The finished book: a cover, a page for every month with photos, and a lit tree with a letter.
struct StoryBook: Equatable {
    var title: String
    var dedication: String
    var letter: String
    var year: Int
    var pages: [StoryPage]
    /// The cover's photos: the one in its globe, then up to four that hang from the garland.
    var cover: [String]
    var style: GlobeStyle
    var top: TreeTop
    /// Live Photos move.
    var moves: Bool
    /// What each photo hangs in, and what it would if the user hadn't chosen.
    private(set) var designs: [String: OrnamentDesign] = [:], mixed: [String: OrnamentDesign] = [:]
    /// Cover, months, ending.
    var count: Int { pages.count + 2 }

    init(months: [StoryPicker.Month], words: StoryWords) {
        title = words.title
        dedication = words.dedication
        letter = words.letter
        style = words.style
        top = words.top
        moves = words.moves
        year = Calendar.current.component(.year, from: months.last?.start ?? Date())
        var mixed: [String: OrnamentDesign] = [:]
        pages = months.compactMap { month in
            // Best first; what the user put in the globe comes before that.
            let best = month.candidates.prefix(StoryPicker.perMonth).map(\.id)
            guard let first = best.first else { return nil }
            // All five on every page. It goes by the photo and not by its place, so one that comes
            // out of the globe doesn't change what the others hang in.
            let kinds = OrnamentDesign.allCases
            for (i, id) in best.enumerated() { mixed[id] = kinds[(i + Calendar.current.component(.month, from: month.start)) % kinds.count] }
            let key = StoryWords.key(month.start)
            let main = words.mains[key].flatMap { best.contains($0) ? $0 : nil } ?? first
            let number = Calendar.current.component(.month, from: month.start)
            // Where each photo hangs, if they've been swapped about.
            let hung = words.orders[key].flatMap { $0.first == main && $0.count == best.count && Set($0) == Set(best) ? $0 : nil }
            return StoryPage(month: number, start: month.start, photos: hung ?? [main] + best.filter { $0 != main },
                             line: words.lines[key] ?? StoryWords.lines[number - 1])
        }
        let some = pages.enumerated().filter { [every = max(pages.count / 4, 1)] in $0.offset % every == 0 }.map(\.element.main)
        // The photo picked for the cover may be one that's nowhere else in the book.
        let known = Set(pages.flatMap(\.photos)).union(words.coverPick.map { [$0] } ?? [])
        if !words.cover.isEmpty, known.isSuperset(of: words.cover) { cover = words.cover }
        else if let first = words.cover.first.flatMap({ known.contains($0) ? $0 : nil }) ?? words.coverPick ?? pages.last?.main {
            // One of them has left the book since: the globe keeps its photo.
            cover = [first] + (some + pages.map(\.main)).reduce(into: [String]()) { if $1 != first, !$0.contains($1) { $0.append($1) } }.prefix(4)
        } else { cover = [] }
        if let pick = words.coverPick, mixed[pick] == nil { mixed[pick] = .medallion }
        self.mixed = mixed
        designs = mixed.reduce(into: [:]) { $0[$1.key] = words.ornaments[$1.key] ?? words.allOrnaments ?? $1.value }
    }

    /// A cover whose globe is still empty, with what's been found so far hanging by it.
    static func empty(_ words: StoryWords, hanging photos: [String]) -> StoryBook {
        var book = StoryBook(months: [], words: words)
        // Never a photo's name: nothing stands in the globe.
        book.cover = [""] + photos
        for (i, photo) in photos.enumerated() { book.designs[photo] = OrnamentDesign.allCases[(i + 1) % OrnamentDesign.allCases.count] }
        return book
    }

    func design(_ photo: String) -> OrnamentDesign { designs[photo] ?? .glass }

    /// The photos that hang on a page: the one in its globe too, as it may come out. On the last
    /// page, every month's.
    func hung(on page: Int) -> [String] {
        page == 0 ? (style == .classic ? pages.map(\.main) : cover) : page == count - 1 ? pages.map(\.main) : pages[page - 1].photos
    }
}

/// What the user wrote, and which photo they put in each globe. Anything not set uses the words
/// below, written for a partner who is also a mother. They claim nothing about what happened.
struct StoryWords: Codable, Equatable {
    var title = "Our Year"
    var dedication = "for my wife, and the best mom I know"
    var letter = "Twelve months, and you were the best part of every one. Thank you for loving us the way you do.\nMerry Christmas, my love."
    /// By `key`.
    var lines: [String: String] = [:]
    var mains: [String: String] = [:]
    /// A month's photos after swapping some into the globe: that one, then the ornaments in their places.
    var orders: [String: [String]] = [:]
    /// The cover's photos after swapping one into its globe; empty until then.
    var cover: [String] = []
    /// The photo the user picked for the cover's globe, from anywhere in the year.
    var coverPick: String?
    /// Live Photos move in the globe.
    var moves = true
    var style = GlobeStyle.ormolu
    /// What some photos hang in, by photo, and what the rest do; nil is a mix.
    var ornaments: [String: OrnamentDesign] = [:]
    var allOrnaments: OrnamentDesign?
    var top = TreeTop.snowflake

    static let lines = [
        "The year began quietly, with you beside me.",
        "You make the coldest month the warmest one.",
        "Little by little, the light came back. With you, it never really left.",
        "Everything bloomed, and you most of all.",
        "They call you Mom. I get to watch you be one.",
        "Long evenings, loud laughter, and you.",
        "Summer found us exactly where I wanted to be.",
        "I’d live these golden days all over again.",
        "New routines, same safe place: you.",
        "The leaves let go. I never will.",
        "So much to be thankful for. Most of it has your smile.",
        "And here we are. Home is wherever you are.",
    ]

    /// Puts a page's ornament in the globe, and hangs what was in the globe in its place.
    mutating func swap(_ page: StoryPage, ornament: Int) { swap(page, 0, ornament + 1) }

    /// Two places on a page: 0 the globe, then the ornaments.
    mutating func swap(_ page: StoryPage, _ a: Int, _ b: Int) {
        guard page.photos.indices.contains(a), page.photos.indices.contains(b) else { return }
        var photos = page.photos
        photos.swapAt(a, b)
        arrange(page.start, photos)
    }

    mutating func arrange(_ month: Date, _ photos: [String]) {
        mains[Self.key(month)] = photos[0]
        orders[Self.key(month)] = photos
    }

    /// The same on the cover.
    mutating func swapCover(_ book: StoryBook, ornament: Int) { swapCover(book, 0, ornament + 1) }

    mutating func swapCover(_ book: StoryBook, _ a: Int, _ b: Int) {
        guard book.cover.indices.contains(a), book.cover.indices.contains(b) else { return }
        cover = book.cover
        cover.swapAt(a, b)
    }

    /// Puts any photo in the cover's globe; nil goes back to the last month's. If it was hanging
    /// there, the one it takes the place of hangs there instead.
    mutating func putOnCover(_ photo: String?, book: StoryBook) {
        coverPick = photo
        guard let photo else { cover = []; return }
        // What the last pick left hanging from outside the book goes with it.
        let inBook = Set(book.pages.flatMap(\.photos))
        var photos = book.cover
        if let i = photos.firstIndex(of: photo) { photos.swapAt(0, i) } else if photos.isEmpty { photos = [photo] } else { photos[0] = photo }
        cover = [photo] + photos.dropFirst().filter(inBook.contains)
        cover += book.pages.map(\.main).filter { !cover.contains($0) }.prefix(max(book.cover.count - cover.count, 0))
    }

    /// A photo in the book was exchanged for another of its month: the new one takes its place, in
    /// the globe or on its thread, instead of joining the end.
    mutating func follow(from before: [StoryPicker.Month], to after: [StoryPicker.Month]) {
        let book = StoryBook(months: before, words: self)
        for month in after {
            guard let page = book.pages.first(where: { $0.start == month.start }) else { continue }
            let now = Set(month.picks.map(\.id)), gone = page.photos.filter { !now.contains($0) }, came = now.subtracting(page.photos)
            let key = Self.key(page.start)
            // Not again, when it was followed as it happened.
            guard gone.count == 1, came.count == 1, let old = gone.first, let new = came.first, orders[key]?.contains(new) != true else { continue }
            let photos = page.photos.map { $0 == old ? new : $0 }
            mains[key] = photos[0]
            orders[key] = photos
            // The mix goes by how good each photo is, which has just changed: what hangs on the page stays as it is.
            if allOrnaments == nil {
                for photo in page.photos where photo != old { ornaments[photo] = book.design(photo) }
                ornaments[new] = book.design(old)
            }
            // One the user put on the cover themselves stays there.
            if !cover.contains(new), old != coverPick { cover = cover.map { $0 == old ? new : $0 } }
        }
    }

    /// Hangs these photos in a design; nil is a mix.
    mutating func hang(_ photos: [String], in design: OrnamentDesign?, book: StoryBook) {
        for photo in photos { ornaments[photo] = design ?? book.mixed[photo] }
    }

    /// The whole book, whatever was chosen for some before.
    mutating func hangAll(in design: OrnamentDesign?) {
        ornaments = [:]
        allOrnaments = design
    }

    static func key(_ month: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    init() {}

    /// Whatever an older version didn't save keeps its usual value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? title
        dedication = try c.decodeIfPresent(String.self, forKey: .dedication) ?? dedication
        letter = try c.decodeIfPresent(String.self, forKey: .letter) ?? letter
        lines = try c.decodeIfPresent([String: String].self, forKey: .lines) ?? lines
        mains = try c.decodeIfPresent([String: String].self, forKey: .mains) ?? mains
        orders = try c.decodeIfPresent([String: [String]].self, forKey: .orders) ?? orders
        cover = try c.decodeIfPresent([String].self, forKey: .cover) ?? cover
        coverPick = try c.decodeIfPresent(String.self, forKey: .coverPick)
        moves = try c.decodeIfPresent(Bool.self, forKey: .moves) ?? moves
        ornaments = (try? c.decodeIfPresent([String: OrnamentDesign].self, forKey: .ornaments)) ?? ornaments
        allOrnaments = try? c.decodeIfPresent(OrnamentDesign.self, forKey: .allOrnaments)
        top = (try? c.decodeIfPresent(TreeTop.self, forKey: .top)) ?? top
        style = (try? c.decodeIfPresent(GlobeStyle.self, forKey: .style)) ?? style
    }

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("story", isDirectory: true).appendingPathComponent("words.json")
    }

    static func load(from file: URL? = nil) -> StoryWords {
        (try? Data(contentsOf: file ?? Self.file)).flatMap { try? JSONDecoder().decode(StoryWords.self, from: $0) } ?? StoryWords()
    }

    func save(to file: URL? = nil) {
        let file = file ?? Self.file
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
