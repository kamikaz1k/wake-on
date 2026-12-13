import SwiftUI

/// The home screen between chats: the orb in the middle of a quiet sky (`MemorySky`), and things
/// from Pixie's memory (`MemoryConceptStore`) resting in small clouds (`MemoryNest`) that swirl
/// slowly round it. With no memories there's only the sky and the orb; they gather over time.
/// Fresher concepts sit nearer the orb, older ones further out and fainter, and often mentioned
/// ones are bigger (`BubbleSwirl.layout`). Tapping one opens where it came from
/// (`MemoryDetailSheet`), with a button to ask Pixie.
///
/// The motion is a small simulation (`BubbleSwirl`): every cloud is drawn toward its own ring
/// round the orb and nudged along it, so they swirl the same way, and they push each other, the
/// orb and the screen's edges away softly. The nudge breathes like wind, lulling and gathering.
///
/// Motion stops with Reduce Motion and while the app isn't active. It runs at 30 frames a
/// second: the swirl is slow, and the orb next to it already costs a share of the CPU.
struct MemoryOrbit<Orb: View>: View {
    let bubbles: [MemoryConcept]
    var enabled = true
    let start: (MemoryConcept) -> Void
    @ViewBuilder let orb: () -> Orb

    /// A bell curve: a two-colour gradient showed its edge.
    private static var clearing: [Gradient.Stop] {
        (0...10).map { i in
            let r = Double(i) / 10
            return .init(color: MemorySky.clearing.opacity(0.6 * (exp(-r * r * 4.5) - exp(-4.5))), location: r)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var images = MemoryImages.shared
    @State private var swirl = BubbleSwirl()
    @State private var selected: MemoryConcept?
    /// Asked from the sheet: the call starts once the sheet has gone.
    @State private var asking: MemoryConcept?

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let shown = swirl.step(BubbleSwirl.layout(bubbles, now: timeline.date), to: t, in: proxy.size, frozen: reduceMotion)
                ZStack {
                    // The air clears round the orb.
                    RadialGradient(stops: Self.clearing, center: .center, startRadius: 0, endRadius: 210)
                        .frame(width: 420, height: 420)
                        .allowsHitTesting(false)
                    orb()
                    ForEach(Array(zip(bubbles, shown)), id: \.0.id) { bubble, body in
                        MemoryNest(concept: bubble, image: images.image(for: bubble), diameter: body.radius * 2,
                                   age: body.ring, arrived: reduceMotion ? .infinity : t - body.born,
                                   time: reduceMotion ? 0 : t) { selected = bubble }
                            .disabled(!enabled)
                            .position(body.point)
                            .transition(.opacity)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .animation(.easeInOut(duration: 1.6), value: bubbles.map(\.id))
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
        /// When it starts to appear.
        var born = 0.0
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
    /// fresh it is. A little per-concept variety keeps equal concepts from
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
                                   radius: spec.radius, ring: spec.ring, seed: Double(index),
                                   born: t + 0.2 + Double(index) * 0.09)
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

    /// The wind doesn't blow evenly: it lulls, gathers, lets go in two surges and lingers, about
    /// every 17 s (the render portfolio's house look). Multiplies the push along the swirl.
    static func breath(_ t: Double) -> Double {
        let keys: [(at: Double, value: Double)] = [(0, 0.6), (5, 0.6), (7.5, 1.4), (9.5, 1.0), (11, 1.3), (14, 0.9), (17, 0.6)]
        let p = t - (t / 17).rounded(.down) * 17
        let next = keys.firstIndex { $0.at > p } ?? keys.count - 1
        let (a, b) = (keys[next - 1], keys[next])
        let u = (p - a.at) / (b.at - a.at)
        return a.value + (b.value - a.value) * u * u * (3 - 2 * u)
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
            let speed = Self.swirlSpeed * (0.8 + 0.4 * (1 - ring)) * Self.breath(t)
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

/// One memory: its picture resting in a small cloud, with a wisp drifting in front so it sits in
/// the cloud rather than on it. The cloud gathers first and the picture rises into it; until the
/// picture is made there's only the cloud. Older memories are fainter, sunk into the sky.
struct MemoryNest: View {
    let concept: MemoryConcept
    let image: UIImage?
    var diameter: Double = 64
    /// 0 fresh … 1 old.
    var age = 0.0
    /// Seconds since it started to appear.
    var arrived = Double.infinity
    var time = 0.0
    let action: () -> Void

    static let clouds = 6, wisps = 3

    private static func ease(_ x: Double) -> Double { let u = 1 - min(1, max(0, x)); return 1 - u * u * u }

    var body: some View {
        let seed = Int(BubbleSwirl.hash(concept.label) % 997), phase = Double(seed)
        let cloud = Self.ease(arrived / 1.4), picture = Self.ease((arrived - 0.7) / 0.9), wisp = Self.ease((arrived - 1.1) / 0.8)
        Button(action: action) {
            ZStack {
                Image("MemoryCloud\(seed % Self.clouds)")
                    .resizable().scaledToFit()
                    .frame(width: diameter * 3.1)
                    .offset(y: diameter * 0.02)
                    .scaleEffect(0.7 + 0.3 * cloud)
                    .opacity(cloud)
                if let image {
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .frame(width: diameter * 0.86, height: diameter * 0.86)
                        // The pictures are lit by the afternoon sun; at night they're moonlit.
                        .colorMultiply(MemorySky.pictureLight)
                        .offset(y: -diameter * 0.10 + 10 * (1 - picture))
                        .opacity(picture)
                        .transition(.opacity)
                }
                Image("MemoryWisp\(seed % Self.wisps)")
                    .resizable().scaledToFit()
                    .frame(width: diameter * 2.7)
                    .offset(x: 2 * sin(time * 2 * .pi / 11 + phase), y: diameter * 0.27)
                    .opacity(wisp)
            }
            .offset(y: 2 * sin(time * 2 * .pi / 7 + phase))
            .opacity(1 - 0.4 * age)
            .frame(width: max(44, diameter), height: max(44, diameter))
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.9), value: image != nil)
        }
        .buttonStyle(NestPress())
        .accessibilityLabel(concept.label)
        .accessibilityHint("Shows what \(Agent.name) remembers about it")
        .accessibilityIdentifier("memory-bubble")
    }

    private struct NestPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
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
                    VStack(spacing: 4) {
                        MemoryNest(concept: concept, image: image, diameter: 72) {}
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        Text(concept.label).font(.title2.bold()).multilineTextAlignment(.center)
                        if let newest = concept.newest {
                            Text("Last came up \(newest.formatted(.relative(presentation: .named)))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
                    .listRowBackground(MemorySky.gradient)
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
            }
            .contentMargins(.top, 4, for: .scrollContent)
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
