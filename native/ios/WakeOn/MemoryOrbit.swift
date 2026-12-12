import SwiftUI

/// The home screen between chats: the orb in the middle, and bubbles of things from Pixie's
/// memory (`MemoryConceptStore`) circling it on three tilted orbits. Bubbles on the far side of
/// an orbit are smaller, dimmer and pass behind the orb, so the rings read as 3D. Each bubble
/// also bobs a little. Tapping a bubble starts a chat about it; tapping the orb starts one.
///
/// Motion stops with Reduce Motion (the bubbles stay where they are) and while the app isn't
/// active. It runs at 30 frames a second: the orbits are slow, and the orb next to it already
/// costs a share of the CPU.
struct MemoryOrbit<Orb: View>: View {
    let bubbles: [MemoryConcept]
    var enabled = true
    var tint: Color = .accentColor
    let start: (MemoryConcept) -> Void
    @ViewBuilder let orb: () -> Orb

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var appeared = Date()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = reduceMotion ? 8 : timeline.date.timeIntervalSince(appeared)
                ZStack {
                    orb().zIndex(0)
                    let places = Self.places(bubbles.map { MemoryBubble.estimatedWidth($0.label) },
                                             at: t, in: proxy.size)
                    ForEach(Array(bubbles.enumerated()), id: \.element) { index, bubble in
                        let place = places[index]
                        let shown = reduceMotion ? 1 : min(1, max(0, (t - 0.15 - Double(index) * 0.07) / 0.6))
                        MemoryBubble(concept: bubble, tint: tint) { start(bubble) }
                            .disabled(!enabled)
                            .scaleEffect(place.scale * (0.6 + 0.4 * shown))
                            .opacity(place.opacity * shown)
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

    struct Place: Equatable {
        var point: CGPoint
        /// -1 far side … 1 near side.
        var depth: Double
        var scale: Double
        var opacity: Double
    }

    /// Ring sizes as fractions of the free room, tilts and periods (seconds per lap; negative
    /// laps go the other way).
    static var rings: [(rx: Double, ry: Double, tilt: Double, period: Double)] {
        [(0.62, 0.30, -0.20, 70), (0.92, 0.62, 0.16, -95), (0.80, 0.95, 0.42, 120)]
    }

    /// Where bubble `index` of `count` is at time `t`: its ring is index mod 3, spread evenly
    /// round the ring, and kept on screen by its estimated width.
    static func place(_ index: Int, of count: Int, at t: Double, in size: CGSize, width: Double) -> Place {
        let ring = rings[index % rings.count]
        let onRing = max(1, (count - index % rings.count + rings.count - 1) / rings.count)
        let slot = Double(index / rings.count)
        let angle = 2 * .pi * (slot / Double(onRing) + Double(index % rings.count) * 0.13 + t / ring.period)
        let halfW = size.width / 2, halfH = size.height / 2
        let x0 = cos(angle) * ring.rx * (halfW - 24), y0 = sin(angle) * ring.ry * (halfH - 30)
        let x = x0 * cos(ring.tilt) - y0 * sin(ring.tilt) * 0.5
        let y = x0 * sin(ring.tilt) + y0 * cos(ring.tilt) + sin(t * 0.8 + Double(index) * 1.7) * 5
        let depth = sin(angle)
        let margin = width / 2 + 10
        let px = min(max(halfW + x, margin), size.width - margin)
        let py = min(max(halfH + y, 28), size.height - 28)
        let near = (depth + 1) / 2
        return Place(point: CGPoint(x: px, y: py), depth: depth, scale: 0.8 + 0.2 * near, opacity: 0.5 + 0.5 * near)
    }
}

extension MemoryOrbit {
    static var bubbleHeight: Double { 34 }
    static var orbClearance: Double { 92 }

    /// Every bubble's place, pushed apart where two would overlap and out of the orb, so labels
    /// stay readable as orbits cross. Twelve relaxation passes (cheap: 12 bubbles); the push is continuous, so
    /// bubbles slide round each other rather than jump.
    static func places(_ widths: [Double], at t: Double, in size: CGSize) -> [Place] {
        var places = widths.indices.map { place($0, of: widths.count, at: t, in: size, width: widths[$0]) }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        func clamp(_ i: Int) {
            let margin = widths[i] / 2 + 10
            places[i].point.x = min(max(places[i].point.x, margin), size.width - margin)
            places[i].point.y = min(max(places[i].point.y, 28), size.height - 28)
        }
        for _ in 0..<12 {
            for i in places.indices {
                for j in places.indices where j > i {
                    let dx = places[j].point.x - places[i].point.x, dy = places[j].point.y - places[i].point.y
                    let ox = (widths[i] + widths[j]) / 2 + 10 - abs(dx), oy = bubbleHeight + 8 - abs(dy)
                    guard ox > 0, oy > 0 else { continue }
                    if oy < ox {
                        let push = oy / 2 * (dy >= 0 ? 1 : -1)
                        places[i].point.y -= push; places[j].point.y += push
                    } else {
                        let push = ox / 2 * (dx >= 0 ? 1 : -1)
                        places[i].point.x -= push; places[j].point.x += push
                    }
                }
                // Out of the orb: straight up or down, whichever is nearer.
                let dx = places[i].point.x - center.x, dy = places[i].point.y - center.y
                let ox = widths[i] / 2 + orbClearance - abs(dx), oy = bubbleHeight / 2 + orbClearance - abs(dy)
                if ox > 0, oy > 0 { places[i].point.y += oy * (dy >= 0 ? 1 : -1) }
            }
            places.indices.forEach(clamp)
        }
        return places
    }
}

/// One bubble: a symbol in a tinted circle and a short label, in a capsule.
struct MemoryBubble: View {
    let concept: MemoryConcept
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Group {
                    if let brand = concept.brandIcon {
                        Image(brand).resizable().scaledToFit().frame(width: 14, height: 14)
                    } else {
                        Image(systemName: concept.symbol).font(.caption.weight(.semibold)).foregroundStyle(tint)
                    }
                }
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14), in: Circle())
                Text(concept.label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 4).padding(.trailing, 10).padding(.vertical, 4)
            .background(Color(.secondarySystemBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(concept.label)
        .accessibilityHint("Asks \(Agent.name): \(concept.prompt)")
        .accessibilityIdentifier("memory-bubble")
    }

    /// About how wide it lays out, to keep it on screen without measuring every frame.
    static func estimatedWidth(_ label: String) -> Double { 42 + Double(label.count) * 7.4 }
}
