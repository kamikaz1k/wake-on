import SwiftUI

/// The home screen between chats: the orb in the middle, and round pictures of things from
/// Pixie's memory (`MemoryConceptStore`, `MemoryImages`) circling it on three tilted orbits.
/// Bubbles on the far side of an orbit are smaller, dimmer and pass behind the orb, so the rings
/// read as 3D. Each bubble also bobs a little. Tapping a bubble starts a chat about it.
///
/// Where the orbits would put two bubbles on top of each other, or on the orb, they're pushed
/// apart; the shown position then eases toward that target (`OrbitMotion`), so a bubble glides
/// instead of jumping when the push changes (it did, at the screen's edges, 2026-12-12).
///
/// Motion stops with Reduce Motion and while the app isn't active. It runs at 30 frames a
/// second: the orbits are slow, and the orb next to it already costs a share of the CPU.
struct MemoryOrbit<Orb: View>: View {
    let bubbles: [MemoryConcept]
    var enabled = true
    let start: (MemoryConcept) -> Void
    @ViewBuilder let orb: () -> Orb

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var images = MemoryImages.shared
    @State private var appeared = Date()
    @State private var motion = OrbitMotion()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = reduceMotion ? 8 : timeline.date.timeIntervalSince(appeared)
                let targets = OrbitLayout.places(count: bubbles.count, at: t, in: proxy.size)
                let shown = motion.follow(targets, ids: bubbles.map(\.label), at: t, size: proxy.size, snap: reduceMotion)
                ZStack {
                    orb().zIndex(0)
                    ForEach(Array(bubbles.enumerated()), id: \.element) { index, bubble in
                        let place = shown[index]
                        let appear = reduceMotion ? 1 : min(1, max(0, (t - 0.15 - Double(index) * 0.07) / 0.6))
                        MemoryBubble(concept: bubble, image: images.image(for: bubble)) { start(bubble) }
                            .disabled(!enabled)
                            .scaleEffect(place.scale * (0.6 + 0.4 * appear))
                            .opacity(place.opacity * appear)
                            .position(place.point)
                            .zIndex(place.depth)
                            .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: bubbles)
        .onAppear { appeared = Date() }
    }
}

/// Where the bubbles go: tilted orbits, then pushed apart.
enum OrbitLayout {
    struct Place: Equatable {
        var point: CGPoint
        /// -1 far side … 1 near side.
        var depth: Double
        var scale: Double
        var opacity: Double
    }

    static let diameter = MemoryBubble.diameter
    static let gap: Double = 12
    /// How far bubbles keep from the orb's centre (the orb is about 150 pt across).
    static let orbClearance: Double = 80

    /// Ring sizes as fractions of the free room, tilts and periods (seconds per lap; negative
    /// laps go the other way).
    static let rings: [(rx: Double, ry: Double, tilt: Double, period: Double)] =
        [(0.62, 0.30, -0.20, 70), (0.92, 0.62, 0.16, -95), (0.80, 0.95, 0.42, 120)]

    /// Where bubble `index` of `count` is on its orbit at time `t`: its ring is index mod 3,
    /// spread evenly round the ring.
    static func orbit(_ index: Int, of count: Int, at t: Double, in size: CGSize) -> Place {
        let ring = rings[index % rings.count]
        let onRing = max(1, (count - index % rings.count + rings.count - 1) / rings.count)
        let slot = Double(index / rings.count)
        let angle = 2 * .pi * (slot / Double(onRing) + Double(index % rings.count) * 0.13 + t / ring.period)
        let halfW = size.width / 2, halfH = size.height / 2
        let x0 = cos(angle) * ring.rx * (halfW - diameter / 2), y0 = sin(angle) * ring.ry * (halfH - diameter / 2)
        let x = x0 * cos(ring.tilt) - y0 * sin(ring.tilt) * 0.5
        let y = x0 * sin(ring.tilt) + y0 * cos(ring.tilt) + sin(t * 0.8 + Double(index) * 1.7) * 5
        let depth = sin(angle)
        let near = (depth + 1) / 2
        return Place(point: CGPoint(x: halfW + x, y: halfH + y), depth: depth, scale: 0.78 + 0.22 * near,
                     opacity: 0.55 + 0.45 * near)
    }

    /// Every bubble's target: its orbit place, pushed apart from the others and out of the orb
    /// along the line between centres, and kept on screen. The push grows smoothly with the
    /// overlap, so targets move continuously.
    static func places(count: Int, at t: Double, in size: CGSize) -> [Place] {
        var places = (0..<count).map { orbit($0, of: count, at: t, in: size) }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = diameter / 2
        func clamp(_ i: Int) {
            places[i].point.x = min(max(places[i].point.x, r + 6), size.width - r - 6)
            places[i].point.y = min(max(places[i].point.y, r + 6), size.height - r - 6)
        }
        for _ in 0..<10 {
            for i in places.indices {
                for j in places.indices where j > i {
                    var dx = places[j].point.x - places[i].point.x, dy = places[j].point.y - places[i].point.y
                    var d = (dx * dx + dy * dy).squareRoot()
                    if d < 0.01 { (dx, dy, d) = (cos(Double(i)), sin(Double(i)), 1) }
                    let overlap = diameter + gap - d
                    guard overlap > 0 else { continue }
                    let push = overlap / 2 / d
                    places[i].point.x -= dx * push; places[i].point.y -= dy * push
                    places[j].point.x += dx * push; places[j].point.y += dy * push
                }
                var dx = places[i].point.x - center.x, dy = places[i].point.y - center.y
                var d = (dx * dx + dy * dy).squareRoot()
                if d < 0.01 { (dx, dy, d) = (0, 1, 1) }
                let overlap = orbClearance + r - d
                if overlap > 0 {
                    places[i].point.x += dx / d * overlap; places[i].point.y += dy / d * overlap
                }
            }
            places.indices.forEach(clamp)
        }
        return places
    }
}

/// The shown positions, easing toward the targets (time constant `lag`) and never faster than
/// `maxSpeed`, kept between frames. Orbits alone move bubbles about 15 pt a second; the push-apart
/// can move a target much faster when crowded bubbles shuffle, and that's what looked like a jump.
/// A bubble that's new (or the first frame) starts at its target.
final class OrbitMotion {
    static let lag = 0.3
    static let maxSpeed = 90.0
    private var shown: [String: CGPoint] = [:]
    private var lastTime: Double?
    private var lastSize: CGSize?

    /// A new size (the first real layout, rotation) starts every bubble at its target: easing
    /// from the old layout crawled them out from the centre at launch.
    func follow(_ targets: [OrbitLayout.Place], ids: [String], at t: Double, size: CGSize = .zero,
                snap: Bool) -> [OrbitLayout.Place] {
        if size != lastSize { shown = [:]; lastSize = size }
        let dt = lastTime.map { min(max(t - $0, 0), 0.1) } ?? 0
        lastTime = t
        let k = snap ? 1 : 1 - exp(-dt / Self.lag)
        var next: [String: CGPoint] = [:]
        let places = zip(targets, ids).map { target, id -> OrbitLayout.Place in
            var place = target
            if let from = shown[id] {
                var dx = (target.point.x - from.x) * k, dy = (target.point.y - from.y) * k
                // Never faster than maxSpeed, however far the target moved.
                let step = (dx * dx + dy * dy).squareRoot(), limit = Self.maxSpeed * dt
                if !snap, step > limit, step > 0 { dx *= limit / step; dy *= limit / step }
                place.point = CGPoint(x: from.x + dx, y: from.y + dy)
            }
            next[id] = place.point
            return place
        }
        shown = next
        return places
    }
}

/// One bubble: the concept's picture in a circle, or its symbol while the picture is made.
struct MemoryBubble: View {
    static let diameter: Double = 64
    let concept: MemoryConcept
    let image: UIImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color(.secondarySystemBackground))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        // The pictures are drawn to fill a circle; a little zoom trims their edges.
                        .scaleEffect(1.08)
                        .transition(.opacity)
                } else {
                    Image(systemName: concept.symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            .animation(.easeInOut(duration: 0.4), value: image != nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(concept.label)
        .accessibilityHint("Asks \(Agent.name): \(concept.prompt)")
        .accessibilityIdentifier("memory-bubble")
    }
}
