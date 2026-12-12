import SwiftUI

/// The home screen between chats: the orb in the middle, and soap bubbles holding pictures of
/// things from Pixie's memory (`MemoryConceptStore`, `MemoryImages`) swirling slowly round it.
/// Fresher concepts sit nearer the orb and often mentioned ones are bigger (`BubbleSwirl.layout`).
/// Tapping a bubble opens where it came from (`MemoryDetailSheet`), with a button to ask Pixie.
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
    @State private var selected: MemoryConcept?
    /// Asked from the sheet: the call starts once the sheet has gone.
    @State private var asking: MemoryConcept?

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = timeline.date.timeIntervalSince(appeared)
                let shown = swirl.step(BubbleSwirl.layout(bubbles, now: timeline.date), to: t, in: proxy.size, frozen: reduceMotion)
                ZStack {
                    orb().zIndex(0)
                    ForEach(Array(zip(bubbles, shown)), id: \.0) { bubble, body in
                        let index = bubbles.firstIndex(of: bubble) ?? 0
                        let appear = reduceMotion ? 1 : min(1, max(0, (t - 0.15 - Double(index) * 0.07) / 0.6))
                        MemoryBubble(concept: bubble, image: images.image(for: bubble), diameter: body.radius * 2) { selected = bubble }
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
        .sheet(item: $selected, onDismiss: {
            if let concept = asking { asking = nil; start(concept) }
        }) { concept in
            MemoryDetailSheet(concept: concept, image: images.image(for: concept)) {
                asking = concept
                selected = nil
            }
        }
        #if DEBUG
        .task {
            // `-memory-detail <n>`: open bubble n's sheet, for screenshots.
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "-memory-detail"), i + 1 < args.count, let n = Int(args[i + 1]),
                  bubbles.indices.contains(n) else { return }
            try? await Task.sleep(for: .seconds(1))
            selected = bubbles[n]
        }
        #endif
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

    /// What a bubble needs from its concept: where it sits and how big it is.
    struct Spec: Equatable {
        var id: String
        /// 0 by the orb … 1 by the screen's edge.
        var ring: Double
        var radius: Double
    }

    static let minRadius = 22.0
    static let maxRadius = 38.0

    /// Fresher concepts sit nearer the orb; size grows with how often it came up and, less, how
    /// fresh it is. A little per-concept variety keeps equal concepts (the starters) from
    /// looking stamped out.
    static func layout(_ concepts: [MemoryConcept], now: Date) -> [Spec] {
        concepts.map { concept in
            let fresh = concept.freshness(now: now), weight = concept.weight
            let jitter = Double(hash(concept.label) % 1000) / 1000 - 0.5 // -0.5…0.5
            let ring = min(1, max(0, 0.08 + 0.84 * (1 - fresh) + jitter * 0.16))
            let size = min(1, max(0, 0.6 * weight + 0.4 * fresh + jitter * 0.2))
            return Spec(id: concept.label, ring: ring, radius: minRadius + (maxRadius - minRadius) * size)
        }
    }

    static func hash(_ id: String) -> UInt32 {
        id.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 }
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
    func step(_ specs: [Spec], to t: Double, in size: CGSize, frozen: Bool = false) -> [Body] {
        let ids = specs.map(\.id)
        if size != lastSize { bodies = [:]; lastSize = size }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let (ax, ay) = Self.axes(size)
        for (index, spec) in specs.enumerated() {
            if var body = bodies[spec.id] {
                // A refresh may make it fresher or heavier: it drifts to its new ring.
                body.ring = spec.ring
                body.radius = spec.radius
                bodies[spec.id] = body
                continue
            }
            let angle = Double(index) * 2.39996 // golden angle: spread evenly at any count
            let (rx, ry) = Self.ringRadii(spec.ring, ax: ax, ay: ay)
            bodies[spec.id] = Body(point: CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry),
                                   radius: spec.radius, ring: spec.ring, seed: Double(index))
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
/// being made). Kept clear and quiet: no tint or shadow, a hairline rim with a hint of
/// iridescence, and a soft reflection. A tinted film and a rainbow rim looked tacky (2026-12-12).
struct MemoryBubble: View {
    let concept: MemoryConcept
    let image: UIImage?
    var diameter: Double = 64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // Clear inside: only a faint brightening at the very edge, where a real film
                // catches the light.
                Circle().fill(RadialGradient(colors: [.clear, .white.opacity(0.09)],
                                             center: .center, startRadius: diameter * 0.40, endRadius: diameter / 2))
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: diameter * 0.72, height: diameter * 0.72)
                        .transition(.opacity)
                } else {
                    Image(systemName: concept.symbol)
                        .font(.system(size: diameter * 0.3, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                // The rim: a hairline, with only a hint of colour where the film thins.
                Circle().strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
                Circle().strokeBorder(
                    AngularGradient(colors: [.clear, .cyan, .clear, .pink, .clear, .yellow, .clear], center: .center),
                    lineWidth: 1)
                    .opacity(0.22)
                // A soft window reflection, up and left.
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: diameter * 0.38, height: diameter * 0.18)
                    .rotationEffect(.degrees(-30))
                    .offset(x: -diameter * 0.17, y: -diameter * 0.27)
                    .blendMode(.plusLighter)
            }
            .frame(width: diameter, height: diameter)
            .compositingGroup()
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.4), value: image != nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(concept.label)
        .accessibilityHint("Shows what \(Agent.name) remembers about it")
        .accessibilityIdentifier("memory-bubble")
    }
}

/// Where a bubble came from: its picture and name, when it last came up, the memory notes and
/// chats behind it (a chat opens its transcript), and a button to ask Pixie about it.
struct MemoryDetailSheet: View {
    let concept: MemoryConcept
    let image: UIImage?
    let ask: () -> Void
    @ObservedObject private var logs = ChatLogStore.shared
    @Environment(\.dismiss) private var dismiss

    private var memories: [MemoryConcept.Source] { (concept.sources ?? []).filter { $0.kind != .chat } }
    private var chats: [MemoryConcept.Source] { (concept.sources ?? []).filter { $0.kind == .chat } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        MemoryBubble(concept: concept, image: image, diameter: 112) {}
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        Text(concept.label).font(.title2.bold()).multilineTextAlignment(.center)
                        if let newest = concept.newest {
                            Text("Last came up \(newest.formatted(.relative(presentation: .named)))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !memories.isEmpty {
                    Section("Remembered") {
                        ForEach(memories, id: \.self) { source in
                            row(source.text, source.date, summary: source.kind == .summary)
                        }
                    }
                }
                if !chats.isEmpty {
                    Section("From your chats") {
                        ForEach(chats, id: \.self) { source in
                            if #available(iOS 18.0, *), let id = source.chat, let log = logs.logs.first(where: { $0.id == id }) {
                                NavigationLink {
                                    ChatLogTranscript(log: log, capture: logs.captureURL(for: log.id))
                                        .navigationTitle(log.title)
                                        .navigationBarTitleDisplayMode(.inline)
                                } label: { row("“\(source.text)”", source.date) }
                            } else {
                                row("“\(source.text)”", source.date)
                            }
                        }
                    }
                }
                if concept.sources?.isEmpty ?? true {
                    Section {
                        Text("Something to try. Your own topics appear here once \(Agent.name) remembers a few things.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("memory-detail-done")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: ask) {
                    Label("Ask \(Agent.name) about this", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .accessibilityHint(concept.prompt)
                .accessibilityIdentifier("memory-detail-ask")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(_ text: String, _ date: Date, summary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
            Text(summary ? "Summary up to \(date.formatted(date: .abbreviated, time: .omitted))"
                         : date.formatted(date: .abbreviated, time: .omitted))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
