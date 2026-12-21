import SwiftUI

/// Who can see the storybook, and from when.
enum StoryGate {
    /// It opens for everyone on Christmas Eve, wherever they are.
    static let opens = DateComponents(year: 2026, month: 12, day: 24)

    /// Phone builds of the owner's (`Admin`) and the simulator have it already.
    static var mine: Bool {
        #if DEBUG
        true
        #else
        Admin.token != nil
        #endif
    }

    static func isOpen(_ now: Date = Date(), mine: Bool = mine, calendar: Calendar = .current) -> Bool {
        // Christmas Eve by the phone's own clock, in the calendar the date is written in.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return mine || gregorian.date(from: opens).map { now >= $0 } ?? false
    }
}

/// The way in, on the main screen: a little globe like the one on the cover, with snow in it.
struct StoryEntrance: View {
    let open: () -> Void
    /// Read again when the book has been closed: it may have another photo or stand.
    let reading: Bool
    /// What the book grows out of, and goes back into.
    let space: Namespace.ID
    @State private var style = GlobeStyle.ormolu
    @State private var picture: UIImage?

    var body: some View {
        Button(action: open) {
            StoryGlobePicture(style: style, picture: picture, snows: !reading)
                .frame(width: 88)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .storySource(space)
        .background {
            // Light of its own, so the stand doesn't sink into the night. Not part of what the book
            // goes back into: iOS cuts that off at the button's edges, and it showed as a square.
            RadialGradient(colors: [MemorySky.clearing.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 95)
                .frame(width: 190, height: 190)
                .allowsHitTesting(false)
        }
        .accessibilityLabel("Year Storybook")
        .accessibilityHint("Your year in snow globes")
        .accessibilityIdentifier("home-story")
        .task(id: reading) {
            guard !reading else { return }
            style = StoryWords.load().style
            picture = StoryKeepsake.load(style)
        }
    }
}

/// A globe by itself, as the book draws it. `picture`: with the cover's photo in it (`StoryKeepsake`).
struct StoryGlobePicture: View {
    let style: GlobeStyle
    var picture: UIImage?
    var snows = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Image(uiImage: picture ?? UIImage(named: "Globe-\(style.rawValue)") ?? UIImage())
            .resizable()
            .aspectRatio(StoryKeepsake.shape, contentMode: .fit)
            .overlay { if snows, !reduceMotion { snow } }
            .accessibilityHidden(true)
    }

    private var snow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active)) { time in
            Canvas { context, size in
                let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000), ball = StoryKeepsake.ball(style)
                let r = ball.r * size.width, center = CGPoint(x: size.width / 2, y: ball.y * size.width)
                context.clip(to: Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r).insetBy(dx: r * 0.06, dy: r * 0.06)))
                for i in 0..<22 {
                    let seed = Double(i), depth = StoryStage.hash(seed * 3 + 1), way = StoryStage.hash(seed) + t * (0.035 + 0.04 * depth)
                    let x = (StoryStage.hash(seed * 7 + 2) * 2 - 1) * 0.95 + 0.07 * sin(t * (0.4 + depth) + seed), y = (way - way.rounded(.down)) * 1.7 - 1
                    let d = r * (0.022 + 0.030 * depth)
                    context.fill(Path(ellipseIn: CGRect(x: center.x + x * r - d / 2, y: center.y + y * r - d / 2, width: d, height: d)), with: .color(.white.opacity(0.45 + 0.5 * depth)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// A picture of the book's own cover globe, kept for the main screen. It stays on the phone.
enum StoryKeepsake {
    /// The part of a page it shows, in screen widths from the middle (scripts/globes/cutout.swift cuts to the same).
    static let frame = CGRect(x: -0.42, y: -0.53, width: 0.84, height: 1.22)
    static var shape: CGFloat { frame.width / frame.height }

    /// Where the glass is in it: its middle's height and its radius, in the picture's widths.
    static func ball(_ style: GlobeStyle) -> (y: Double, r: Double) {
        let middle = style == .classic ? 0.149 : 0.59 - style.rise * 0.36
        return ((middle - frame.minY) / frame.width, 0.36 / frame.width)
    }

    private static func file(_ style: GlobeStyle) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("story", isDirectory: true).appendingPathComponent("globe-\(style.rawValue).png")
    }

    static func load(_ style: GlobeStyle) -> UIImage? { UIImage(contentsOfFile: file(style).path) }

    static func save(_ image: CGImage, _ style: GlobeStyle) {
        try? UIImage(cgImage: image).pngData()?.write(to: file(style), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Cuts the globe out of a page drawn `page.width` wide, in the outline of the one that ships.
    static func cut(_ page: CGImage, _ style: GlobeStyle) -> CGImage? {
        guard let outline = UIImage(named: "Globe-\(style.rawValue)")?.cgImage, let canvas = StoryArt.canvas(outline.width, outline.height) else { return nil }
        let size = CGSize(width: outline.width, height: outline.height), w = CGFloat(page.width), scale = size.width / (frame.width * w)
        let part = CGRect(x: (0.5 + frame.minX) * w, y: CGFloat(page.height) / 2 + frame.minY * w, width: frame.width * w, height: frame.height * w)
        canvas.interpolationQuality = .high
        // Bottom up.
        canvas.draw(page, in: CGRect(x: -part.minX * scale, y: size.height - (CGFloat(page.height) - part.minY) * scale, width: w * scale, height: CGFloat(page.height) * scale))
        canvas.setBlendMode(.destinationIn)
        canvas.draw(outline, in: CGRect(origin: .zero, size: size))
        return canvas.makeImage()
    }
}

/// Behind the little globe: the book, or how it's made while there isn't one yet.
struct StoryDoor: View {
    @ObservedObject private var scanner = StoryScanner.shared
    private enum Step { case looking, welcome, book }
    @State private var step = Step.looking

    private var made: Bool { scanner.months.contains { !$0.picks.isEmpty } }

    var body: some View {
        ZStack {
            StoryStorm.sky.ignoresSafeArea()
            switch step {
            case .looking: EmptyView()
            case .welcome: StoryWelcome(made: made) { step = .book }.transition(.opacity)
            case .book: StoryBookView(months: scanner.months)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: step)
        .task {
            guard step == .looking else { return }
            step = await scanner.enter() ? .book : .welcome
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-story-scan") { scanner.start() }
            #endif
        }
        // Looking through a year of photos takes minutes, and stops when the phone locks.
        .onChange(of: scanning, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var scanning: Bool { if case .scanning = scanner.state { true } else { false } }
}

/// Before there's a book: what it will be, and one button.
private struct StoryWelcome: View {
    let made: Bool
    let open: () -> Void
    @ObservedObject private var scanner = StoryScanner.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var large
    @State private var style = StoryWords.load().style

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    StoryGlobePicture(style: style, snows: true)
                        .frame(maxWidth: 250)
                        .background { RadialGradient(colors: [MemorySky.clearing.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 250).frame(width: 500, height: 500) }
                    VStack(spacing: 12) {
                        Text(title)
                            .font(.system(.largeTitle, design: .serif).weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(detail).foregroundStyle(.white.opacity(0.85))
                    }
                    .multilineTextAlignment(.center)
                    if large.isAccessibilitySize { next }
                }
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(large.isAccessibilitySize ? .top : .center)
            // The largest text leaves no room to keep it in view.
            .safeAreaInset(edge: .bottom) { if !large.isAccessibilitySize { next.padding(.horizontal, 28).padding(.bottom, 12) } }
            .background { LinearGradient(colors: [Color(red: 0.02, green: 0.04, blue: 0.13), Color(red: 0.14, green: 0.20, blue: 0.42)], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("story-close") } }
            .toolbarBackground(.hidden, for: .navigationBar)
            .animation(.default, value: scanner.state)
        }
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.success, trigger: made)
    }

    private var title: String {
        switch scanner.state {
        case .scanning: "Looking Through Your Year"
        case .ready: made ? "Your Book Is Ready" : "No Photos Yet"
        default: "Your Year in Snow Globes"
        }
    }

    private var detail: String {
        switch scanner.state {
        case .idle: "\(Agent.name) picks the best photos of each month and puts them in a storybook you can send as a video."
        case .denied: "\(Agent.name) needs to see your photos to make it. They stay on your iPhone."
        case .scanning: "Keep \(Agent.name) open. If it stops, it carries on from here next time."
        case .ready: made ? "Every photo and every word can be changed." : "There are no photos from the last twelve months that \(Agent.name) can see."
        }
    }

    @ViewBuilder private var next: some View {
        switch scanner.state {
        case .idle:
            VStack(spacing: 12) {
                button("Find This Year’s Photos", id: "story-scan") { scanner.start() }
                Text("This happens on your iPhone. No photos are uploaded.").font(.footnote).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            }
        case .denied:
            button("Open Settings", id: "story-settings") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
        case let .scanning(done, total):
            VStack(spacing: 16) {
                ProgressView(value: Double(done), total: Double(max(total, 1))) { EmptyView() } currentValueLabel: {
                    Text("\(done) of \(total) photos").monospacedDigit().foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity)
                }
                Button("Stop") { scanner.stop() }.accessibilityIdentifier("story-stop")
            }
        case .ready:
            if made { button("Open the Book", id: "story-open", action: open) } else { button("Look Again", id: "story-scan") { scanner.start() } }
        }
    }

    private func button(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier(id)
    }
}

extension View {
    /// On iOS 18 the book grows out of the globe that was tapped.
    @ViewBuilder func storySource(_ space: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { matchedTransitionSource(id: "story", in: space) } else { self }
    }
    @ViewBuilder func storyZoom(_ space: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: "story", in: space)) } else { self }
    }
}
