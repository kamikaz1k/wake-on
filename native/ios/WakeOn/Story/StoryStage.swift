import Foundation
import os
import simd

/// One thing to draw. Matches `StorySprite` in StoryShaders.metal. Lengths are in screen widths,
/// from the middle of the screen, y down.
struct StorySprite {
    /// In the shader's order. `ornament` and `star` are no longer drawn: crystal and the baked tree took their place.
    enum Kind: Float {
        case backdrop, inside, cutout, mound, glass, base, ornament, picture, glow, snow, heart, petal, leaf, thread, star, shadow, drift,
             lit, shine, crystal, flake, glint, grade,
             /// A crystal out of focus, blurred from where `StoryBokeh` lit it.
             lens
    }
    /// Centre and half size.
    var place: SIMD4<Float>
    /// Rotation, kind, alpha, and a number of the kind's own.
    var look: SIMD4<Float>
    var color: SIMD4<Float>
    /// A circle to stay inside (x, y, radius; 0 for none). The backdrop's second colour.
    var clip: SIMD4<Float>
    var extra: SIMD4<Float>
}

struct StoryDraw {
    var sprite: StorySprite
    /// The picture it needs, if any.
    var texture: String?
}

/// The camera that sees what hangs in the room. How large a thing is, how far out of focus and how
/// fast it passes all follow from how far it is. Distances are in those of the garland, which is
/// in focus: 0.8 is a fifth nearer the reader.
enum StoryLens {
    /// How far a point spreads, in screen widths, for something endlessly far away. With the
    /// garland 1.42 m off and a screen's width 0.36 m there, that's a 140 mm lens at f/4.8; the
    /// room behind (scripts/trim/room.js) is rendered through the same one.
    static let aperture = 0.045
    /// Where the eye's own height is on the screen, in screen widths below the middle: things
    /// hung level with each other close on this line the further off they are.
    static let horizon = -0.52
    /// Spread too small to see: within this, a thing is sharp.
    static let sharp = 0.0022

    /// A thing of this size, as large as it looks from here.
    static func size(_ real: Double, at distance: Double) -> Double { real / distance }
    /// How high on the screen something is that would be at `y` if it hung where the garland does.
    static func height(_ y: Double, at distance: Double) -> Double { horizon + (y - horizon) / distance }
    /// The radius of the disc a point spreads into, in screen widths.
    static func spread(at distance: Double) -> Double { max(0, aperture * abs(distance - 1) / distance - sharp) }
}

/// Where everything in the book is at a moment: the live book and the film draw the same thing.
/// The book is one long winter scene under a garland. The camera travels along it from the cover,
/// past a snow globe for each month, to a lit tree.
struct StoryStage {
    typealias Kind = StorySprite.Kind
    let book: StoryBook
    /// Screen height over its width.
    let height: Double
    /// The ornament on its way into the globe, or out of it.
    var flight: Flight?
    /// Without the globe: something else stands in its place.
    var bare = false
    /// How far above its place an ornament still is, by photo, in screen widths, as it's hung up.
    var above: [String: Double] = [:]

    static let spacing = 1.15
    static let globe = (x: 0.0, y: 0.15, r: 0.35)
    /// Where the snow starts.
    static let ground = 0.50
    /// The garland's picture, height over width.
    static let garlandShape = StoryTrim.garland?.shape ?? 0.30
    private var half: Double { height / 2 }
    /// Between a dressed garland's middle and the globe there must be room for things to hang: where
    /// the globe stands tall or the screen is short, the garland goes up, past the screen's top.
    private var lift: Double {
        guard StoryTrim.garland != nil else { return 0 }
        let globe = place(at: 1)
        return min(max(0, Self.under + Self.reach(0, 0.3) - (globe.y - globe.r + half)), 0.12)
    }
    /// The room that takes, in screen widths.
    static let under = 0.39
    /// Half the screen's height as the garland has it: from the page's middle up to the garland's top.
    var eaves: Double { half + lift }

    /// An ornament between its place and the globe. `page`: as in `position`. `away`: 0 on its
    /// thread … 1 in the globe. `mist`: how much the snow hides the globe's photo.
    struct Flight: Equatable {
        var page: Int, ornament: Int, away = 0.0, alpha = 1.0, mist = 0.0

        static let there = 1.0, back = 1.3
        /// Into the globe, `s` seconds after the tap. It stays there, snowed in, until its photo is ready.
        static func going(_ page: Int, _ ornament: Int, after s: Double) -> Flight {
            Flight(page: page, ornament: ornament, away: ease(s / 0.95), alpha: 1 - ease((s - 0.68) / 0.27), mist: ease((s - 0.35) / 0.6))
        }
        /// The photo from before comes out and takes the empty place, `s` seconds after the change.
        static func returning(_ page: Int, _ ornament: Int, after s: Double) -> Flight {
            Flight(page: page, ornament: ornament, away: 1 - ease((s - 0.1) / 1.15), alpha: ease((s - 0.1) / 0.35), mist: 1 - ease((s - 0.15) / 1.1))
        }
    }
    /// The text sits on the snow, not at the bottom of a tall phone, where the beads and buttons are.
    var textY: Double { half < 1 ? (0.635 + half) / 2 : 0.74 }

    struct Palette { var top: SIMD3<Float>, low: SIMD3<Float> }
    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float(hex >> 16 & 0xFF), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255
    }
    /// Dusk all year round, so the lights glow, in each season's colours.
    static let palettes = [
        (0x0B1638, 0x4B6FA8), (0x1D1440, 0x9A5F93), (0x10234A, 0x6C93B4), (0x22204F, 0xC28BA8),
        (0x16304E, 0x8FB49B), (0x10264F, 0x6FA5A0), (0x141B4D, 0xC77F7E), (0x2A1F4A, 0xDE9B62),
        (0x1E2547, 0xCF9463), (0x2B1838, 0xCB6F3F), (0x1A1D3A, 0x8A7284), (0x081534, 0x3F6A9C),
    ].map { Palette(top: rgb($0.0), low: rgb($0.1)) }
    static let night = Palette(top: rgb(0x070F2B), low: rgb(0x35598F))

    func palette(_ index: Int) -> Palette {
        book.pages.indices.contains(index - 1) ? Self.palettes[book.pages[index - 1].month - 1] : Self.night
    }

    /// `at`: the page in view, with fractions between pages. `stir`: how shaken the globes are,
    /// 0…1. `shown`: how much of a picture has faded in. `sinceEnd`: seconds the tree has been up.
    func draws(at position: Double, t: Double, stir: Double, sinceEnd: Double, shown: (String) -> Double) -> [StoryDraw] {
        if let moment = moment(at: position) { return room(at: position, moment, t: t, sinceEnd: sinceEnd, shown: shown) }
        return hills(at: position, t: t, stir: stir, sinceEnd: sinceEnd, shown: shown)
    }

    /// The ornate globe at a moment: which page is in it (0 for the cover), how far it has turned
    /// on its stand, and how much the room shows.
    /// `along`: how far the camera has come along the garland, in screen widths; the room behind passes by as much, slower for being far.
    struct Moment: Equatable { var index: Int, turn: GlobeTurn, alpha: Double, place: GlobePlace, along = 0.0 }

    /// Nil for the classic book. There's one globe: changing the page turns its stand once round,
    /// and the snow with it. What's inside is flat, so it never turns far enough to be seen
    /// squashed or edge-on: it sways off to one side and back from the other, and the photo
    /// changes half way, behind a mist of snow. After the last month the room gives way to the
    /// tree outside.
    func moment(at position: Double) -> Moment? {
        guard book.style != .classic else { return nil }
        let last = Double(book.count - 2), along = min(position, last)
        // As large as fits between the ornaments and the words.
        let floor = 0.59, r = min(0.36, (floor + half - 0.53) / 3.1)
        let part = along - along.rounded(.down), half = min(part, 1 - part)
        let index = min(max(Int(along.rounded()), 0), book.count - 2)
        var turn = GlobeTurn(yaw: 2 * .pi * along, sway: Self.sway * sin(2 * .pi * part), mist: Self.ease(half / 0.44), clear: 1 - Self.ease((half - 0.04) / 0.38))
        if let flight, flight.page == index { turn.mist = max(turn.mist, flight.mist); turn.clear = min(turn.clear, 1 - flight.mist) }
        return Moment(index: index, turn: turn, alpha: 1 - Self.ease((position - last) / 0.6),
                      place: GlobePlace(frame: height / r, middle: floor / r), along: position * Self.spacing)
    }

    /// How much darker the corners are, and how strong the grain is (of white). The grain keeps
    /// still: grain that changed every frame would be a flicker on everything that hangs still.
    static let vignette = 0.42, grain = 0.010

    /// The furthest the photo and its people turn from the reader, in radians.
    static let sway = 0.3

    /// The photo in the globe, and the words on its plate.
    func contents(_ index: Int) -> (photo: String?, words: String) {
        book.pages.indices.contains(index - 1) ? (book.pages[index - 1].main, book.pages[index - 1].name) : (book.cover.first, "\(book.year)")
    }

    /// Where the globe in view is on the screen.
    func place(at position: Double) -> (x: Double, y: Double, r: Double) {
        guard let moment = moment(at: position) else { return position < 0.5 ? (0, 0.18, 0.27) : Self.globe }
        let r = 0.59 / moment.place.middle
        return (0, 0.59 - book.style.rise * r, r)
    }

    /// What's at a point of a page (in screen widths from the middle), besides its ornaments.
    func part(at point: (x: Double, y: Double), page: Int) -> StoryPlayer.Part? {
        if onTop(point, position: Double(page)) { return .top }
        if page < book.count - 1 {
            let ball = place(at: Double(page))
            if hypot(point.x - ball.x, point.y - ball.y) < ball.r { return .globe }
            if abs(point.x) < 0.36, point.y > ball.y, point.y < 0.60 { return .stand }
        }
        return abs(point.x) < 0.46 && abs(point.y - textY) < 0.08 ? .words : nil
    }

    private func room(at position: Double, _ moment: Moment, t: Double, sinceEnd: Double, shown: (String) -> Double) -> [StoryDraw] {
        // The tree outside, only when it can be seen.
        var out = moment.alpha < 1 ? hills(at: position, t: t, stir: 0, sinceEnd: sinceEnd, shown: shown, only: book.count - 1) : []
        // After a change of style, over the globe before.
        for globe in shown("globe") < 1 ? ["globe-before", "globe"] : ["globe"] {
            out.append(sprite(.picture, 0, 0, 0.5, half, alpha: moment.alpha * shown(globe), color: SIMD3(1, 1, 1), texture: globe))
        }
        strand(at: position, t: t, night: 1 - moment.alpha, shown: shown, into: &out)
        for index in 0..<book.count {
            let x = (Double(index) - position) * Self.spacing
            guard abs(x) < 1.12 else { continue }
            let hung = trimmings(index)
            hang(hung, x, index: index, behind: true, t: t, shown: shown, into: &out)
            garland(x, index: index, t: t, night: 1 - moment.alpha, shown: shown, into: &out)
            hang(hung, x, index: index, behind: false, t: t, shown: shown, into: &out)
            guard index < book.count - 1 else { continue }
            let words = index == 0 ? "cover" : "line-\(book.pages[index - 1].month)"
            var draw = sprite(.picture, x, textY, 0.46, 0.46 * StoryArt.textShape, alpha: shown(words), color: book.style.ink, texture: words, param: 1)
            draw.sprite.extra.x = book.style.pale ? 0 : 0.75
            out.append(draw)
        }
        fly(position, to: place(at: position), t: t, shown: shown, into: &out)
        // One lens and one film for all of it: the corners fall off and a fine grain lies over
        // the globe, the garland and what hangs from it alike. The globe's own picture has neither.
        // Winter Hills is drawn, not photographed: it has neither.
        if book.style != .classic { out.append(sprite(.grade, 0, 0, 0.5, half, alpha: 1, color: SIMD3(0, 0, 0), param: Self.vignette, extra: SIMD4(Float(Self.grain), 0, 0, 0))) }
        return out
    }

    /// One ornament by itself, filling a square, to choose it by.
    func sample(_ photo: String, in design: OrnamentDesign, t: Double) -> [StoryDraw] {
        var out: [StoryDraw] = []
        bauble(photo, 0, 0.10, 0.34, t: t, shown: { _ in 1 }, into: &out, design: design)
        return out
    }

    /// The page whose photos hang from the garland; the cover hangs four of the year's.
    private func trimmings(_ index: Int) -> StoryPage? {
        // The classic cover has its months going round the globe instead.
        guard index > 0 else { return book.style == .classic ? nil : StoryPage(month: 1, start: .distantPast, photos: book.cover, line: "") }
        return index < book.count - 1 ? book.pages[index - 1] : nil
    }

    /// `only`: just this page, without the garland.
    private func hills(at position: Double, t: Double, stir: Double, sinceEnd: Double, shown: (String) -> Double, only: Int? = nil) -> [StoryDraw] {
        var out: [StoryDraw] = []
        let lower = min(max(Int(position.rounded(.down)), 0), book.count - 1), upper = min(lower + 1, book.count - 1)
        let mix = Float(Self.ease(position - Double(lower)))
        let a = palette(lower), b = palette(upper)
        let top = a.top + (b.top - a.top) * mix, low = a.low + (b.low - a.low) * mix
        out.append(StoryDraw(sprite: StorySprite(place: SIMD4(0, 0, 0.5, Float(half)), look: SIMD4(0, Kind.backdrop.rawValue, 1, 0),
                                                 color: SIMD4(top, 1), clip: SIMD4(low, 1),
                                                 extra: SIMD4(Float(position * Self.spacing), Float(t), Float(half), Float(Self.ground)))))
        if only == nil { strand(at: position, t: t, night: 1, shown: shown, into: &out) }
        for index in 0..<book.count {
            // Seen from a room, the tree's page hardly moves: the room fades into it.
            let x = (Double(index) - position) * (only == nil ? Self.spacing : 0.06)
            guard abs(x) < 1.12, only == nil || only == index else { continue }
            if index == 0 { cover(x, t: t, stir: stir, shown: shown, into: &out) }
            else if index == book.count - 1 { ending(x, t: t, since: sinceEnd, shown: shown, into: &out) }
            else { page(book.pages[index - 1], x, t: t, stir: stir, shown: shown, into: &out) }
            guard only == nil else { continue }
            let hung = trimmings(index)
            hang(hung, x, index: index, behind: true, t: t, shown: shown, into: &out)
            garland(x, index: index, t: t, night: 1, shown: shown, into: &out)
            hang(hung, x, index: index, behind: false, t: t, shown: shown, into: &out)
        }
        if only == nil { fly(position, to: Self.globe, t: t, shown: shown, into: &out) }
        // Snow falls in front of everything, all year: it's a Christmas book.
        for i in 0..<54 {
            let h = Double(i), near = Self.hash(h + 3)
            let speed = 0.045 + 0.075 * near
            let across = Self.hash(h * 1.3) * 1.3 + 0.03 * sin(t * (0.4 + near * 0.5) + h) - position * (0.5 + near)
            let x = across - 1.3 * (across / 1.3).rounded(.down) - 0.65
            let fall = Self.hash(h * 2.1 + 9) * height + t * speed
            let y = fall.truncatingRemainder(dividingBy: height) - half
            guard only != nil else {
                let size = 0.003 + 0.008 * near * near
                out.append(sprite(.snow, x, y, size, size, alpha: 0.35 + 0.4 * near, color: SIMD3(1, 1, 1)))
                continue
            }
            // Before the tree as a camera sees it: flakes of one size at their own distances, the
            // near ones passing faster. Out of focus a flake is a larger, fainter disc with an
            // edge, as its light is spread over it.
            let distance = 1 / (0.55 + 0.85 * near), flake = StoryLens.size(0.0030, at: distance), spread = StoryLens.spread(at: distance), size = flake + spread
            out.append(sprite(.snow, x, y, size, size, alpha: min(0.8, 4 * flake * flake / (size * size)), color: SIMD3(1, 1, 1), param: spread / size))
        }
        return out
    }

    // MARK: Pages

    private func page(_ page: StoryPage, _ x: Double, t: Double, stir: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        snowGlobe(x, y: Self.globe.y, r: Self.globe.r, photo: page.main, month: page.month, plate: "plate-\(page.month)",
                  t: t, stir: stir, shown: shown, into: &out)
        text("line-\(page.month)", x, shown: shown, into: &out)
    }

    private func hang(_ page: StoryPage?, _ x: Double, index: Int, behind: Bool, t: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        guard let page else { return }
        for (i, ornament) in ornaments(of: page).enumerated().sorted(by: { $0.element.distance > $1.element.distance }) where ornament.behind == behind {
            if let flight, flight.page == index, flight.ornament == i { continue }
            let px = Self.across(x, ornament.distance) + ornament.x, up = above[ornament.photo] ?? 0, y = ornament.y - up
            thread(from: (px, ornament.hook - up), to: (px, y - ornament.r * Self.eye(book.design(ornament.photo))), blur: ornament.blur * ornament.r * Self.reach, into: &out)
            bauble(ornament.photo, px, y, ornament.r, t: t, shown: shown, into: &out, blur: ornament.blur)
        }
    }

    /// The ornament in the air: off its thread, up to the reader and into the globe.
    private func fly(_ position: Double, to globe: (x: Double, y: Double, r: Double), t: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        guard let flight, let page = trimmings(flight.page) else { return }
        let all = ornaments(of: page), x = (Double(flight.page) - position) * Self.spacing
        guard all.indices.contains(flight.ornament), abs(x) < 1.12 else { return }
        let o = all[flight.ornament], u = flight.away, from = Self.across(x, o.distance) + o.x
        // It drops a little as it comes free, so its way is a curve.
        let px = from + (x + globe.x - from) * u, py = o.y + (globe.y - o.y) * u + 0.07 * sin(.pi * u), r = o.r + (globe.r * 0.9 - o.r) * u
        let tied = max(0, 1 - u * 12)
        if tied > 0 { thread(from: (px, o.hook), to: (px, py - r * Self.eye(book.design(o.photo))), blur: o.blur * o.r * Self.reach, alpha: tied, into: &out) }
        bauble(o.photo, px, py, r, t: t, shown: shown, into: &out, blur: o.blur * max(0, 1 - u * 2.5), alpha: flight.alpha)
    }

    /// Where a page's middle is for something nearer or further than the garland: it passes
    /// faster or slower.
    private static func across(_ x: Double, _ distance: Double) -> Double { x / distance }
    /// From an ornament's middle up to where its thread ties on, in radii.
    static let eye = 1.55
    /// The same for one design: the top of its ring.
    static func eye(_ design: OrnamentDesign) -> Double {
        switch design {
        case .glass, .medallion: 1.53
        case .crystal: 1.37
        case .jewelled: 1.275
        case .silvered: 1.39
        }
    }
    /// How much larger a sprite is than what's on it, to spread into when it's out of focus, and how
    /// far a point spreads at most, in radii. As in the shader.
    static let room = 1.2, reach = 0.2

    /// Something on a thread. `distance`: from the reader, as in `StoryLens`; the rest follows from it.
    struct Hung {
        var x: Double, y: Double, r: Double, distance: Double
        /// How high its thread goes: to the garland, or past the top of the screen when it's nearer.
        var hook: Double
        /// Behind the garland, or before it.
        var behind: Bool { distance > 1.12 }
        var near: Bool { distance < 0.9 }
        /// For the shader: 1 is a spread of `reach` of its radius.
        var blur: Double { min(StoryLens.spread(at: distance) / (StoryStage.reach * r), 1) }

        init(_ x: Double, _ y: Double, real: Double, distance: Double, half: Double) {
            (self.x, self.y, self.distance) = (x, y, distance)
            r = StoryLens.size(real, at: distance)
            // What hangs behind the garland hangs from the strand behind it.
            hook = distance < 0.9 ? -half - 0.02 : distance > 1.12 ? StoryStage.strandY(x * distance, half: half) : StoryStage.garlandY(x, half: half)
        }
    }
    @dynamicMemberLookup struct Ornament {
        var photo: String, hung: Hung
        subscript<T>(dynamicMember path: KeyPath<Hung, T>) -> T { hung[keyPath: path] }
    }
    /// Every ornament is this large, and every snowflake, seen from where the garland hangs.
    static let ornamentSize = 0.095, flakeSize = 0.044

    /// The month's other photos. They hang still, at different depths: two under the garland, in
    /// focus, one close to the reader and one behind. Also where to tap.
    func ornaments(of page: StoryPage) -> [Ornament] {
        zip(page.photos.dropFirst(), hanging(page.month).ornaments).map { Ornament(photo: $0, hung: $1) }
    }

    /// Where things hang on a page: no two pages quite alike, and nothing crowded.
    private struct Hanging { var ornaments: [Hung], flakes: [Hung] }
    private struct Place: Hashable { var month: Int, height: Double, style: GlobeStyle }
    private static let hangings = OSAllocatedUnfairLock(initialState: [Place: Hanging]())

    private func hanging(_ month: Int) -> Hanging {
        let place = Place(month: month, height: height, style: book.style)
        if let known = Self.hangings.withLock({ $0[place] }) { return known }
        let made = hangUp(month)
        Self.hangings.withLock { $0[place] = made }
        return made
    }

    /// The least room anything should have round it, in screen widths.
    static let least = 0.04

    /// Hangs a page many ways, and keeps the first that leaves enough room, or else the roomiest.
    private func hangUp(_ month: Int) -> Hanging {
        // About where on the screen, and how far. Every other page is the other way round.
        let spots = [(0.365, 0.610, 0.97), (-0.135, 0.440, 1.035), (-0.365, 0.640, 0.81), (0.120, 0.365, 1.27)]
        // Between the two sides of a dressed garland there's less room across.
        let dressed = StoryTrim.garland != nil, across = dressed ? 0.8 : 1, play = dressed ? 2.0 : 1
        let side = Self.side(month)
        var best: [Hung] = [], most = -Double.infinity
        for turn in 0..<(dressed ? 900 : 240) {
            let hung = spots.enumerated().map { i, spot in
                let n = Double(month * 4 + i) + Double(turn) * 61.7
                return Hung(side * spot.0 * (i == 2 ? 1 : across) + 0.12 * play * (Self.hash(n) - 0.5), spot.1 + 0.24 * (Self.hash(n + 0.5) - 0.5) - half, real: Self.ornamentSize,
                            distance: spot.2 * (1 + 0.03 * (Self.hash(n + 0.25) - 0.5)), half: eaves)
            }
            let free = hung.indices.map { i in clearance(hung[i], among: hung[..<i]) }.min() ?? 0
            if free > most { (best, most) = (hung, free) }
            if most >= Self.least { break }
        }
        // Still tight: from the best of them, one thing nudged at a time, for as long as that helps.
        for turn in 0..<(most < Self.least ? 1200 : 0) {
            let n = Double(month * 977 + turn) * 1.37, i = turn % best.count, old = best[i], step = 0.10 * (1 - Double(turn) / 1200) + 0.01
            var hung = best
            hung[i] = Hung(old.x + step * (Self.hash(n) - 0.5) * 2, old.y + step * (Self.hash(n + 0.5) - 0.5) * 2, real: Self.ornamentSize, distance: old.distance, half: eaves)
            let free = hung.indices.map { i in clearance(hung[i], among: hung[..<i]) }.min() ?? 0
            if free > most { (best, most) = (hung, free) }
            if most >= Self.least { break }
        }
        // Snowflakes go where there's most room left, one in focus and one far off, if there is any.
        var flakes: [Hung] = []
        for (i, distance) in [0.97, 1.28].enumerated() {
            var found: Hung?, free = Self.least * 0.75
            for n in 0..<160 {
                let h = Double(month * 331 + i * 173 + n)
                let one = Hung(0.9 * (Self.hash(h) - 0.5), 0.29 + 0.12 * Self.hash(h + 0.5) - half, real: Self.flakeSize, distance: distance, half: eaves)
                let here = clearance(one, among: (best + flakes)[...], neck: 1)
                if here > free { (found, free) = (one, here) }
            }
            if let found { flakes.append(found) }
        }
        return Hanging(ornaments: best, flakes: flakes)
    }

    /// How much room something has: to the edges, the garland and the globe, to the others, and to
    /// the threads that pass it. Less than nothing when they touch. `neck`: how far up its thread
    /// begins, in radii.
    func clearance(_ one: Hung, among others: ArraySlice<Hung>, neck: Double = StoryStage.eye) -> Double {
        let globe = place(at: 1), spread = one.r + (one.near ? 0.01 : 0)
        // It may come near an edge, the greens and the glass, but not onto them.
        var free = min(0.5 - abs(one.x) - spread, hypot(one.x - globe.x, one.y - globe.y) - globe.r - spread) + Self.least * 0.6
        let greens = one.near ? -half + 0.20 : one.hook + 0.05
        free = min(free, one.y - neck * one.r - greens + Self.least)
        if StoryTrim.garland != nil, !one.near { free = min(free, one.y - neck * one.r + eaves - Self.reach(one.x, one.r * 0.8) + Self.least * 0.6) }
        for other in others {
            free = min(free, hypot(one.x - other.x, one.y - other.y) - one.r - other.r)
            // The lower one's thread goes up past the other.
            let upper = one.y < other.y ? one : other
            free = min(free, abs(one.x - other.x) - upper.r + Self.least * 0.5)
        }
        return free
    }

    /// Which ornament of the page in view is at a point, if any: the one it's most inside of. Easy
    /// to hit, its neck and the glass round it included.
    func ornament(at point: (x: Double, y: Double), position: Double) -> (page: Int, ornament: Int)? {
        let index = Int(position.rounded())
        guard let page = trimmings(index) else { return nil }
        let x = (Double(index) - position) * Self.spacing
        func off(_ o: Ornament) -> Double { hypot(Self.across(x, o.distance) + o.x - point.x, (o.y - 0.2 * o.r - point.y) * 0.9) / max(o.r * 1.45, 0.11) }
        return ornaments(of: page).map(off).enumerated().filter { $0.element < 1 }.min { $0.element < $1.element }.map { (index, $0.offset) }
    }

    /// Every other page is the other way round.
    private static func side(_ month: Int) -> Double { month % 2 == 0 ? -1 : 1 }

    @dynamicMemberLookup struct Flake {
        var hung: Hung, turn: Double, design: Int
        subscript<T>(dynamicMember path: KeyPath<Hung, T>) -> T { hung[keyPath: path] }
    }

    /// Crystal snowflakes on the garland of a page, where the photos leave room. They turn on
    /// their threads. They aren't for tapping.
    func flakes(page index: Int, t: Double) -> [Flake] {
        hanging(book.pages.indices.contains(index - 1) ? book.pages[index - 1].month : 1).flakes.enumerated().map { i, hung in
            let n = Double(index * 4 + i)
            return Flake(hung: hung, turn: 0.95 * sin(t * (0.33 + 0.2 * Self.hash(n + 5)) + n * 1.7), design: (index + i) % 4)
        }
    }

    /// The twelve months circle a snow globe, as memories circle Pixie on the home screen.
    private func cover(_ x: Double, t: Double, stir: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        let n = max(book.pages.count, 1), center = (x: x, y: 0.12)
        let around = book.pages.enumerated().map { i, page -> (page: StoryPage, x: Double, y: Double, z: Double) in
            let angle = 2 * .pi * (Double(i) / Double(n) + t / 70)
            let (u, v) = (0.44 * cos(angle), 0.17 * sin(angle)), roll = -0.42
            return (page, center.x + u * cos(roll) - v * sin(roll), center.y - 0.04 + u * sin(roll) + v * cos(roll), sin(angle))
        }.sorted { $0.z < $1.z }
        func draw(_ p: (page: StoryPage, x: Double, y: Double, z: Double)) {
            bauble(p.page.main, p.x, p.y, 0.056 * (1 + 0.22 * p.z), t: t, shown: shown, into: &out, dim: 0.72 + 0.28 * (p.z + 1) / 2)
        }
        for p in around where p.z < 0 { draw(p) }
        let hero = book.cover.first ?? ""
        snowGlobe(center.x, y: center.y + 0.06, r: 0.27, photo: hero, month: 12, plate: "plate-year", t: t, stir: max(stir, 0.25), shown: shown, into: &out)
        for p in around where p.z >= 0 { draw(p) }
        text("cover", x, shown: shown, into: &out)
    }

    /// The tree's page, as scripts/trim/tree.js drew it: its size, where the trunk meets the snow,
    /// the star, and the ends of boughs to hang things from (`pack.js` prints them).
    /// They come with the tree that's in trim.globe (`StoryTrim.tree`); these are the first tree's, for when it can't be read.
    static let scene = (wide: 1.2, tall: 2.17, foot: StoryTrim.tree?.foot.last ?? 0.500, star: (x: StoryTrim.tree?.star.first ?? 0.000, y: StoryTrim.tree?.star.last ?? -0.615))
    static let treeHooks: [(Double, Double)] = StoryTrim.tree.map { $0.hooks.map { ($0[0], $0[1]) } } ?? firstHooks
    private static let firstHooks: [(Double, Double)] = [(-0.371, 0.348), (-0.191, 0.275), (0.044, 0.348), (0.195, 0.329), (0.359, 0.383), (-0.315, 0.165), (-0.111, 0.136), (0.045, 0.177), (0.248, 0.167), (-0.183, -0.004), (-0.024, -0.006), (0.131, 0.037), (-0.102, -0.135), (0.132, -0.138), (-0.212, -0.239), (-0.099, -0.409), (0.068, -0.320)]
    /// Where the months' ornaments hang, and what's left for snowflakes.
    static let treeSpots = Array(treeHooks.enumerated().filter { $0.offset % 4 != 3 }.map(\.element).prefix(12))
    static let treeFlakes = treeHooks.enumerated().filter { $0.offset % 4 == 3 }.map(\.element)

    /// Every month on one tree. The lights come on from the bottom up, then the star, then the
    /// letter appears.
    private func ending(_ x: Double, t: Double, since: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        let scene = Self.scene, w = scene.wide / 2, h = scene.tall / 2
        // On a short screen the picture sits lower, so the star clears the garland.
        let down = (h - half) * 0.4
        // Winter Hills slides to it, so its sides are soft.
        let soft = book.style == .classic ? Float(1 - 0.5 / w) : 0
        out.append(sprite(.lit, x, down, w, h, alpha: shown("scene"), color: SIMD3(1, 1, 1), texture: "scene", extra: SIMD4(soft, 0, 0, 0)))
        // A line of light climbs the tree; the snow glows with as much of it as is on.
        let on = Self.ease((since - 0.4) / 3), foot = scene.foot / h
        var lights = sprite(.shine, x, down, w, h, alpha: shown("scene-lights"), color: Self.rgb(0xFFBE70), texture: "scene-lights",
                            param: foot + 0.06 - on * (foot + 0.70), extra: SIMD4(0.93, 0.93, 0.93, soft))   // steady: nothing on the page twinkles
        lights.sprite.color.w = Float(on)
        lights.sprite.clip.x = Float(foot)
        out.append(lights)
        let night = GlobeStyle.classic
        for (i, (page, hook)) in zip(book.pages, Self.treeSpots).enumerated() {
            let r = 0.054, px = x + hook.0, py = down + hook.1 + 0.012 + r * (Self.eye + 0.1)
            thread(from: (px, down + hook.1), to: (px, py - r * Self.eye(book.design(page.main))), into: &out)
            // It hangs among the boughs: they're a little darker behind it.
            out.append(sprite(.shadow, px + r * 0.2, py + r * 0.3, r * 1.5, r * 1.5, alpha: 0.75, color: SIMD3(0.0, 0.01, 0.01)))
            bauble(page.main, px, py, r, t: t + Double(i) * 7, shown: shown, into: &out, style: night, lit: on)
        }
        for (i, hook) in Self.treeFlakes.enumerated() {
            let n = Double(i) + 90, r = 0.04
            thread(from: (x + hook.0, down + hook.1), to: (x + hook.0, down + hook.1 + 0.02), into: &out)
            flake(x + hook.0, down + hook.1 + 0.02 + r, r, turn: 0.95 * sin(t * 0.4 + n * 1.7), design: i % 4, style: night, into: &out)
        }
        // The star: cut crystal, lit from inside when its turn comes, a soft warm light round it.
        let starOn = Self.ease((since - 3.2) / 1)
        // That light was drawn with the crystal star in it; the others get a round one.
        if book.top != .crystal { out.append(sprite(.glow, x + scene.star.x, down + scene.star.y, 0.17, 0.17, alpha: (book.top == .bow ? 0.10 : 0.32) * starOn, color: Self.rgb(0xFFC27A))) }
        else { out.append(sprite(.shine, x, down, w, h, alpha: shown("scene-star") * starOn, color: Self.rgb(0xFFC27A), texture: "scene-star", param: -2,
                          extra: SIMD4(0.95, 0, 0, soft))) }
        top(book.top, x + scene.star.x, down + scene.star.y, 0.066, t: t, on: starOn, shown: shown, into: &out)
        text("letter", x, shown: shown, into: &out, alpha: Self.ease((since - 4) / 2), pale: true)
    }

    /// What stands at the top of the tree, `r` from its middle to a point. `on`: 0…1, how much it's lit.
    private func top(_ design: TreeTop, _ x: Double, _ y: Double, _ r: Double, t: Double, on: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        if let picture = design.picture {
            // The picture is 0.30 m across, the star in it 0.23 (toppers.js).
            let half = r * 1.30 * (design == .bow ? 1.15 : 1), light = Float(design == .starlight ? 0.55 + 0.75 * on : 0.80 + 0.35 * on)
            out.append(sprite(.lit, x, y + (design == .bow ? r * 0.25 : 0), half, half, alpha: shown(picture), color: SIMD3(light, light, light), texture: picture))
            if design == .starlight { out.append(sprite(.glow, x, y, r * 2.2, r * 2.2, alpha: 0.30 * on, color: Self.rgb(0xFFB45A))) }
            if design == .bow { return }
        } else {
            flake(x, y, r, turn: 0.3 * sin(t * 0.35), design: design == .crystal ? 4 : 0, style: .classic, glow: 0.8 * on, into: &out)
        }
        out.append(sprite(.glint, x - 0.18 * r, y - 0.21 * r, r * 1.5, r * 1.5, alpha: on * 0.42, color: Self.rgb(0xFFF0D0)))
    }

    /// One of them by itself, lit, filling a square, to choose it by.
    func sample(_ design: TreeTop) -> [StoryDraw] {
        var out: [StoryDraw] = []
        top(design, 0, 0, 0.36, t: 2, on: 0.6, shown: { _ in 1 }, into: &out)
        return out
    }

    /// Whether a point is on what stands at the top of the tree, with the tree in view.
    func onTop(_ point: (x: Double, y: Double), position: Double) -> Bool {
        guard abs(position - Double(book.count - 1)) < 0.02 else { return false }
        let scene = Self.scene
        return hypot(point.x - scene.star.x, point.y - (scene.tall / 2 - half) * 0.4 - scene.star.y) < 0.11
    }

    // MARK: Pieces

    private func snowGlobe(_ x: Double, y: Double, r: Double, photo: String, month: Int, plate: String, t: Double, stir: Double,
                           shown: (String) -> Double, into out: inout [StoryDraw]) {
        guard !bare else { return }
        let clip = SIMD4(Float(x), Float(y), Float(r * 0.985), 0), palette = Self.palettes[month - 1]
        let bottom = y + r * 1.12
        out.append(sprite(.shadow, x, bottom + r * 0.17, r * 1.12, r * 0.17, alpha: 0.55, color: Self.rgb(0x24406E)))
        out.append(sprite(.base, x, bottom, r * 0.80, r * 0.25, alpha: 1, color: Self.rgb(0x5A2E22)))
        out.append(sprite(.picture, x, bottom + r * 0.055, r * 0.55, r * 0.11, alpha: shown(plate), color: SIMD3(1, 1, 1), texture: plate))
        // The photo, and its people standing in front of it like a paper theatre.
        let sway = sin(t * 0.55 + Double(month)), main = "main-\(photo)", cut = "cut-\(photo)"
        let breathe = 1 - 0.025 * (1 + sin(t * 0.21 + Double(month))) / 2
        out.append(sprite(.inside, x, y, r, r, alpha: 1, color: palette.low, texture: main, param: shown(main),
                          extra: SIMD4(Float(-0.014 * sway), 0, Float(breathe), 0)))
        if shown(cut) > 0 {
            out.append(sprite(.cutout, x, y, r, r, alpha: shown(cut), color: SIMD3(1, 1, 1), texture: cut,
                              extra: SIMD4(Float(0.016 * sway), 0, Float(breathe * 0.985), 0)))
        }
        weather(month, x, y, r, clip: clip, t: t, stir: stir, into: &out)
        out.append(sprite(.mound, x, y, r, r, alpha: 1, color: Self.rgb(0xF3F7FF), param: Double(month)))
        out.append(sprite(.glass, x, y, r * 1.06, r * 1.06, alpha: 1, color: palette.low, param: t))
        out.append(sprite(.drift, x, bottom + r * 0.235, r * 1.05, r * 0.10, alpha: 1, color: Self.rgb(0xE6EEFA)))
    }

    /// What falls in the globe: snow, hearts, petals, fireflies, golden dust, leaves.
    private func weather(_ month: Int, _ x: Double, _ y: Double, _ r: Double, clip: SIMD4<Float>, t: Double, stir: Double, into out: inout [StoryDraw]) {
        func add(_ kind: Kind, _ px: Double, _ py: Double, _ size: Double, _ color: UInt32, _ alpha: Double, turn: Double = 0) {
            var s = sprite(kind, x + px * r, y + py * r, size * r, size * r, alpha: alpha, color: Self.rgb(color), turn: turn)
            s.sprite.clip = clip
            out.append(s)
        }
        let seed = Double(month) * 100
        /// Falls slowly from top to bottom, swaying.
        func fall(_ i: Int, _ speed: Double) -> (x: Double, y: Double) {
            let h = seed + Double(i), way = Self.hash(h) + t * speed * (0.7 + 0.6 * Self.hash(h + 40))
            return ((Self.hash(h * 1.7 + 5) * 2 - 1) * 0.95 + 0.09 * sin(t * (0.5 + Self.hash(h)) + h), (way - way.rounded(.down)) * 2.1 - 1.05)
        }
        func drop(_ kind: Kind, _ count: Int, _ speed: Double, _ size: ClosedRange<Double>, _ colors: [UInt32], alpha: Double = 0.95, from: Int = 0) {
            for i in from..<(from + count) {
                let p = fall(i, speed), h = Self.hash(Double(i) * 5.1 + seed)
                add(kind, p.x, p.y, size.lowerBound + (size.upperBound - size.lowerBound) * h, colors[i % colors.count], alpha,
                    turn: t * (0.4 + h) * (i % 2 == 0 ? 1 : -1) + h * 6)
            }
        }
        switch month {
        case 1: drop(.snow, 46, 0.075, 0.010...0.026, [0xFFFFFF])
        case 2:
            drop(.snow, 22, 0.065, 0.010...0.022, [0xFFFFFF])
            drop(.heart, 11, 0.05, 0.030...0.055, [0xFF7D9C, 0xF4547C, 0xFFB3C4], from: 50)
        case 3:
            drop(.snow, 16, 0.07, 0.010...0.020, [0xFFFFFF])
            drop(.petal, 8, 0.05, 0.026...0.040, [0xFFF3C4, 0xF8E38A], from: 50)
        case 4: drop(.petal, 24, 0.055, 0.028...0.050, [0xFFC4D8, 0xFFE1EA, 0xF79BBD])
        case 5: drop(.petal, 22, 0.05, 0.026...0.048, [0xFFFFFF, 0xFFD9E6, 0xD9C8FF])
        case 6, 7, 8:
            let colors: [UInt32] = month == 8 ? [0xFFC766, 0xFFE0A0] : month == 7 ? [0xFFE58A, 0xFF9E80, 0xA8D8FF] : [0xE9FF8C, 0xFFF0A0]
            for i in 0..<22 {
                let h = seed + Double(i), speed = 0.25 + 0.3 * Self.hash(h)
                let px = 0.85 * sin(t * speed * 0.7 + h * 2.1), py = 0.72 * sin(t * speed * 0.53 + h * 3.3) - 0.05
                add(.glow, px, py, 0.11 + 0.05 * Self.hash(h + 8), colors[i % colors.count],
                    0.2 + 0.75 * pow(0.5 + 0.5 * sin(t * (1.1 + Self.hash(h + 2)) + h * 5), 2))
            }
        case 9: drop(.leaf, 12, 0.055, 0.045...0.075, [0xE9A23B, 0xC9772E, 0xA9B04A])
        case 10: drop(.leaf, 20, 0.06, 0.045...0.080, [0xE2672A, 0xF0A030, 0xB93A24])
        case 11:
            drop(.leaf, 8, 0.055, 0.040...0.065, [0xA5612F, 0xC98A45])
            drop(.snow, 20, 0.07, 0.010...0.020, [0xFFFFFF], from: 50)
        default:
            drop(.snow, 40, 0.07, 0.010...0.026, [0xFFFFFF])
            for i in 0..<12 {
                let a = Double(i) / 12 * 2 * .pi + 0.2
                add(.glow, 0.93 * cos(a), 0.93 * sin(a), 0.16, [0xFF6B5E, 0xFFD27A, 0x7BE0A0, 0x86B8FF][i % 4], 0.5 + 0.35 * sin(t * 1.6 + Double(i) * 1.7))
            }
        }
        // Just been shaken: snow whirls round and settles.
        guard stir > 0.02 else { return }
        for i in 0..<84 {
            let h = Double(i), out = Self.hash(h * 1.9 + 2).squareRoot()
            let a = Self.hash(h * 3.1) * 2 * .pi + t * (1.4 + 1.6 * (1 - out))
            add(.snow, out * cos(a) * 0.98, out * sin(a) * 0.92 + 0.05, 0.010 + 0.020 * Self.hash(h + 7), 0xFFFFFF,
                stir * (0.5 + 0.5 * Self.hash(h + 1)))
        }
    }

    /// A photo in one of five ornaments, baked by scripts/trim/ornaments.js. `r`: the ball's
    /// radius; the ring its thread ties to is `eye(design)` radii above its middle. `style`: whose
    /// light it's in. `lit`: 0…1, how much the tree's lights add. `blur`: 0 in focus … 1, when
    /// every point of it is a disc `reach` of `r` in radius. It turns a little on its thread,
    /// slowly; what it looks like is seeded by the photo, never by where it is, so nothing
    /// changes from frame to frame.
    private func bauble(_ photo: String, _ x: Double, _ y: Double, _ r: Double, t: Double, shown: (String) -> Double,
                        into out: inout [StoryDraw], dim: Double = 1, style: GlobeStyle? = nil, lit: Double = 0, blur: Double = 0, alpha: Double = 1, design: OrnamentDesign? = nil) {
        let design = design ?? book.design(photo)
        let key = "small-\(photo)", style = style ?? book.style
        let seed = Self.hash(Double(photo.utf8.reduce(0) { ($0 * 31 + Int($1)) % 9973 }))
        // The picture is taller than the ball, by its neck or cap and its ring; a little larger
        // still, since it spreads when it's out of focus.
        var ball = sprite(.crystal, x, y - 0.3 * r, r * 1.1 * Self.room, r * 1.4 * Self.room, alpha: alpha, color: style.trim.light * Float(dim), texture: key, param: shown(key),
                          extra: SIMD4(Float(style.veil), Float(0.3 * sin(t * 0.27 + seed * 40)), style.gilt ? 1 : 0, Float(lit)))
        ball.sprite.color.w = Float(dim)
        ball.sprite.clip = SIMD4(Float(blur), Float(OrnamentDesign.allCases.firstIndex(of: design) ?? 0), 0, Float(style.room))
        out.append(ball)
        // Now and then, for about a second, a stone or the glass catches a lamp. Rarely: each
        // has its own slow beat, so a page shows one at a time, or none.
        let beat = 13 + 8 * seed, phase = (t + seed * 97).truncatingRemainder(dividingBy: beat)
        // Not as it comes up close, on its way into the globe: there it would be a floodlight.
        guard phase < 1.2, r < 0.15 else { return }
        let which = Self.hash(seed * 7 + ((t + seed * 97) / beat).rounded(.down)), flash = pow(sin(.pi * phase / 1.2), 2), angle = 2 * .pi * which
        // Where it can: the chips or the glass's shoulder, a facet, a stone of the ring, the silver.
        let spot: (Double, Double) = switch design {
        case .glass, .medallion: which < 0.5 ? (-0.42 + 0.5 * which, 0.72) : (-0.36, -0.50)
        case .crystal: (0.84 * cos(angle), 0.84 * sin(angle))
        case .jewelled: (0.872 * cos(angle), 0.872 * sin(angle))
        case .silvered: (-0.45 - 0.2 * which, -0.55 + 0.2 * which)
        }
        out.append(sprite(.glint, x + spot.0 * r, y + spot.1 * r, r * 0.42, r * 0.42, alpha: 0.75 * flash * dim * alpha, color: SIMD3(1, 0.97, 0.9), param: blur))
    }

    /// `design`: 0…3 the snowflakes, 4 the tree's star. `glow`: light of its own, warm. `blur`: as the ball's.
    private func flake(_ x: Double, _ y: Double, _ r: Double, turn: Double, design: Int, style: GlobeStyle? = nil, glow: Double = 0, blur: Double = 0, into out: inout [StoryDraw]) {
        // A little larger than the flake, which spreads when it's out of focus.
        var draw = sprite(.flake, x, y, r * Self.room, r * Self.room, alpha: 1, color: SIMD3(1, 1, 1) + SIMD3(1.0, 0.78, 0.45) * Float(glow),
                          extra: SIMD4(Float(turn), Float((style ?? book.style).room), Float(design), 0))
        draw.sprite.clip.x = Float(blur)
        out.append(draw)
    }

    private func thread(from: (x: Double, y: Double), to: (x: Double, y: Double), blur: Double = 0, alpha: Double = 1, into out: inout [StoryDraw]) {
        // Out of focus (`blur`: how far it spreads) a thread is wider and fainter.
        // Its ends spread as well.
        let wide = 1 + blur / 0.0017, dx = to.x - from.x, dy = to.y - from.y, long = hypot(dx, dy) / 2 + blur
        out.append(sprite(.thread, (from.x + to.x) / 2, (from.y + to.y) / 2, 0.0017 * wide, long, alpha: 0.85 * alpha / wide,
                          color: Self.rgb(book.style.gilt ? 0xE8C27A : 0xDDE3EA), param: min(2 * blur / long, 1), turn: -atan2(dx, dy)))
    }

    /// `pale`: cream with a soft shade round it, for dark ground.
    private func text(_ key: String, _ x: Double, shown: (String) -> Double, into out: inout [StoryDraw], alpha: Double = 1, pale: Bool = false) {
        out.append(sprite(.picture, x, textY, 0.46, 0.46 * StoryArt.textShape, alpha: shown(key) * alpha, color: pale ? Self.rgb(0xFFF3DC) : SIMD3(1, 1, 1),
                          texture: key, param: pale ? 1 : 0, extra: SIMD4(pale ? 0.8 : 0, 0, 0, 0)))
    }

    /// How low a dressed garland reaches, `x` from a page's middle and `r` to either side.
    static func reach(_ x: Double, _ r: Double) -> Double {
        guard let under = StoryTrim.garland?.under else { return 0 }
        let a = Int((max(0, abs(x) - r) * 100).rounded()), b = Int(((abs(x) + r) * 100).rounded())
        return under[min(a, under.count - 1)...min(b, under.count - 1)].max() ?? 0
    }

    /// Two swags a page, hung from nails.
    static func garlandY(_ x: Double, half: Double) -> Double {
        if StoryTrim.garland != nil { return -half + max(0.02, reach(x, 0) - 0.07) }
        let u = x / spacing + 0.5
        return -half + 0.085 + 0.085 * pow(abs(sin(2 * .pi * u)), 0.8)
    }

    /// A second strand hangs further off (as `FAR` in scripts/trim/pack.js, which put it out of
    /// focus by as much): smaller, nearer the eye's level, its swags between the garland's.
    static let far = 1.30
    /// Its line where it's `x` along (from a page's middle, as measured at the garland).
    static func strandY(_ x: Double, half: Double) -> Double { StoryLens.height(StoryTrim.garland == nil ? garlandY(x + spacing / 4, half: half) : -half + 0.04, at: far) }

    /// The far strand, all the way along: it passes slower than the garland, so its stretches
    /// aren't the pages'. `night`: as for the garland.
    private func strand(at position: Double, t: Double, night: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        // Behind a dressed one there'd be too much green.
        guard StoryTrim.garland == nil else { return }
        let room = book.style.trim, dusk = GlobeStyle.night
        let light = (room.light + (dusk.light - room.light) * Float(night)) * 0.62, lamps = room.lamps + (dusk.lamps - room.lamps) * night
        let depth = Self.spacing * Self.garlandShape / 2, wide = Self.spacing / 2 / Self.far
        for tile in -2...book.count {
            let x = ((Double(tile) + 0.75 - position) * Self.spacing) / Self.far
            guard abs(x) < 0.5 + wide else { continue }
            let y = StoryLens.height(-half + depth, at: Self.far)
            out.append(sprite(.lit, x, y, wide, depth / Self.far, alpha: shown("garland-far"), color: light, texture: "garland-far"))
            // Its bulbs are small discs. Steady: far off, a change in one would read as a flicker.
            out.append(sprite(.shine, x, y, wide, depth / Self.far, alpha: shown("garland-far-lights"), color: Self.rgb(0xFFB866), texture: "garland-far-lights",
                              param: -2, extra: SIMD4(Float(lamps * 1.4), Float(lamps * 1.4), Float(lamps * 1.4), 0)))
        }
    }

    /// A page's stretch of fir, its fairy lights, and the snowflakes that hang from it.
    /// `night`: 0 in the book's room … 1 out of doors, where the tree stands.
    private func garland(_ x: Double, index: Int, t: Double, night: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        let room = book.style.trim, dusk = GlobeStyle.night
        let light = room.light + (dusk.light - room.light) * Float(night), lamps = room.lamps + (dusk.lamps - room.lamps) * night
        let all = flakes(page: index, t: t)
        func hang(_ f: Flake) {
            let fx = Self.across(x, f.distance) + f.x
            thread(from: (fx, f.hook), to: (fx, f.y - f.r), blur: f.blur * f.r * Self.reach, into: &out)
            flake(fx, f.y, f.r, turn: f.turn, design: f.design, style: night > 0.5 ? .classic : nil, blur: f.blur, into: &out)
        }
        for f in all.sorted(by: { $0.distance > $1.distance }) where !f.near { hang(f) }
        defer { for f in all where f.near { hang(f) } }
        let depth = Self.spacing * Self.garlandShape / 2, rim = room.rim + (dusk.rim - room.rim) * Float(night)
        var fir = sprite(.lit, x, -eaves + depth, Self.spacing / 2, depth, alpha: shown("garland"), color: light, texture: "garland", param: 1)
        fir.sprite.clip = SIMD4(rim.x, rim.y, 0, rim.z)
        out.append(fir)
        // Its bulbs, steady: nothing on the page twinkles.
        let lit = Float(lamps * 0.9)
        out.append(sprite(.shine, x, -eaves + depth, Self.spacing / 2, depth, alpha: shown("garland-lights"), color: Self.rgb(0xFFB866), texture: "garland-lights",
                          param: -2, extra: SIMD4(lit, lit, lit, 0)))
    }

    private func sprite(_ kind: Kind, _ x: Double, _ y: Double, _ w: Double, _ h: Double, alpha: Double, color: SIMD3<Float>,
                        texture: String? = nil, param: Double = 0, turn: Double = 0, extra: SIMD4<Float> = .zero) -> StoryDraw {
        StoryDraw(sprite: StorySprite(place: SIMD4(Float(x), Float(y), Float(w), Float(h)),
                                      look: SIMD4(Float(turn), kind.rawValue, Float(min(max(alpha, 0), 1)), Float(param)),
                                      color: SIMD4(color, 1), clip: .zero, extra: extra), texture: texture)
    }

    static func ease(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        return u * u * u * (u * (u * 6 - 15) + 10)
    }

    static func hash(_ n: Double) -> Double { let s = sin(n * 127.1 + 311.7) * 43758.5453; return s - s.rounded(.down) }
}

/// The film's timing, in bars of its music (`StoryMusic`), so pages turn on the beat.
struct StoryTiming {
    /// Pages in the book, cover and ending included.
    let count: Int
    static let page = 3 * StoryMusic.bar
    static let ending = 9 * StoryMusic.bar
    static let turn = 1.5

    var length: Double { Double(count - 1) * Self.page + Self.ending }

    func position(at t: Double) -> Double {
        let index = min(Int(t / Self.page), count - 1)
        guard index > 0 else { return 0 }
        return Double(index - 1) + StoryStage.ease((t - Double(index) * Self.page) / Self.turn)
    }

    /// The globe is shaken by the move and settles.
    func stir(at t: Double) -> Double {
        let index = min(Int(t / Self.page), count - 1), s = t - Double(index) * Self.page
        return StoryStage.ease(s / 0.5) * exp(-max(0, s - 1) / 0.9)
    }

    func sinceEnd(at t: Double) -> Double { t - Double(count - 1) * Self.page - Self.turn * 0.6 }
}
