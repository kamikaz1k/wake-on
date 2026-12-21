import SwiftUI

/// The home screen between chats: the orb in the middle of a quiet sky (`MemorySky`), and things
/// from Pixie's memory (`MemoryConceptStore`) circling it like planets in an orrery. With no
/// memories there's only the sky and the orb; they gather over time. Tapping one opens where it
/// came from (`MemoryDetailSheet`), with a button to ask Pixie.
///
/// The orbits lie on one plane, tilted towards you (`Orrery.elevationKey`, from edge-on to
/// seen from straight above) and turned on the screen (`Orrery.rollKey`); both can be set in
/// Settings. The two freshest memories circle on the inner ring, the next three on the second,
/// and any more are points of light in a belt of dust further out. Inner ones go round faster
/// (Kepler's third law), and they pass behind the orb and in front of it. Far ones are smaller,
/// softer and hazier; hairline orbits are fainter on the far side. After the design prototype
/// "Pixie home: directions", direction 1.
///
/// Motion stops with Reduce Motion and while the app isn't active. It runs at 30 frames a second.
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

    @AppStorage(Orrery.elevationKey) private var elevation = Orrery.defaultElevation
    @AppStorage(Orrery.rollKey) private var roll = Orrery.defaultRoll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var images = MemoryImages.shared
    @State private var orrery = Orrery()
    @State private var selected: MemoryConcept?
    /// Asked from the sheet: the call starts once the sheet has gone.
    @State private var asking: MemoryConcept?

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let ranked = Orrery.ranked(bubbles, now: timeline.date)
                let pictures = Dictionary(ranked.compactMap { c in images.image(for: c).map { (c.id, $0) } }) { a, _ in a }
                let places = orrery.step(ranked.map(\.label), to: t, frozen: reduceMotion,
                                         pictured: Set(ranked.filter { pictures[$0.id] != nil }.map(\.label)))
                let view = Orrery.Camera(size: proxy.size, elevation: elevation, roll: roll, t: reduceMotion ? 0 : t)
                let scene = Orrery.Scene(view: view, concepts: ranked, places: places, t: t)
                let style = Orrery.Style(night: colorScheme == .dark)
                ZStack {
                    // The air clears round the orb.
                    RadialGradient(stops: Self.clearing, center: .center, startRadius: 0, endRadius: 210)
                        .frame(width: 420, height: 420)
                        .allowsHitTesting(false)
                    Canvas { context, _ in scene.drawBehind(&context, style: style, pictures: pictures) }
                        .allowsHitTesting(false)
                    orb()
                    Canvas { context, _ in scene.drawInFront(&context, style: style, pictures: pictures) }
                        .allowsHitTesting(false)
                    ForEach(scene.targets, id: \.concept.id) { target in
                        Button { selected = target.concept } label: {
                            Color.clear.frame(width: target.size, height: target.size).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!enabled)
                        .position(target.point)
                        .accessibilityLabel(target.concept.label)
                        .accessibilityHint("Shows what \(Agent.name) remembers about it")
                        .accessibilityIdentifier("memory-bubble")
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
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

/// Where each memory is on its orbit, kept from frame to frame so nothing jumps: when a fresher
/// memory arrives and the others move out a ring, they glide there while carrying on round.
final class Orrery {
    /// Ring radii (points, at a 440-point-wide screen), and the inner ring's period in seconds.
    static let radii = [126.0, 196.0, 240.0]
    static let innerPeriod = 84.0
    static let orbRadius = 51.0
    /// Degrees: the plane leans back 32° from edge-on and turns 31° anticlockwise.
    static let defaultElevation = 32.0
    static let defaultRoll = -31.0
    static let elevationKey = "orbitElevation", rollKey = "orbitRoll"
    /// How many memories fit on the inner and second rings; the rest are lights in the belt.
    static let ringSizes = [2, 3]

    /// Seconds a new memory, or a picture that has just been made, takes to fade in: slow, like
    /// the sky. The memories already there when the screen opens come up in `openingFade`.
    static let fade = 4.0
    static let openingFade = 1.2

    struct Place: Equatable {
        var angle: Double
        var radius: Double
        var ring: Int
        /// When it started to appear, and how long that takes.
        var born: Double
        var fade: Double
        /// How much of its picture shows, 0…1. Pictures are made seconds after the memory
        /// arrives, so they fade in on their own (they used to pop in, 2026-12-18).
        var picture: Double
        /// How much it's a light in the belt, 0…1: cross-fades with the picture on changing rings.
        var light: Double

        func appear(at t: Double) -> Double { Orrery.ease((t - born) / fade) }
    }

    /// Starts and ends gently.
    static func ease(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        return u * u * (3 - 2 * u)
    }

    private(set) var places: [String: Place] = [:]
    private var lastTime: Double?

    /// Freshest first, then the most mentioned.
    static func ranked(_ concepts: [MemoryConcept], now: Date) -> [MemoryConcept] {
        concepts.enumerated().sorted { a, b in
            let (fa, fb) = (a.element.freshness(now: now), b.element.freshness(now: now))
            if abs(fa - fb) > 1e-9 { return fa > fb }
            if a.element.weight != b.element.weight { return a.element.weight > b.element.weight }
            return a.offset < b.offset
        }.map(\.element)
    }

    static func ring(rank: Int) -> Int { rank < ringSizes[0] ? 0 : rank < ringSizes[0] + ringSizes[1] ? 1 : 2 }

    static func period(_ radius: Double) -> Double { innerPeriod * pow(radius / radii[0], 1.5) }

    /// Places for `ids` (ranked) at time `t`, in the same order. `pictured`: those whose picture
    /// is ready. `frozen` (Reduce Motion): nothing moves, and everything shows at once, as no
    /// more frames come.
    func step(_ ids: [String], to t: Double, frozen: Bool = false, pictured: Set<String> = []) -> [Place] {
        let launching = lastTime == nil
        let dt = frozen ? 0 : min(max(t - (lastTime ?? t), 0), 0.1)
        defer { lastTime = t }
        let keep = Set(ids)
        places = places.filter { keep.contains($0.key) }
        let opening = places.isEmpty
        let belt = max(0, ids.count - Self.ringSizes[0] - Self.ringSizes[1])
        var newcomers = 0
        for (rank, id) in ids.enumerated() {
            let ring = Self.ring(rank: rank), target = Self.radii[ring]
            if var place = places[id] {
                place.radius += (target - place.radius) * (1 - exp(-dt / 1.2))
                place.angle += dt * 2 * .pi / Self.period(place.radius)
                place.ring = ring
                let change = frozen ? 1 : dt / Self.fade
                let picture = ring < 2 && pictured.contains(id) ? 1.0 : 0, light = ring == 2 ? 1.0 : 0
                place.picture += min(change, max(-change, picture - place.picture))
                place.light += min(change, max(-change, light - place.light))
                if frozen { place.born = -.infinity }
                places[id] = place
                continue
            }
            let angle: Double
            if opening {
                // Spread out as in the prototype, which was checked for collisions.
                let phase: Double = switch ring {
                case 0: [0, 0.46][rank]
                case 1: [0.08, 0.40, 0.74][rank - Self.ringSizes[0]]
                default: Double(rank - 5) / Double(max(belt, 1)) + 0.07 * sin(Double(rank) * 2.4)
                }
                angle = 2 * .pi * phase + [2.1, 4.0, 0.6][ring]
            } else {
                angle = Self.widestGap(places.values.filter { $0.ring == ring }.map(\.angle))
            }
            // Several new ones come up one after another.
            let delay = launching ? 0.2 + Double(rank) * 0.12 : Double(newcomers) * 0.6
            newcomers += 1
            places[id] = Place(angle: angle, radius: target, ring: ring, born: frozen ? -.infinity : t + delay,
                               fade: launching ? Self.openingFade : Self.fade,
                               picture: ring < 2 && pictured.contains(id) ? 1 : 0, light: ring == 2 ? 1 : 0)
        }
        return ids.compactMap { places[$0] }
    }

    /// The middle of the biggest gap between `angles`, so a newcomer doesn't land on anyone.
    static func widestGap(_ angles: [Double]) -> Double {
        let sorted = angles.map { a in a - 2 * .pi * (a / (2 * .pi)).rounded(.down) }.sorted()
        guard let first = sorted.first else { return 0.6 }
        var best = (gap: 2 * Double.pi - (sorted.last! - first), at: sorted.last! + (2 * .pi - (sorted.last! - first)) / 2)
        for (a, b) in zip(sorted, sorted.dropFirst()) where b - a > best.gap { best = (b - a, a + (b - a) / 2) }
        return best.at
    }

    /// How the plane is seen: a perspective camera 760 points away.
    struct Camera {
        var center: CGPoint
        /// Scale for screens narrower than 440 points.
        var scale: Double
        var elevation: Double
        var roll: Double
        static let camera = 760.0

        /// `elevation` and `roll` in degrees. The plane rocks ±1.4° every 47 s, except seen from
        /// straight above or edge-on.
        init(size: CGSize, elevation: Double, roll: Double, t: Double) {
            center = CGPoint(x: size.width / 2, y: size.height / 2)
            scale = min(1, max(0.8, size.width / 440))
            let base = min(90, max(0, elevation))
            let rock = 1.4 * sin(t * 2 * .pi / 47) * min(1, base / 10, (90 - base) / 10)
            self.elevation = (base + rock) * .pi / 180
            self.roll = roll * .pi / 180
        }

        /// A point on the plane at `radius` and `angle`: where it is on screen, how far behind the
        /// orb's centre (negative is nearer), and its perspective scale.
        func project(_ radius: Double, _ angle: Double) -> (point: CGPoint, z: Double, k: Double) {
            let x = radius * cos(angle), depth = radius * sin(angle)
            let y3 = -depth * sin(elevation), z3 = depth * cos(elevation), k = Self.camera / (Self.camera + z3)
            let px = x * k * scale, py = y3 * k * scale
            return (CGPoint(x: center.x + px * cos(roll) - py * sin(roll), y: center.y + px * sin(roll) + py * cos(roll)),
                    z3 * scale, k)
        }
    }

    /// Colours for the moonlit night and the afternoon.
    struct Style {
        var night: Bool
        var line: Color { night ? Color(red: 196 / 255, green: 212 / 255, blue: 1) : Color(red: 54 / 255, green: 88 / 255, blue: 166 / 255) }
        var light: Color { night ? Color(red: 214 / 255, green: 228 / 255, blue: 1) : .white }
        var shade: Color { night ? Color(red: 7 / 255, green: 12 / 255, blue: 38 / 255) : Color(red: 52 / 255, green: 78 / 255, blue: 146 / 255) }
        var haze: Color { night ? Color(red: 18 / 255, green: 32 / 255, blue: 72 / 255) : Color(red: 178 / 255, green: 199 / 255, blue: 228 / 255) }
        var lineAlpha: Double { night ? 1.25 : 1.9 }
    }

    /// One frame: every memory placed, ready to draw behind and in front of the orb.
    struct Scene {
        struct Body {
            var concept: MemoryConcept
            var place: Place
            var point: CGPoint
            var z: Double
            var k: Double
            /// 0 near side … 1 far side.
            var far: Double { min(1, max(0, z / (Orrery.radii[place.ring] * view.scale))) }
            /// The disc a point of it spreads into, in points: how far out of focus it is, through
            /// the storybook's lens focused on the orb. Nearer than the orb it stays sharp, to be read.
            var spread: Double { StoryLens.spread(at: max(1, 1 / k)) * 440 * view.scale }
            var size: Double
            var appear: Double
            var view: Camera
        }

        struct Target { var concept: MemoryConcept; var point: CGPoint; var size: Double }

        let view: Camera
        let bodies: [Body]
        let t: Double

        init(view: Camera, concepts: [MemoryConcept], places: [Place], t: Double) {
            self.view = view
            self.t = t
            bodies = zip(concepts, places).map { concept, place in
                let p = view.project(place.radius, place.angle)
                let size = (40 + 22 * concept.weight) * p.k * (place.ring == 1 ? 0.92 : 1) * view.scale
                return Body(concept: concept, place: place, point: p.point, z: p.z, k: p.k, size: size,
                            appear: place.appear(at: t), view: view)
            }.sorted { $0.z > $1.z }
        }

        /// Where to tap: pictures not hidden behind the orb, and the belt's lights.
        var targets: [Target] {
            bodies.compactMap { b in
                if b.appear < 0.5 { return nil }
                let hidden = b.z > 0 && hypot(b.point.x - view.center.x, b.point.y - view.center.y) < Orrery.orbRadius
                return hidden ? nil : Target(concept: b.concept, point: b.point, size: max(44, b.place.ring == 2 ? 30 : b.size))
            }
        }

        private var belt: Bool { bodies.contains { $0.place.ring == 2 } }

        func drawBehind(_ c: inout GraphicsContext, style: Style, pictures: [String: UIImage]) {
            drawPlane(&c, style: style)
            for body in bodies where body.z >= 0 { draw(body, in: &c, style: style, pictures: pictures) }
        }

        func drawInFront(_ c: inout GraphicsContext, style: Style, pictures: [String: UIImage]) {
            for body in bodies where body.z < 0 {
                var layer = c
                // Nearer than the orb's centre but not yet past its front surface: show only the
                // part beyond the limb, so it comes out from behind the edge rather than popping.
                if body.z > -Orrery.orbRadius {
                    let rc = (Orrery.orbRadius * Orrery.orbRadius - body.z * body.z).squareRoot()
                    var clip = Path(CGRect(x: -2000, y: -2000, width: 4000, height: 4000))
                    clip.addEllipse(in: CGRect(x: view.center.x - rc, y: view.center.y - rc, width: rc * 2, height: rc * 2))
                    layer.clip(to: clip, style: FillStyle(eoFill: true))
                }
                draw(body, in: &layer, style: style, pictures: pictures)
            }
        }

        /// The light the plane catches round the orb, the hairline orbits, and the belt's dust.
        private func drawPlane(_ c: inout GraphicsContext, style: Style) {
            var plane = c
            plane.translateBy(x: view.center.x, y: view.center.y)
            plane.rotate(by: .radians(view.roll))
            plane.scaleBy(x: 1, y: max(0.02, sin(view.elevation)))
            let reach = 250 * view.scale, a = style.night ? 0.075 : 0.20
            let glow = style.night ? Color(red: 130 / 255, green: 160 / 255, blue: 1) : .white
            plane.fill(Path(ellipseIn: CGRect(x: -reach, y: -reach, width: reach * 2, height: reach * 2)),
                       with: .radialGradient(Gradient(stops: [.init(color: glow.opacity(a), location: 0),
                                                              .init(color: glow.opacity(a * 0.38), location: 0.45),
                                                              .init(color: glow.opacity(0), location: 1)]),
                                             center: .zero, startRadius: Orrery.orbRadius * 0.8, endRadius: reach))
            // Each orbit in one stroke, fading from its near side to its far side.
            let far = view.project(1, .pi / 2).point, near = view.project(1, -.pi / 2).point
            for ring in 0..<(belt ? 3 : 2) {
                let r = Orrery.radii[ring], n = 96
                var path = Path()
                for j in 0...n {
                    let p = view.project(r, Double(j) / Double(n) * 2 * .pi).point
                    if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                let a = style.lineAlpha * (style.night ? 1.15 : 1) * (ring == 2 ? 0.7 : 1)
                let toFar = CGPoint(x: view.center.x + (far.x - view.center.x) * r, y: view.center.y + (far.y - view.center.y) * r)
                let toNear = CGPoint(x: view.center.x + (near.x - view.center.x) * r, y: view.center.y + (near.y - view.center.y) * r)
                c.stroke(path, with: .linearGradient(Gradient(colors: [style.line.opacity(0.17 * a), style.line.opacity(0.055 * a)]),
                                                     startPoint: toNear, endPoint: toFar), lineWidth: 0.75)
            }
            guard belt else { return }
            var dust = [Path](repeating: Path(), count: 4)
            for j in 0..<110 {
                let jd = Double(j)
                let r = Orrery.radii[2] + (Self.hash(jd) + Self.hash(jd + 500) - 1) * 17
                let angle = 2 * .pi * (Self.hash(jd * 1.7 + 3) + t / Orrery.period(r))
                let p = view.project(r, angle)
                let alpha = (0.10 + 0.34 * Self.hash(jd + 90)) * (1 + (0.55 - 1) * (sin(angle) + 1) / 2)
                let radius = (0.45 + 0.75 * Self.hash(jd + 7)) * p.k
                dust[min(3, Int(alpha / 0.11))].addEllipse(in: CGRect(x: p.point.x - radius, y: p.point.y - radius, width: radius * 2, height: radius * 2))
            }
            for (level, path) in dust.enumerated() {
                let alpha = 0.055 + 0.11 * Double(level)
                c.fill(path, with: .color(style.night ? Color(red: 200 / 255, green: 214 / 255, blue: 1).opacity(alpha) : .white.opacity(min(1, alpha * 1.9))))
            }
        }

        static func hash(_ n: Double) -> Double { let s = sin(n * 127.1 + 311.7) * 43758.5453; return s - s.rounded(.down) }

        private func draw(_ body: Body, in c: inout GraphicsContext, style: Style, pictures: [String: UIImage]) {
            let light = Orrery.ease(body.place.light)
            if light > 0 {
                c.opacity = body.appear * light
                glint(at: body.point, radius: (1.5 + 1.3 * body.concept.weight) * body.k, alpha: 0.95 + (0.62 - 0.95) * body.far, in: &c, style: style)
            }
            guard light < 1 else { return }
            c.opacity = body.appear * (1 - light)
            // A trail: the stretch of orbit it has just travelled, fading in towards it.
            let n = 16, length = 0.95
            var trail = Path()
            for j in 0...n {
                let p = view.project(body.place.radius, body.place.angle - length * (1 - Double(j) / Double(n))).point
                if j == 0 { trail.move(to: p) } else { trail.addLine(to: p) }
            }
            let tail = view.project(body.place.radius, body.place.angle - length).point
            let a = (style.night ? 0.72 : 1) * 0.5 * style.lineAlpha
            c.stroke(trail, with: .linearGradient(Gradient(stops: [.init(color: style.line.opacity(0), location: 0),
                                                                   .init(color: style.line.opacity(0.33 * a), location: 0.5),
                                                                   .init(color: style.line.opacity(a), location: 1)]),
                                                  startPoint: tail, endPoint: body.point), lineWidth: 1)
            guard let image = pictures[body.concept.id], body.place.picture > 0 else { return }
            c.opacity = body.appear * Orrery.ease(body.place.picture)
            picture(image, at: body.point, size: body.size, far: body.far, spread: body.spread,
                    lit: 0.62 + 0.38 * min(1, max(0, 0.5 + body.z / 120)), in: &c, style: style)
        }

        /// A porcelain picture lit by the orb: bright on the side facing it, shaded away from it,
        /// softer and hazier the further back it is, over a soft shadow (or caught light at night).
        private func picture(_ image: UIImage, at p: CGPoint, size: Double, far: Double, spread: Double, lit: Double,
                             in c: inout GraphicsContext, style: Style) {
            var lx = view.center.x - p.x, ly = view.center.y - p.y
            let l = max(hypot(lx, ly), 1); lx /= l; ly /= l
            let gr = size * 0.62
            let g = CGPoint(x: p.x - (style.night ? 0 : lx * size * 0.1), y: p.y - (style.night ? 0 : ly * size * 0.1 - size * 0.1))
            let ground = style.night ? Color(red: 120 / 255, green: 150 / 255, blue: 1) : Color(red: 48 / 255, green: 78 / 255, blue: 150 / 255)
            let stops: [Gradient.Stop] = style.night
                ? [.init(color: ground.opacity(0.09 * (0.5 + 0.5 * lit)), location: 0), .init(color: ground.opacity(0), location: 1)]
                : [.init(color: ground.opacity(0.17), location: 0), .init(color: ground.opacity(0.07), location: 0.55), .init(color: ground.opacity(0), location: 1)]
            c.fill(Path(ellipseIn: CGRect(x: g.x - gr, y: g.y - gr, width: gr * 2, height: gr * 2)),
                   with: .radialGradient(Gradient(stops: stops), center: g, startRadius: 0, endRadius: gr))
            let rect = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
            let shadeA = (style.night ? 0.5 : 0.2) + (1 - lit) * (style.night ? 0.3 : 0.16), lightA = (style.night ? 0.16 : 0.10) + (1 - lit) * 0.3
            let gradient = Gradient(stops: [
                .init(color: style.light.opacity(lightA), location: 0),
                .init(color: style.light.opacity(0), location: 0.34 + (0.16 - 0.34) * (1 - lit)),
                .init(color: style.shade.opacity(0), location: 0.46 + (0.22 - 0.46) * (1 - lit)),
                .init(color: style.shade.opacity(shadeA), location: 1),
            ])
            let r = size / 2
            c.drawLayer { layer in
                // As a lens blurs, not a bell curve: that only looked muddy (2026-12-21).
                if spread > 0 {
                    layer.addFilter(.layerShader(ShaderLibrary.lensBlur(.float(spread)), maxSampleOffset: CGSize(width: spread, height: spread)))
                }
                layer.draw(Image(uiImage: image), in: rect)
                layer.blendMode = .sourceAtop
                layer.fill(Path(rect), with: .linearGradient(gradient, startPoint: CGPoint(x: p.x + lx * r, y: p.y + ly * r),
                                                             endPoint: CGPoint(x: p.x - lx * r, y: p.y - ly * r)))
                let haze = (style.night ? 0.2 : 0.26) * far
                if haze > 0.01 { layer.fill(Path(rect), with: .color(style.haze.opacity(haze))) }
            }
        }

        /// A point of light at night; a small porcelain bead by day.
        private func glint(at p: CGPoint, radius: Double, alpha: Double, in c: inout GraphicsContext, style: Style) {
            if style.night {
                let R = radius * 5.5
                var light = c
                light.blendMode = .plusLighter
                light.fill(Path(ellipseIn: CGRect(x: p.x - R, y: p.y - R, width: R * 2, height: R * 2)), with: .radialGradient(Gradient(stops: [
                    .init(color: Color(red: 226 / 255, green: 236 / 255, blue: 1).opacity(0.95 * alpha), location: 0),
                    .init(color: Color(red: 170 / 255, green: 196 / 255, blue: 1).opacity(0.34 * alpha), location: 0.16),
                    .init(color: Color(red: 120 / 255, green: 150 / 255, blue: 1).opacity(0.07 * alpha), location: 0.5),
                    .init(color: Color(red: 120 / 255, green: 150 / 255, blue: 1).opacity(0), location: 1),
                ]), center: p, startRadius: 0, endRadius: R))
            } else {
                let r = radius * 1.45, R = r * 3.4, s = CGPoint(x: p.x, y: p.y + r * 0.9)
                let shadow = Color(red: 44 / 255, green: 74 / 255, blue: 150 / 255)
                c.fill(Path(ellipseIn: CGRect(x: s.x - R, y: s.y - R, width: R * 2, height: R * 2)), with: .radialGradient(Gradient(stops: [
                    .init(color: shadow.opacity(0.26 * alpha), location: 0), .init(color: shadow.opacity(0), location: 1),
                ]), center: s, startRadius: r * 0.5, endRadius: R))
                let b = r * 1.25
                c.fill(Path(ellipseIn: CGRect(x: p.x - b, y: p.y - b, width: b * 2, height: b * 2)), with: .radialGradient(Gradient(stops: [
                    .init(color: .white.opacity(alpha), location: 0),
                    .init(color: Color(red: 244 / 255, green: 240 / 255, blue: 236 / 255).opacity(alpha), location: 0.7),
                    .init(color: Color(red: 206 / 255, green: 196 / 255, blue: 204 / 255).opacity(alpha), location: 1),
                ]), center: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.4), startRadius: 0, endRadius: b))
            }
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
                        if let image {
                            Image(uiImage: image)
                                .resizable().scaledToFit()
                                .frame(width: 72, height: 72)
                                .padding(.vertical, 8)
                                .accessibilityHidden(true)
                        }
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
                // Quiet: the sheet is for reading, the call is an aside.
                Button(action: ask) {
                    Text("Ask \(Agent.name)").frame(maxWidth: .infinity)
                }
                .quietAction()
                .buttonBorderShape(.capsule)
                .controlSize(.large)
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

private extension View {
    /// Glass where iOS has it, so the notes scrolling under it stay legible; a tinted button before.
    @ViewBuilder func quietAction() -> some View {
        if #available(iOS 26.0, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }
}

/// Tilt and turn for the orbits, in a short sheet over the home screen so the orrery moves as
/// the sliders do. Opened from Settings › Home screen.
struct OrbitTuner: View {
    @AppStorage(Orrery.elevationKey) private var elevation = Orrery.defaultElevation
    @AppStorage(Orrery.rollKey) private var roll = Orrery.defaultRoll
    @Environment(\.dismiss) private var dismiss

    private var isDefault: Bool { elevation == Orrery.defaultElevation && roll == Orrery.defaultRoll }

    var body: some View {
        NavigationStack {
            Form {
                OrbitSlider(title: "Tilt", value: $elevation, range: 0...90, id: "orbit-tuner-tilt")
                OrbitSlider(title: "Turn", value: $roll, range: -45...45, id: "orbit-tuner-turn")
            }
            .navigationTitle("Orbits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            elevation = Orrery.defaultElevation
                            roll = Orrery.defaultRoll
                        }
                    }
                    .disabled(isDefault)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("orbit-tuner-done")
                }
            }
        }
        .presentationDetents([.height(250)])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(250)))
        .presentationDragIndicator(.visible)
    }
}

/// One labelled slider, in degrees.
struct OrbitSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: "\(Int(value.rounded()))°")
            Slider(value: $value, in: range, step: 1)
                .accessibilityLabel("Orbit \(title.lowercased())")
                .accessibilityIdentifier(id)
        }
    }
}
