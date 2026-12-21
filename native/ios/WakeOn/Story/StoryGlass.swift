import SwiftUI

/// What the book's controls are made of: clear panels that take on the scene behind them, warmed a
/// little, with frost in the drawer's top corners. Liquid Glass from iOS 26; frosted before that.
enum StoryGlass {
    static let warm = Color(red: 0.165, green: 0.075, blue: 0.045)
    static let amber = Color(red: 0.90, green: 0.63, blue: 0.23)
    static let onAmber = Color(red: 0.165, green: 0.07, blue: 0.025)
    static let light = Color(red: 1, green: 0.84, blue: 0.57)

    static func serif(_ size: CGFloat, _ style: Font.TextStyle = .body, italic: Bool = false, weight: Font.Weight = .medium) -> Font {
        let font = Font.system(size: UIFontMetrics(forTextStyle: style.ui).scaledValue(for: size), weight: weight, design: .serif)
        return italic ? font.italic() : font
    }
}

private extension Font.TextStyle { var ui: UIFont.TextStyle { self == .title2 ? .title2 : self == .caption ? .caption1 : .body } }

private struct StoryBright: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The scene behind the glass is bright, so it has to be darker for white to be read on it.
    var storyBright: Bool { get { self[StoryBright.self] } set { self[StoryBright.self] = newValue } }
}

private struct StoryGlassFace<S: InsettableShape>: ViewModifier {
    let shape: S, amber: Bool, deep: Bool, lively: Bool
    @Environment(\.storyBright) private var bright

    func body(content: Content) -> some View {
        let tint = amber ? StoryGlass.amber.opacity(0.85) : StoryGlass.warm.opacity(bright ? (deep ? 0.7 : 0.62) : deep ? 0.34 : 0.26)
        if #available(iOS 26, *) {
            content.glassEffect(.regular.tint(tint).interactive(lively), in: shape)
        } else {
            content.background {
                shape.fill(.ultraThinMaterial).overlay { shape.fill(tint) }
                    .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.08), .white.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            }
        }
    }
}

extension View {
    /// `amber`: for the one that's next. `deep`: a panel to read on. `lively`: it gives under a
    /// finger, as a button does.
    func storyGlass(in shape: some InsettableShape, amber: Bool = false, deep: Bool = false, lively: Bool = false) -> some View {
        modifier(StoryGlassFace(shape: shape, amber: amber, deep: deep, lively: lively))
    }

    /// Which piece of glass it is, for one to flow into another as the drawer opens.
    @ViewBuilder func storyGlassID(_ id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 26, *) { glassEffectID(id, in: space) } else { self }
    }
}

/// Pieces of glass that belong together.
struct StoryGlassGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        if #available(iOS 26, *) { GlassEffectContainer(spacing: 12) { content } } else { content }
    }
}

/// A round button.
struct StoryKnob<Icon: View>: View {
    let label: LocalizedStringKey
    let id: String
    var size: CGFloat = 52
    /// The one that finishes.
    var done = false
    /// It lies on glass already: one sheet is enough.
    var flat = false
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            icon.font(.system(size: size * 0.4, weight: done ? .bold : .medium))
                .foregroundStyle(done ? StoryGlass.onAmber : .white)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .modifier(Face(done: done, flat: flat))
        }
        .buttonStyle(StoryPress())
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private struct Face: ViewModifier {
        let done: Bool, flat: Bool
        func body(content: Content) -> some View {
            if flat { content.background { StoryPill(shape: Circle(), color: done ? StoryGlass.amber : .white.opacity(0.18)) } }
            else { content.storyGlass(in: Circle(), amber: done, lively: true) }
        }
    }
}

extension StoryKnob where Icon == Image {
    init(_ label: LocalizedStringKey, _ symbol: String, id: String, size: CGFloat = 52, done: Bool = false, flat: Bool = false, action: @escaping () -> Void) {
        self.init(label: label, id: id, size: size, done: done, flat: flat, action: action) { Image(systemName: symbol) }
    }
}

/// Something raised on glass: brighter at its upper edge.
struct StoryPill<S: InsettableShape>: View {
    let shape: S
    var color = Color.white.opacity(0.18)
    var body: some View {
        shape.fill(color)
            .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)) }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8) }
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
    }
}

struct StoryPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.95 : 1).animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}

/// The one thing to do next, across the bottom.
struct StoryWideLabel: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(StoryGlass.onAmber)
            .padding(.horizontal, 16)
            .frame(maxWidth: 330).frame(height: 54)
            .contentShape(Capsule())
            .storyGlass(in: Capsule(), amber: true, lively: true)
    }
}

/// A snow globe on its stand, drawn like the system's symbols, which have none.
struct StoryGlobeIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 5, y: 3, width: 14, height: 14))
        p.move(to: CGPoint(x: 7.5, y: 16.5)); p.addLine(to: CGPoint(x: 5.5, y: 21)); p.addLine(to: CGPoint(x: 18.5, y: 21)); p.addLine(to: CGPoint(x: 16.5, y: 16.5))
        for (a, b) in [((12.0, 6.6), (12.0, 11.6)), ((9.8, 7.8), (14.2, 10.4)), ((14.2, 7.8), (9.8, 10.4))] { p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1)) }
        return p.drawn(in: rect)
    }
}

/// A ball on its hook.
struct StoryOrnamentIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 5.5, y: 8, width: 13, height: 13))
        p.move(to: CGPoint(x: 10, y: 8.2)); p.addLine(to: CGPoint(x: 10, y: 5.8)); p.addLine(to: CGPoint(x: 14, y: 5.8)); p.addLine(to: CGPoint(x: 14, y: 8.2))
        p.move(to: CGPoint(x: 12, y: 5.8)); p.addLine(to: CGPoint(x: 12, y: 3))
        p.move(to: CGPoint(x: 5.7, y: 13.5)); p.addQuadCurve(to: CGPoint(x: 18.3, y: 13.5), control: CGPoint(x: 12, y: 17))
        return p.drawn(in: rect)
    }
}

private extension Path {
    /// Drawn on a 24-point square, as lines.
    func drawn(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        return strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .applying(CGAffineTransform(translationX: rect.midX - 12 * k, y: rect.midY - 12 * k).scaledBy(x: k, y: k))
    }
}

/// Ferns of frost, growing out of a corner.
struct StoryFrost: View {
    private static let ferns: Path = {
        var path = Path(), n = 0.0
        func chance(_ from: Double, _ to: Double) -> Double { n += 1; return from + (to - from) * StoryStage.hash(n * 1.37) }
        func grow(_ x: Double, _ y: Double, _ way: Double, _ length: Double, _ left: Int) {
            guard length >= 3 else { return }
            let parts = max(3, Int(length / 4.2)), step = length / Double(parts)
            var (x, y, way) = (x, y, way)
            for i in 1...parts {
                way += chance(-0.045, 0.045)
                let next = (x + step * cos(way), y + step * sin(way))
                path.move(to: CGPoint(x: x, y: y)); path.addLine(to: CGPoint(x: next.0, y: next.1))
                (x, y) = next
                guard left > 0 else { continue }
                let side = length * 0.36 * (1 - Double(i) / Double(parts + 1)) * chance(0.8, 1.15)
                for turn in [-1.0, 1.0] { grow(x, y, way + turn, side, left - 1) }
            }
        }
        for (way, length) in [(0.10, 128.0), (0.42, 92), (0.78, 84), (1.14, 78), (1.47, 100)] { grow(3, 3, way, length, 2) }
        return path.strokedPath(StrokeStyle(lineWidth: 0.65, lineCap: .round))
    }()

    var body: some View {
        HStack {
            corner
            Spacer(minLength: 0)
            corner.scaleEffect(x: -1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var corner: some View {
        Self.ferns.fill(.white.opacity(0.55)).frame(width: 150, height: 120)
            .mask { RadialGradient(colors: [.black, .black.opacity(0.8), .clear], center: .topLeading, startRadius: 10, endRadius: 138) }
    }
}

/// A bead for every page, from the cover to the tree. Slide along them to go there.
struct StoryBeads: View {
    let count: Int
    let lit: (Int) -> Bool
    /// Dark ones, where the table is pale.
    var dark = false
    /// What a page is called; nil when there's nowhere to go.
    var name: ((Int) -> String)?
    var page = 0
    var go: (Int) -> Void = { _ in }
    @State private var sliding = false

    var body: some View {
        GeometryReader { proxy in
            let step = proxy.size.width / CGFloat(max(count, 1))
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    bead(end: i == 0 || i == count - 1, on: lit(i)).frame(width: step, height: 40)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    guard name != nil else { return }
                    sliding = true
                    let to = min(max(Int($0.location.x / step), 0), count - 1)
                    if to != page { go(to) }
                }
                .onEnded { _ in sliding = false })
            .overlay(alignment: .topLeading) {
                if sliding, let name {
                    Text(name(page)).font(StoryGlass.serif(19, italic: true)).foregroundStyle(StoryGlass.light).fixedSize()
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .storyGlass(in: Capsule(), deep: true)
                        .position(x: min(max((CGFloat(page) + 0.5) * step, 60), proxy.size.width - 60), y: -30)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: sliding)
        }
        .frame(height: 40)
        .accessibilityElement()
        .accessibilityLabel("Page")
        .accessibilityValue(name?(page) ?? "")
        .accessibilityAdjustableAction { go(min(max(page + ($0 == .increment ? 1 : -1), 0), count - 1)) }
        .accessibilityHidden(name == nil)
        .accessibilityIdentifier("story-pages")
    }

    private func bead(end: Bool, on: Bool) -> some View {
        ZStack {
            Group {
                if end { RoundedRectangle(cornerRadius: 2).fill(dark ? Color(red: 0.11, green: 0.16, blue: 0.32) : StoryGlass.light).rotationEffect(.degrees(45)) }
                else { Circle().fill(dark ? Color(red: 0.11, green: 0.16, blue: 0.32).opacity(0.6) : .white.opacity(0.6)) }
            }
            .frame(width: 7, height: 7)
            .shadow(color: .black.opacity(dark ? 0 : 0.5), radius: 1.5, y: 1)
            Circle().fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.875, blue: 0.62), Color(red: 0.94, green: 0.65, blue: 0.235)], center: UnitPoint(x: 0.38, y: 0.3), startRadius: 0, endRadius: 9))
                .frame(width: 15, height: 15)
                .shadow(color: Color(red: 1, green: 0.7, blue: 0.31).opacity(0.9), radius: 7)
                .scaleEffect(on ? 1 : 0.3)
                .opacity(on ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.25), value: on)
    }
}

/// Words said over the table, where the page's own would be.
struct StoryCaption: View {
    let title: String
    let detail: String
    /// Everything but porcelain is dark.
    let pale: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.custom("SnellRoundhand-Bold", size: 42, relativeTo: .largeTitle)).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
            Text(detail).font(StoryGlass.serif(16, italic: true)).fixedSize(horizontal: false, vertical: true).monospacedDigit()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .multilineTextAlignment(.center)
        .foregroundStyle(pale ? Color(red: 0.106, green: 0.173, blue: 0.333) : Color(red: 1, green: 0.953, blue: 0.863))
        .shadow(color: .black.opacity(pale ? 0 : 0.75), radius: 4, y: 1)
        .padding(.horizontal, 28)
    }
}
