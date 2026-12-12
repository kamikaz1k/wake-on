import SwiftUI

/// The home screen between chats: the orb in the middle, and soap bubbles holding pictures of
/// things from Pixie's memory (`MemoryConceptStore`, `MemoryImages`) swirling slowly round it.
/// Tapping a bubble starts a chat about it.
///
/// The motion is a small simulation (`BubbleSwirl`): every bubble is drawn toward its own ring
/// round the orb and nudged along it, so they swirl the same way, and they push each other, the
/// orb and the screen's edges away softly. Soft pushes let bubbles brush past one another and
/// the orb's rim instead of bouncing, and velocities change gradually, so nothing jumps.
///
/// Motion stops with Reduce Motion and while the app isn't active. It runs at 30 frames a
/// second: the swirl is slow, and the orb next to it already costs a share of the CPU.
struct MemoryOrbit<Orb: View>: View {
    let bubbles: [MemoryConcept]
    var enabled = true
    let start: (MemoryConcept) -> Void
    @ViewBuilder let orb: () -> Orb

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var images = MemoryImages.shared
    @State private var appeared = Date()
    @State private var swirl = BubbleSwirl()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = timeline.date.timeIntervalSince(appeared)
                let shown = swirl.step(ids: bubbles.map(\.label), to: t, in: proxy.size, frozen: reduceMotion)
                ZStack {
                    orb().zIndex(0)
                    ForEach(Array(zip(bubbles, shown)), id: \.0) { bubble, body in
                        let index = bubbles.firstIndex(of: bubble) ?? 0
                        let appear = reduceMotion ? 1 : min(1, max(0, (t - 0.15 - Double(index) * 0.07) / 0.6))
                        MemoryBubble(concept: bubble, image: images.image(for: bubble), diameter: body.radius * 2) { start(bubble) }
                            .disabled(!enabled)
                            .scaleEffect(0.6 + 0.4 * appear)
                            .opacity(appear)
                            .position(body.point)
                            .zIndex(1)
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

/// The swirl: bubbles with positions and velocities, stepped at up to 60 Hz.
final class BubbleSwirl {
    struct Body: Equatable {
        var point: CGPoint
        var velocity: CGVector = .zero
        var radius: Double
        /// Where on the way out it likes to sit: 0 by the orb, 1 by the screen's edge.
        var ring: Double
        var seed: Double
    }

    /// The orb's radius, and how far a bubble may reach over its rim before the push gets firm.
    static let orbRadius = 76.0
    static let orbOverlap = 8.0
    static let margin = 4.0
    /// Speed along the swirl (points per second), how quickly bubbles take it up, and how hard
    /// they're drawn to their ring.
    static let swirlSpeed = 16.0
    static let swirlPull = 0.8
    static let ringPull = 1.1
    static let damping = 0.9
    /// Push strength per point of overlap (points per second squared).
    static let push = 36.0
    static let maxSpeed = 70.0

    private(set) var bodies: [String: Body] = [:]
    private var lastTime: Double?
    private var lastSize: CGSize?

    static func radius(_ id: String) -> Double {
        // Sizes vary a little per concept, the same every launch.
        let h = id.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
        return 27 + Double(h % 9)
    }

    /// Ellipse half-axes the rings sit on: as wide as the screen allows, a little taller.
    static func axes(_ size: CGSize) -> (Double, Double) {
        let ax = max(orbRadius + 40, size.width / 2 - 40)
        return (ax, min(max(size.height / 2 - 40, ax), ax * 1.6))
    }

    static func ringRadii(_ ring: Double, ax: Double, ay: Double) -> (Double, Double) {
        let inner = orbRadius + 34
        return (inner + (ax - inner) * ring, inner + (ay - inner) * ring)
    }

    /// The bubbles' places at time `t`, in `ids` order. New bubbles (and every bubble after a
    /// size change) start spread round their rings, still.
    func step(ids: [String], to t: Double, in size: CGSize, frozen: Bool = false) -> [Body] {
        if size != lastSize { bodies = [:]; lastSize = size }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let (ax, ay) = Self.axes(size)
        for (index, id) in ids.enumerated() where bodies[id] == nil {
            let ring = [0.2, 0.75, 0.45][index % 3] + Double(index / 3) * 0.04
            let angle = Double(index) * 2.39996 // golden angle: spread evenly at any count
            let (rx, ry) = Self.ringRadii(ring, ax: ax, ay: ay)
            bodies[id] = Body(point: CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry),
                              radius: Self.radius(id), ring: ring, seed: Double(index))
        }
        let keep = Set(ids)
        bodies = bodies.filter { keep.contains($0.key) }
        defer { lastTime = t }
        if !frozen, let last = lastTime, size.width > 0 {
            var remaining = min(max(t - last, 0), 0.1)
            while remaining > 0 {
                let dt = min(remaining, 1.0 / 60)
                advance(ids: ids, dt: dt, t: t, center: center, size: size, ax: ax, ay: ay)
                remaining -= dt
            }
        }
        return ids.compactMap { bodies[$0] }
    }

    private func advance(ids: [String], dt: Double, t: Double, center: CGPoint, size: CGSize, ax: Double, ay: Double) {
        let list = ids.compactMap { id in bodies[id].map { (id, $0) } }
        var forces = [CGVector](repeating: .zero, count: list.count)
        for (k, (_, b)) in list.enumerated() {
            var fx = 0.0, fy = 0.0
            let dx = b.point.x - center.x, dy = b.point.y - center.y
            let d = max((dx * dx + dy * dy).squareRoot(), 0.01)
            let ux = dx / d, uy = dy / d
            // Its ring breathes a little, so the swirl never settles into a still pattern.
            let ring = min(1, max(0, b.ring + 0.08 * sin(t * 0.21 + b.seed * 1.3)))
            let (rx, ry) = Self.ringRadii(ring, ax: ax, ay: ay)
            let ringRadius = 1 / ((ux / rx) * (ux / rx) + (uy / ry) * (uy / ry)).squareRoot()
            fx += ux * (ringRadius - d) * Self.ringPull
            fy += uy * (ringRadius - d) * Self.ringPull
            // Along the swirl (clockwise on screen), a little slower further out.
            let speed = Self.swirlSpeed * (0.8 + 0.4 * (1 - ring))
            let along = b.velocity.dx * -uy + b.velocity.dy * ux
            fx += -uy * (speed - along) * Self.swirlPull
            fy += ux * (speed - along) * Self.swirlPull
            // The orb: a soft push once a bubble reaches past its allowed overlap.
            let orbDepth = Self.orbRadius + b.radius - Self.orbOverlap - d
            if orbDepth > 0 { fx += ux * orbDepth * Self.push; fy += uy * orbDepth * Self.push }
            // The screen's edges.
            let r = b.radius + Self.margin
            if b.point.x < r { fx += (r - b.point.x) * Self.push }
            if b.point.x > size.width - r { fx -= (b.point.x - size.width + r) * Self.push }
            if b.point.y < r { fy += (r - b.point.y) * Self.push }
            if b.point.y > size.height - r { fy -= (b.point.y - size.height + r) * Self.push }
            forces[k] = CGVector(dx: fx, dy: fy)
        }
        // Each other: soft, so passing bubbles brush rather than bounce.
        for i in list.indices {
            for j in list.indices where j > i {
                let (a, b) = (list[i].1, list[j].1)
                var dx = b.point.x - a.point.x, dy = b.point.y - a.point.y
                var d = (dx * dx + dy * dy).squareRoot()
                if d < 0.01 { (dx, dy, d) = (cos(a.seed), sin(a.seed), 1) }
                let depth = a.radius + b.radius + 4 - d
                guard depth > 0 else { continue }
                let f = depth * Self.push * 0.5 / d
                forces[i].dx -= dx * f; forces[i].dy -= dy * f
                forces[j].dx += dx * f; forces[j].dy += dy * f
            }
        }
        for (k, (id, var b)) in list.enumerated() {
            let f = forces[k]
            b.velocity.dx += (f.dx - b.velocity.dx * Self.damping) * dt
            b.velocity.dy += (f.dy - b.velocity.dy * Self.damping) * dt
            let v = (b.velocity.dx * b.velocity.dx + b.velocity.dy * b.velocity.dy).squareRoot()
            if v > Self.maxSpeed { b.velocity.dx *= Self.maxSpeed / v; b.velocity.dy *= Self.maxSpeed / v }
            b.point.x += b.velocity.dx * dt
            b.point.y += b.velocity.dy * dt
            bodies[id] = b
        }
    }
}

/// One soap bubble with the concept's picture floating inside (its symbol while the picture is
/// being made): a faint film, an iridescent rim, a bright window highlight and a small glint.
struct MemoryBubble: View {
    let concept: MemoryConcept
    let image: UIImage?
    var diameter: Double = 64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // The film: almost clear, a touch brighter toward the rim.
                Circle().fill(RadialGradient(colors: [.white.opacity(0.04), .white.opacity(0.10), .white.opacity(0.32)],
                                             center: .center, startRadius: 0, endRadius: diameter / 2))
                Circle().fill(RadialGradient(colors: [.clear, .cyan.opacity(0.10), .purple.opacity(0.14)],
                                             center: UnitPoint(x: 0.35, y: 0.3), startRadius: diameter * 0.2,
                                             endRadius: diameter * 0.55))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: diameter * 0.8, height: diameter * 0.8)
                        .transition(.opacity)
                } else {
                    Image(systemName: concept.symbol)
                        .font(.system(size: diameter * 0.32, weight: .semibold))
                        .foregroundStyle(.tint)
                }
                // The rim: a thin film of colour that shifts round the bubble.
                Circle().strokeBorder(
                    AngularGradient(colors: [.cyan, .blue, .purple, .pink, .orange, .yellow, .mint, .cyan], center: .center),
                    lineWidth: 1.6)
                    .opacity(0.55)
                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.6)
                // The window highlight up and left, and a small glint low on the right.
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: diameter * 0.46, height: diameter * 0.24)
                    .rotationEffect(.degrees(-28))
                    .offset(x: -diameter * 0.15, y: -diameter * 0.25)
                Circle()
                    .fill(.white.opacity(0.6))
                    .frame(width: diameter * 0.09, height: diameter * 0.09)
                    .offset(x: diameter * 0.26, y: diameter * 0.24)
            }
            .frame(width: diameter, height: diameter)
            .compositingGroup()
            .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.4), value: image != nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(concept.label)
        .accessibilityHint("Asks \(Agent.name): \(concept.prompt)")
        .accessibilityIdentifier("memory-bubble")
    }
}
