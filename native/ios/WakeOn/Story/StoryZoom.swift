import Foundation
import simd

/// Looking closer at the tree's page, as in Photos: pinch to zoom, drag to move about when zoomed,
/// tap twice to go in on a spot and back out. It gives at its limits and carries on a little when
/// let go. Lengths are in screen widths from the middle of the screen, y down, as `StorySprite`'s.
/// A point `p` of the page is drawn at `offset + scale * p`.
struct StoryZoom: Equatable {
    static let most = 4.0
    /// How far in two taps go.
    static let tapped = 2.5
    /// How fast a glide dies away, a second: let go, a pan loses 86% of its speed every second, as a scroll view's does.
    static let slowing = 2.0, settling = 11.0

    private(set) var scale = 1.0
    private(set) var offset = SIMD2<Double>(0, 0)
    /// Half the screen's height.
    var half = 1.0
    init(half: Double = 1) { self.half = half }

    private struct Pose: Equatable { var scale: Double, offset: SIMD2<Double> }
    /// Where a gesture began, and how far its finger had already moved by then.
    private var held: Pose?
    private var came = SIMD2<Double>(0, 0)
    /// On its way somewhere by itself: `to + (from - to) * exp(-rate * seconds)`.
    private struct Glide: Equatable { var from: Pose, to: Pose, began: Double, rate: Double }
    private var glide: Glide?
    private(set) var pinching = false

    /// Closer than the whole page: a drag moves the page about and no longer turns it.
    var zoomed: Bool { scale > 1.01 || (glide?.to.scale ?? 1) > 1.01 }
    var moving: Bool { glide != nil || held != nil }

    // MARK: Where things are

    func place(_ p: SIMD2<Double>) -> SIMD2<Double> { offset + scale * p }
    /// The point of the page under a point of the screen.
    func point(at screen: SIMD2<Double>) -> SIMD2<Double> { (screen - offset) / scale }

    /// The furthest the page may be moved at a scale, so its edge never comes inside the screen's.
    static func reach(_ scale: Double, half: Double) -> SIMD2<Double> { SIMD2(0.5, half) * max(scale - 1, 0) }
    private func kept(_ pose: Pose) -> Pose {
        let s = min(max(pose.scale, 1), Self.most), reach = Self.reach(s, half: half)
        return Pose(scale: s, offset: simd_clamp(pose.offset, -reach, reach))
    }
    /// Past a limit by `over`, it follows the finger less and less, and never further than `span`.
    static func band(_ over: Double, span: Double) -> Double {
        let far = abs(over)
        return (over < 0 ? -1 : 1) * (1 - 1 / (far * 0.55 / span + 1)) * span
    }
    /// A pose a finger asked for, as it's shown while the finger is down.
    private func given(_ pose: Pose) -> Pose {
        var s = pose.scale
        if s < 1 { s = 1 + Self.band(s - 1, span: 0.3) } else if s > Self.most { s = Self.most + Self.band(s - Self.most, span: 2) }
        let reach = Self.reach(min(max(s, 1), Self.most), half: half), inside = simd_clamp(pose.offset, -reach, reach), over = pose.offset - inside
        return Pose(scale: s, offset: inside + SIMD2(Self.band(over.x, span: 1), Self.band(over.y, span: 2 * half)))
    }

    // MARK: Fingers

    /// Two fingers, `magnification` times as far apart as they began, about the point of the screen they began on.
    mutating func pinch(_ magnification: Double, about anchor: SIMD2<Double>, now: Double) {
        step(now)
        if !pinching { held = Pose(scale: scale, offset: offset); glide = nil; pinching = true }
        guard let held else { return }
        // What was under the fingers stays under them.
        let wanted = held.scale * max(magnification, 0.01), under = (anchor - held.offset) / held.scale
        let size = given(Pose(scale: wanted, offset: .zero)).scale, shown = given(Pose(scale: wanted, offset: anchor - size * under))
        (scale, offset) = (shown.scale, shown.offset)
    }
    /// One finger, moved `translation` from where it came down; the page moves by what it has moved
    /// since the first call (a drag is only known for one after a few points). Does nothing at the whole page.
    mutating func pan(_ translation: SIMD2<Double>, now: Double) {
        guard !pinching else { return }
        step(now)
        if held == nil { held = Pose(scale: scale, offset: offset); glide = nil; came = translation }
        guard let held, held.scale > 1.01 else { return }
        offset = given(Pose(scale: held.scale, offset: held.offset + translation - came)).offset
    }
    /// The fingers left, moving at `velocity` screen widths a second. `still`: Reduce Motion, so it's there at once.
    mutating func release(velocity: SIMD2<Double> = .zero, now: Double, still: Bool = false) {
        guard held != nil || pinching else { return }
        step(now)
        let panned = !pinching
        (held, pinching, came) = (nil, false, .zero)
        let from = Pose(scale: scale, offset: offset), rested = kept(from)
        // Within its limits it carries on and slows; where that would pass a limit it stops there. Out of them it comes back.
        let carried = panned && rested == from && scale > 1.01
        let to = carried ? kept(Pose(scale: scale, offset: offset + velocity / Self.slowing)) : rested
        go(from: from, to: to, rate: carried && to.offset == offset + velocity / Self.slowing ? Self.slowing : carried ? Self.slowing * 3 : Self.settling, now: now, still: still)
    }
    /// Two taps on a point of the screen: in on it, or back out to the whole page.
    mutating func tapTwice(at screen: SIMD2<Double>, now: Double, still: Bool = false) {
        step(now)
        let from = Pose(scale: scale, offset: offset)
        let to = zoomed ? Pose(scale: 1, offset: .zero) : kept(Pose(scale: Self.tapped, offset: screen - Self.tapped * point(at: screen)))
        go(from: from, to: to, rate: Self.settling, now: now, still: still)
    }
    /// VoiceOver's zoom: twice as close about the middle, or half.
    mutating func nudge(closer: Bool, now: Double, still: Bool = false) {
        step(now)
        let target = min(max((glide?.to.scale ?? scale) * (closer ? 2 : 0.5), 1), Self.most), middle = point(at: .zero)
        go(from: Pose(scale: scale, offset: offset), to: kept(Pose(scale: target, offset: -target * middle)), rate: Self.settling, now: now, still: still)
    }
    /// Back to the whole page, at once: the reader has left it.
    mutating func reset() { self = StoryZoom(half: half) }

    private mutating func go(from: Pose, to: Pose, rate: Double, now: Double, still: Bool) {
        if still || from == to { (scale, offset, glide) = (to.scale, to.offset, nil) } else { glide = Glide(from: from, to: to, began: now, rate: rate) }
    }
    /// Moves a glide along to `now`.
    mutating func step(_ now: Double) {
        guard let g = glide else { return }
        let left = exp(-g.rate * max(now - g.began, 0))
        // Done when what's left couldn't be seen.
        if left * max(abs(g.from.scale - g.to.scale), simd_length(g.from.offset - g.to.offset)) < 0.0004 { (scale, offset, glide) = (g.to.scale, g.to.offset, nil); return }
        scale = g.to.scale + (g.from.scale - g.to.scale) * left
        offset = g.to.offset + (g.from.offset - g.to.offset) * left
    }

    // MARK: Drawing

    /// How much of the finer picture of the tree shows: none at the whole page, all of it by one and a half times.
    var fine: Double { StoryStage.ease((scale - 1.08) / 0.4) }

    /// The page's sprites as seen this close. Everything on the page moves as one, so what hangs on
    /// the tree stays on it; the sky behind and the lens's own vignette and grain stay where they
    /// are. The garland is near the reader and out of the way of a closer look: it fades.
    /// `detail`: the part of the tree's picture there's a finer one of (left, top, right, bottom,
    /// from the picture's middle), drawn over it once it's loaded (`shown`).
    func apply(_ draws: [StoryDraw], detail: SIMD4<Double>? = nil, shown: Double = 0) -> [StoryDraw] {
        guard scale != 1 || offset != .zero else { return draws }
        let s = Float(scale), o = SIMD2<Float>(Float(offset.x), Float(offset.y)), near = Float(1 - StoryStage.ease((scale - 1) / 0.35))
        var out: [StoryDraw] = []
        out.reserveCapacity(draws.count + 1)
        for var draw in draws {
            let kind = StorySprite.Kind(rawValue: draw.sprite.look.y)
            if kind == .backdrop || kind == .grade { out.append(draw); continue }
            let p = draw.sprite.place
            draw.sprite.place = SIMD4(o.x + s * p.x, o.y + s * p.y, s * p.z, s * p.w)
            // A circle to stay inside goes with it.
            if draw.sprite.clip.z > 0 { let c = draw.sprite.clip; draw.sprite.clip = SIMD4(o.x + s * c.x, o.y + s * c.y, s * c.z, c.w) }
            if let name = draw.texture, name.hasPrefix("garland") { draw.sprite.look.z *= near }
            out.append(draw)
            if draw.texture == "scene", let detail, shown > 0, fine > 0 {
                // The same picture, finer, over the part of it the tree is in.
                var over = draw
                let q = draw.sprite.place
                over.sprite.place = SIMD4(q.x + s * Float((detail.x + detail.z) / 2), q.y + s * Float((detail.y + detail.w) / 2), s * Float((detail.z - detail.x) / 2), s * Float((detail.w - detail.y) / 2))
                over.sprite.look.z = Float(fine * shown) * draw.sprite.look.z
                over.texture = "scene-detail"
                out.append(over)
            }
        }
        return out
    }
}
