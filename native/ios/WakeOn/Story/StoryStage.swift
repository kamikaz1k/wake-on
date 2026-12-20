import Foundation
import simd

/// One thing to draw. Matches `StorySprite` in StoryShaders.metal. Lengths are in screen widths,
/// from the middle of the screen, y down.
struct StorySprite {
    enum Kind: Float {
        case backdrop, inside, cutout, mound, glass, base, ornament, picture, glow, snow, heart, petal, leaf, thread, star, shadow, drift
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

/// Where everything in the book is at a moment: the live book and the film draw the same thing.
/// The book is one long winter scene under a garland. The camera travels along it from the cover,
/// past a snow globe for each month, to a lit tree.
struct StoryStage {
    typealias Kind = StorySprite.Kind
    let book: StoryBook
    /// Screen height over its width.
    let height: Double

    static let spacing = 1.15
    static let globe = (x: 0.0, y: 0.15, r: 0.35)
    /// Where the snow starts.
    static let ground = 0.50
    private var half: Double { height / 2 }
    /// The text sits on the snow, not at the bottom of a tall phone.
    private var textY: Double { min((0.635 + half) / 2, 0.80) }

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
    struct Moment: Equatable { var index: Int, turn: GlobeTurn, alpha: Double, place: GlobePlace }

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
        let turn = GlobeTurn(yaw: 2 * .pi * along, sway: Self.sway * sin(2 * .pi * part), mist: Self.ease(half / 0.44), clear: 1 - Self.ease((half - 0.04) / 0.38))
        return Moment(index: min(max(Int(along.rounded()), 0), book.count - 2), turn: turn, alpha: 1 - Self.ease((position - last) / 0.6),
                      place: GlobePlace(frame: height / r, middle: floor / r))
    }

    /// The furthest the photo and its people turn from the reader, in radians.
    static let sway = 0.3

    /// The photo in the globe, and the words on its plate.
    func contents(_ index: Int) -> (photo: String?, words: String) {
        book.pages.indices.contains(index - 1) ? (book.pages[index - 1].main, book.pages[index - 1].name) : (book.pages.last?.main, "\(book.year)")
    }

    private func room(at position: Double, _ moment: Moment, t: Double, sinceEnd: Double, shown: (String) -> Double) -> [StoryDraw] {
        // The tree outside, only when it can be seen.
        var out = moment.alpha < 1 ? hills(at: position, t: t, stir: 0, sinceEnd: sinceEnd, shown: shown, only: book.count - 1) : []
        // After a change of style, over the globe before.
        for globe in shown("globe") < 1 ? ["globe-before", "globe"] : ["globe"] {
            out.append(sprite(.picture, 0, 0, 0.5, half, alpha: moment.alpha * shown(globe), color: SIMD3(1, 1, 1), texture: globe))
        }
        for index in 0..<book.count {
            let x = (Double(index) - position) * Self.spacing
            guard abs(x) < 1.12 else { continue }
            garland(x, index: index, t: t, shown: shown, into: &out)
            guard index < book.count - 1 else { continue }
            // The cover hangs four of the year's photos.
            let some = book.pages.enumerated().filter { $0.offset % max(book.pages.count / 4, 1) == 0 }.map(\.element.main)
            let page = index == 0 ? StoryPage(month: 1, start: .distantPast, photos: [""] + some, line: "") : book.pages[index - 1]
            hang(page, x, t: t, shown: shown, into: &out)
            let words = index == 0 ? "cover" : "line-\(page.month)"
            var draw = sprite(.picture, x, textY, 0.46, 0.46 * StoryArt.textShape, alpha: shown(words), color: book.style.ink, texture: words, param: 1)
            draw.sprite.extra.x = book.style.pale ? 0 : 0.75
            out.append(draw)
        }
        return out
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
        for index in 0..<book.count {
            let x = (Double(index) - position) * Self.spacing
            guard abs(x) < 1.12, only == nil || only == index else { continue }
            if index == 0 { cover(x, t: t, stir: stir, shown: shown, into: &out) }
            else if index == book.count - 1 { ending(x, t: t, since: sinceEnd, shown: shown, into: &out) }
            else { page(book.pages[index - 1], x, t: t, stir: stir, shown: shown, into: &out) }
            if only == nil { garland(x, index: index, t: t, shown: shown, into: &out) }
        }
        // Snow falls in front of everything, all year: it's a Christmas book.
        for i in 0..<54 {
            let h = Double(i), near = Self.hash(h + 3)
            let speed = 0.045 + 0.075 * near
            let across = Self.hash(h * 1.3) * 1.3 + 0.03 * sin(t * (0.4 + near * 0.5) + h) - position * (0.5 + near)
            let x = across - 1.3 * (across / 1.3).rounded(.down) - 0.65
            let fall = Self.hash(h * 2.1 + 9) * height + t * speed
            let y = fall.truncatingRemainder(dividingBy: height) - half
            let size = 0.003 + 0.008 * near * near
            out.append(sprite(.snow, x, y, size, size, alpha: 0.35 + 0.4 * near, color: SIMD3(1, 1, 1)))
        }
        return out
    }

    // MARK: Pages

    private func page(_ page: StoryPage, _ x: Double, t: Double, stir: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        snowGlobe(x, y: Self.globe.y, r: Self.globe.r, photo: page.main, month: page.month, plate: "plate-\(page.month)",
                  t: t, stir: stir, shown: shown, into: &out)
        hang(page, x, t: t, shown: shown, into: &out)
        text("line-\(page.month)", x, shown: shown, into: &out)
    }

    private func hang(_ page: StoryPage, _ x: Double, t: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        for ornament in ornaments(of: page, t: t) {
            let (px, py) = (x + ornament.x, ornament.y)
            thread(from: (x + ornament.hook.x, ornament.hook.y), to: (px, py - ornament.r * 1.2), into: &out)
            bauble(ornament.photo, px, py, ornament.r, swing: ornament.swing, shown: shown, into: &out)
        }
    }

    struct Ornament { var photo: String; var x: Double; var y: Double; var r: Double; var swing: Double; var hook: (x: Double, y: Double) }

    /// The month's other photos, hanging from the garland. Also where to tap.
    func ornaments(of page: StoryPage, t: Double) -> [Ornament] {
        let spots = [(-0.365, 0.565, 0.108), (0.36, 0.585, 0.108), (-0.125, 0.405, 0.1), (0.125, 0.425, 0.1)]
        return zip(page.photos.dropFirst(), spots).enumerated().map { i, item in
            let (photo, spot) = item
            let swing = 0.045 * sin(t * (0.9 + 0.13 * Double(i)) + Double(i) * 1.9)
            let hook = (x: spot.0, y: Self.garlandY(spot.0, half: half))
            let length = spot.1 - half - hook.y
            return Ornament(photo: photo, x: hook.x - sin(swing) * length, y: hook.y + cos(swing) * length, r: spot.2, swing: swing, hook: hook)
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
            bauble(p.page.main, p.x, p.y, 0.056 * (1 + 0.22 * p.z), swing: 0, shown: shown, into: &out, dim: 0.72 + 0.28 * (p.z + 1) / 2)
        }
        for p in around where p.z < 0 { draw(p) }
        let hero = book.pages.last?.main ?? ""
        snowGlobe(center.x, y: center.y + 0.06, r: 0.27, photo: hero, month: 12, plate: "plate-year", t: t, stir: max(stir, 0.25), shown: shown, into: &out)
        for p in around where p.z >= 0 { draw(p) }
        text("cover", x, shown: shown, into: &out)
    }

    static let treeSpots = [(0.0, -0.32), (-0.075, -0.18), (0.09, -0.15), (-0.15, -0.02), (0.02, 0.0), (0.18, 0.02),
                            (-0.215, 0.15), (-0.05, 0.17), (0.12, 0.18), (-0.27, 0.335), (-0.09, 0.345), (0.265, 0.33)]

    /// Every month on one tree. The lights come on from the bottom up, then the letter appears.
    private func ending(_ x: Double, t: Double, since: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        out.append(sprite(.shadow, x, 0.545, 0.36, 0.06, alpha: 0.5, color: Self.rgb(0x24406E)))
        out.append(sprite(.glow, x, -0.02, 0.75, 0.75, alpha: 0.28 * Self.ease(since / 3), color: Self.rgb(0xFFB765)))
        out.append(sprite(.picture, x, -0.045, 0.47, 0.6, alpha: shown("tree"), color: SIMD3(1, 1, 1), texture: "tree"))
        for i in 0..<64 {
            let h = Double(i), v = (h + 0.5) / 64
            let y = 0.46 - 0.98 * v, reach = 0.40 * (y + 0.62) / 1.08
            let lx = (((h * 0.618).truncatingRemainder(dividingBy: 1)) * 2 - 1) * reach * 0.94
            let on = Self.ease((since - 0.4 - 3 * v) / 0.7)
            let twinkle = 0.72 + 0.28 * sin(t * (1.1 + Self.hash(h) * 1.4) + h * 2.3)
            light(x + lx, y, color: i, alpha: on * twinkle, size: 0.045, into: &out)
        }
        for (page, spot) in zip(book.pages, Self.treeSpots) {
            bauble(page.main, x + spot.0, spot.1, 0.066, swing: 0.03 * sin(t * 0.8 + spot.0 * 20), shown: shown, into: &out)
        }
        let starOn = Self.ease((since - 3.2) / 1)
        out.append(sprite(.glow, x, -0.635, 0.30, 0.30, alpha: starOn * (0.75 + 0.1 * sin(t * 1.3)), color: Self.rgb(0xFFD37A)))
        out.append(sprite(.star, x, -0.635, 0.085, 0.085, alpha: 1, color: Self.rgb(0xFFD98A), param: starOn))
        out.append(sprite(.drift, x, 0.545, 0.34, 0.055, alpha: 1, color: Self.rgb(0xE6EEFA)))
        text("letter", x, shown: shown, into: &out, alpha: Self.ease((since - 4) / 2))
    }

    // MARK: Pieces

    private func snowGlobe(_ x: Double, y: Double, r: Double, photo: String, month: Int, plate: String, t: Double, stir: Double,
                           shown: (String) -> Double, into out: inout [StoryDraw]) {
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

    private func bauble(_ photo: String, _ x: Double, _ y: Double, _ r: Double, swing: Double, shown: (String) -> Double,
                        into out: inout [StoryDraw], dim: Double = 1) {
        let key = "small-\(photo)"
        out.append(sprite(.ornament, x, y, r * 1.35, r * 1.35, alpha: 1, color: SIMD3(repeating: Float(dim)), texture: key, param: shown(key), turn: swing))
    }

    private func thread(from: (x: Double, y: Double), to: (x: Double, y: Double), into out: inout [StoryDraw]) {
        let dx = to.x - from.x, dy = to.y - from.y
        out.append(sprite(.thread, (from.x + to.x) / 2, (from.y + to.y) / 2, 0.003, hypot(dx, dy) / 2, alpha: 0.8,
                          color: Self.rgb(0xE8C27A), turn: -atan2(dx, dy)))
    }

    private func text(_ key: String, _ x: Double, shown: (String) -> Double, into out: inout [StoryDraw], alpha: Double = 1) {
        out.append(sprite(.picture, x, textY, 0.46, 0.46 * StoryArt.textShape, alpha: shown(key) * alpha, color: SIMD3(1, 1, 1), texture: key))
    }

    /// Two swags a page, hung from nails.
    static func garlandY(_ x: Double, half: Double) -> Double {
        let u = x / spacing + 0.5
        return -half + 0.085 + 0.085 * pow(abs(sin(2 * .pi * u)), 0.8)
    }

    private func garland(_ x: Double, index: Int, t: Double, shown: (String) -> Double, into out: inout [StoryDraw]) {
        let depth = Self.spacing * StoryArt.garlandShape / 2
        out.append(sprite(.picture, x, -half + depth, Self.spacing / 2, depth, alpha: shown("garland"), color: SIMD3(1, 1, 1), texture: "garland"))
        for i in 0..<15 {
            let h = Double(index * 15 + i), u = (Double(i) + 0.5) / 15 - 0.5
            let lx = u * Self.spacing, ly = Self.garlandY(lx, half: half) + 0.03 * (Self.hash(h) - 0.35)
            light(x + lx, ly, color: index * 15 + i, alpha: 0.75 + 0.25 * sin(t * (1 + Self.hash(h + 4)) + h * 2.1), size: 0.05, into: &out)
        }
    }

    /// A warm bulb, with some colour among them.
    private func light(_ x: Double, _ y: Double, color i: Int, alpha: Double, size: Double, into out: inout [StoryDraw]) {
        let color: UInt32 = [0xFFC873, 0xFFC873, 0xFF7A66, 0xFFC873, 0x8FD6A8, 0xFFC873, 0x92B8FF][i % 7]
        out.append(sprite(.glow, x, y, size, size, alpha: alpha, color: Self.rgb(color)))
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
