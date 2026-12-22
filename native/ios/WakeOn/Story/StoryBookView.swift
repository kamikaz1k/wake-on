import MetalKit
import SwiftUI

/// The book, full screen. Tapping plays with it and holding changes it: swipe or slide along the
/// beads to go through it, tap an ornament to put it in the globe, shake the phone to make it snow;
/// hold the globe for another photo, an ornament for what it hangs in, the words to write them, the
/// stand for another globe. The same things are in the drawer under Edit. What's chosen shows at
/// once in the scene, which moves up to make room.
struct StoryBookView: View {
    @State private var editor = StoryEditor()
    @ObservedObject private var scanner = StoryScanner.shared
    @State private var player = StoryPlayer()
    @State private var gift = StoryGift()
    /// There's a book. Until then the globe is empty, and the photos are still to be found.
    @State private var made: Bool
    @State private var tray: StoryDrawer.Tray?
    @State private var tall = false
    /// The ornament that was held, and when: lifting the finger again isn't a tap.
    @State private var held: String?
    @State private var heldAt = Date.distantPast
    /// The page whose words are being written, how they were, and whether that began in the list.
    @State private var writing: (page: Int, before: StoryWords, listed: Bool)?
    @State private var notes = ""
    /// Where the glass over the keyboard begins.
    @State private var desk: CGFloat = 0
    /// How tall what's said over the beads is, when something is.
    @State private var said: CGFloat = 0
    @State private var sending = false
    /// The whole year on one page.
    @State private var building = false
    @State private var watching = false
    @GestureState private var touch: CGPoint?
    @FocusState private var field: StoryPen.Field?
    @Namespace private var glass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(made: Bool) { _made = State(initialValue: made) }

    private var book: StoryBook { made ? editor.book : .empty(editor.words, hanging: scanner.glimpses) }
    /// Only reading: nothing is being changed, written or sent.
    private var reading: Bool { made && tray == nil && writing == nil && !sending }

    var body: some View {
        let book = book
        ZStack {
            // It stays as it is when the keyboard comes; the glass stands on that.
            GeometryReader { scene(book, $0.size) }.ignoresSafeArea()
            GeometryReader { controls(book, $0.size) }.ignoresSafeArea(.container)
        }
        .background(StoryStorm.sky)
        .environment(\.colorScheme, .dark)
        .environment(\.storyBright, book.style.pale || book.style == .classic || player.atEnd)
        .statusBarHidden()
        .persistentSystemOverlays(reading ? .hidden : .automatic)
        .overlay { if reading { StoryTipsView(ready: player.cleared) } }
        .presentationBackground(StoryStorm.sky)
        .fullScreenCover(isPresented: $building) {
            StoryBuilder(editor: editor, page: player.page, chosen: builderStart, show: { player.turn($0 - player.page); building = false }, done: { building = false })
        }
        .task {
            if made { StoryTips.begin() }
            // The first screen says something else there.
            if !made { (player.dropping, player.hushed) = (true, "cover") }
            await player.open(book)
            #if DEBUG
            launch()
            #endif
        }
        .onChange(of: editor.words) { editor.words.save() }
        // Photos were exchanged here, or a scan found new ones.
        .onChange(of: scanner.months) { before, after in editor.follow(from: before, to: after) }
        .onChange(of: book) { player.change(to: book) }
        // A picture of the cover for the main screen, once it stands still.
        .task(id: "\(made) \(book.style.rawValue) \(book.cover.first ?? "") \(player.cleared)") {
            guard made, player.cleared, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            if let picture = await player.renderer?.keepsake(book) { StoryKeepsake.save(picture, book.style) }
        }
        .onAppear { player.watchForShakes(true) }
        .onDisappear { player.watchForShakes(false); gift.unwrap() }
        .onChange(of: player.page) { held = nil; if made { StoryTips.turn.invalidate(reason: .actionPerformed) } }
        .onChange(of: tray) { before, after in
            if after != .ornaments { held = nil }
            player.glassMoves("\(before?.rawValue ?? "shut")->\(after?.rawValue ?? "shut")")
        }
        .onChange(of: tall) { if tray != nil { player.glassMoves(tall ? "taller" : "lower") } }
        .onChange(of: writing?.page) { player.glassMoves("words") }
        .sensoryFeedback(.impact(weight: .medium), trigger: heldAt)
        .sensoryFeedback(.impact(weight: .light), trigger: player.page)
        .sensoryFeedback(.success, trigger: gift.film) { $1 != nil }
        .sensoryFeedback(.success, trigger: found) { $1 }
    }

    /// `-story-builder-slot 2`: that place chosen on the page the book is open at.
    private var builderStart: StoryBuilder.Place? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-story-builder-slot"), i + 1 < args.count, let slot = Int(args[i + 1]) { return .init(month: page(editor.book)?.start, slot: slot) }
        #endif
        return nil
    }

    #if DEBUG
    /// `-story-builder`: the whole year. `-story-film`: make the video straight away. `-story-tray photos` (or another, or `write`):
    /// begin there. `-story-ornament`: with the page's first one held.
    /// `-story-slides`: measure the drawer going in and out.
    private func launch() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-story-builder") { building = true }
        if args.contains("-story-film") { Task { try? await Task.sleep(for: .seconds(8)); send() } }
        // Opens and shuts it a few times, to read `story_slide` in the log afterwards.
        if args.contains("-story-slides") {
            Task {
                try? await Task.sleep(for: .seconds(9))
                for next in [StoryDrawer.Tray.photos, nil, .ornaments, nil, .photos, .globe, .words, nil, .photos, nil, .photos, nil] {
                    withAnimation(StoryDrawer.slide) { tray = next }
                    try? await Task.sleep(for: .seconds(1.2))
                }
                VoiceSessionController.appLog("story_slides done")
            }
        }
        guard let i = args.firstIndex(of: "-story-tray"), i + 1 < args.count else { return }
        if args[i + 1] == "write" { return write(player.page, listed: false) }
        withAnimation(StoryDrawer.slide) { (tray, tall) = (StoryDrawer.Tray(rawValue: args[i + 1]), args.contains("-story-tall")) }
        if args.contains("-story-ornament") { held = self.book.hung(on: player.page).dropFirst().first }
    }
    #endif

    // MARK: The scene

    private func scene(_ book: StoryBook, _ size: CGSize) -> some View {
        let lift = lift(book, size)
        return ZStack {
            StoryMetalView(player: player, paused: scenePhase != .active || gift.filming || watching || building, calm: tray != nil || writing != nil, still: reduceMotion, raised: lift > 0)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8)
                    .onChanged { if made, writing == nil, !sending { player.drag($0.translation.width / size.width, down: $0.translation.height / size.width) } }
                    .onEnded { player.release($0.predictedEndTranslation.width / size.width, speed: $0.velocity, in: size, still: reduceMotion) })
                .simultaneousGesture(SpatialTapGesture().onEnded { tap($0.location, in: size) })
                // The tree's page can be looked at closer (StoryZoom).
                .simultaneousGesture(MagnifyGesture().onChanged { if reading { player.pinch($0.magnification, at: $0.startLocation, in: size) } }.onEnded { _ in player.unpinch(still: reduceMotion) })
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { if reading { player.tapTwice($0.location, in: size, still: reduceMotion) } })
                // A long press doesn't say where; the touch under it does.
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touch) { value, touch, _ in touch = value.startLocation })
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in if let touch { hold(touch, in: size) } })
                .accessibilityElement()
                .accessibilityLabel(made ? player.description : "An empty snow globe")
                .accessibilityAdjustableAction { player.turn($0 == .increment ? 1 : -1) }
                .accessibilityZoomAction { player.closer($0.direction == .zoomIn, still: reduceMotion) }
                .accessibilityIdentifier("story-book")
                // The glass lies on it.
                .accessibilitySortPriority(-1)
            if sending {
                StoryBox(size: size, open: gift.film.map { film in { watching = true; StoryWatch.present(film) { watching = false } } })
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            if let writing {
                StoryPen(editor: editor, book: book, page: writing.page, width: size.width, pale: book.style.pale && writing.page < book.count - 1, field: $field) { wrote() }
                    .position(x: size.width / 2, y: words(size))
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(y: -lift)
    }

    /// The middle of a page's words, from the top of the scene.
    private func words(_ size: CGSize) -> CGFloat { size.height / 2 + StoryStage(book: book, height: size.height / size.width).textY * size.width }

    /// How far the scene moves up, for what's changing to be seen over what changes it.
    private func lift(_ book: StoryBook, _ size: CGSize) -> CGFloat {
        let scale = size.height / 956
        if let writing {
            let fit = StoryArt.fit(StoryArt.parts(book, page: writing.page), in: CGSize(width: StoryArt.wide, height: StoryArt.high))
            let below = max(fit.height * size.width * 0.92 / CGFloat(StoryArt.wide) / 2, 24) + 20
            return desk > 0 ? max(words(size) + below - desk, 0) : 268 * scale
        }
        // On a short phone the words would be under the beads, and what's said there over the stand.
        let floor = size.height - Self.beads - 44
        if sending || !made { return max(size.height / 2 + 0.63 * size.width - (floor - said), 0) }
        guard let tray else { return max(words(size) + 34 - floor, 0) }
        return scale * (tray == .photos ? (tall ? 300 : 322) : tray == .words ? 300 : tray == .globe ? 158 : 0)
    }

    // MARK: The glass

    /// How far the beads are from the bottom of the screen, whatever is there.
    private static let beads: CGFloat = 70
    private static let buttons: CGFloat = 24

    @ViewBuilder private func controls(_ book: StoryBook, _ size: CGSize) -> some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if writing != nil {
                StoryDesk(month: month(book), notes: $notes, field: $field, use: { line in
                    if let page = self.page(book) { editor.words.lines[StoryWords.key(page.start)] = line }
                }, done: { wrote() })
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in withAnimation(StoryDrawer.slide) { desk = top } }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                caption(book).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { said = $0 }.padding(.bottom, Self.beads + 44)
                StoryGlassGroup {
                    if tray != nil {
                        StoryDrawer(editor: editor, book: book, player: player, tray: $tray, tall: $tall, held: held, size: size) { write($0, listed: true) }
                            .storyGlass(in: StoryDrawer.shape, deep: true)
                            .storyGlassID("edit", in: glass)
                            .padding(8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        bar(book).padding(.horizontal, 24).padding(.bottom, Self.buttons)
                    }
                }
                beads(book).padding(.horizontal, tray == nil ? 26 : 30).padding(.bottom, Self.beads)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: scanner.state)
        .animation(.easeInOut(duration: 0.3), value: gift.film)
    }

    @ViewBuilder private func bar(_ book: StoryBook) -> some View {
        HStack(spacing: 12) {
            if !made { welcome }
            else if sending { sender(book) }
            else {
                StoryKnob(label: "Put the Book Away", id: "story-close") { dismiss() } icon: { StoryGlobeIcon().frame(width: 26, height: 26) }
                Spacer(minLength: 0)
                StoryKnob("The Whole Year", "square.grid.2x2", id: "story-builder") { building = true }
                Button { open(player.atEnd ? .ornaments : .photos) } label: {
                    Label("Edit", systemImage: "slider.horizontal.3").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 128, height: 52)
                        .contentShape(Capsule())
                        .storyGlass(in: Capsule(), lively: true)
                        .storyGlassID("edit", in: glass)
                }
                .buttonStyle(StoryPress())
                .accessibilityIdentifier("story-edit")
                Spacer(minLength: 0)
                StoryKnob("Send as a Video", "gift", id: "story-share") { send() }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder private func beads(_ book: StoryBook) -> some View {
        if sending {
            StoryBeads(count: book.count, lit: { gift.film != nil || Double($0) < gift.progress * Double(book.count) }, dark: book.style.pale)
        } else if !made {
            if scanner.state != .denied { StoryBeads(count: 14, lit: passed, dark: book.style.pale) }
        } else {
            StoryBeads(count: book.count, lit: { $0 == player.page }, dark: book.style.pale && tray == nil && !player.atEnd, name: { name($0, in: book) }, page: player.page) { player.turn($0 - player.page) }
        }
    }

    @ViewBuilder private func caption(_ book: StoryBook) -> some View {
        if !made {
            StoryCaption(title: title, detail: detail, pale: book.style.pale).contentTransition(.opacity)
        } else if sending {
            let length = Int(StoryTiming(count: book.count).length.rounded())
            if gift.film != nil {
                StoryCaption(title: "All wrapped", detail: String(format: "A %d:%02d video of your year. Tap the box to watch it.", length / 60, length % 60), pale: book.style.pale)
            } else if let problem = gift.problem {
                StoryCaption(title: "It came undone", detail: problem, pale: book.style.pale)
            } else {
                let at = min(Int(gift.progress * Double(book.count)), book.count - 1)
                StoryCaption(title: "Wrapping", detail: at == 0 ? "The cover…" : at == book.count - 1 ? "The tree…" : "\(book.pages[at - 1].name)…", pale: book.style.pale)
            }
        }
    }

    private func open(_ tray: StoryDrawer.Tray) { withAnimation(StoryDrawer.slide) { self.tray = tray } }

    // MARK: Pages

    /// The month in view; nil on the cover and at the tree.
    private func page(_ book: StoryBook) -> StoryPage? { let i = player.page - 1; return book.pages.indices.contains(i) ? book.pages[i] : nil }
    private func month(_ book: StoryBook) -> String? { page(book)?.name }
    private func name(_ n: Int, in book: StoryBook) -> String { n == 0 ? "Cover" : book.pages.indices.contains(n - 1) ? book.pages[n - 1].name : "The Tree" }

    private func hold(_ point: CGPoint, in size: CGSize) {
        guard made, !sending, writing == nil, !player.flying, let part = player.part(at: point, in: size) else { return }
        heldAt = Date()
        switch part {
        case .globe: open(.photos)
        case .stand: open(.globe)
        case .words: write(player.page, listed: false)
        case .top: held = nil; open(.ornaments)
        case let .ornament(page, ornament): hold(ornament, of: page)
        }
        StoryTips.change.invalidate(reason: .actionPerformed)
    }

    private func hold(_ ornament: Int, of page: Int) {
        let photos = page == 0 ? book.cover : book.pages[page - 1].photos
        guard photos.indices.contains(ornament + 1) else { return }
        (held, heldAt) = (photos[ornament + 1], Date())
        open(.ornaments)
    }

    private func tap(_ point: CGPoint, in size: CGSize) {
        // Lifted after holding one.
        guard Date().timeIntervalSince(heldAt) > 1.5, !sending else { return }
        guard made else { return player.shake() }
        if writing != nil { return wrote() }
        let hit = player.ornament(at: point, in: size)
        if let tray {
            // With the ornaments out, a tap says which one it's about.
            if tray == .ornaments, let hit { return hold(hit.ornament, of: hit.page) }
            return withAnimation(StoryDrawer.slide) { (self.tray, tall) = (nil, false) }
        }
        guard let (page, ornament) = hit else { return player.shake() }
        guard !player.flying else { return }
        StoryTips.play.invalidate(reason: .actionPerformed)
        if !reduceMotion { player.bring(ornament, of: page) }
        let book = book
        editor.change { words in if page == 0 { words.swapCover(book, ornament: ornament) } else { words.swap(book.pages[page - 1], ornament: ornament) } }
    }

    // MARK: Writing

    private func write(_ page: Int, listed: Bool) {
        guard writing == nil else { return }
        player.turn(page - player.page)
        editor.remember()
        player.hushed = StoryPlayer.words(book, page)
        (notes, desk) = ("", 0)
        withAnimation(StoryDrawer.slide) { (writing, tray, tall) = ((page, editor.words, listed), nil, false) }
        Task { field = .words }
    }

    private func wrote() {
        guard let writing else { return }
        field = nil
        // Left empty, a month gets its usual line back.
        editor.tidy()
        if editor.words == writing.before { editor.undo() }
        player.hushed = nil
        withAnimation(StoryDrawer.slide) { (self.writing, tray) = (nil, writing.listed ? .words : nil) }
    }

    // MARK: Sending

    private func send() {
        guard let renderer = player.renderer else { return }
        // The tree stands out in the snow: there's no table for a box.
        if player.atEnd { player.turn(-1) }
        player.bare = true
        player.hushed = StoryPlayer.words(book, player.page)
        withAnimation(.spring(duration: 0.7, bounce: 0.25)) { sending = true }
        gift.wrap(book, with: renderer)
    }

    private func unwrap() {
        gift.unwrap()
        player.bare = false
        player.hushed = nil
        withAnimation(StoryDrawer.slide) { sending = false }
        player.shake()
    }

    @ViewBuilder private func sender(_ book: StoryBook) -> some View {
        StoryKnob("Unwrap", "arrow.uturn.backward", id: "story-unwrap") { unwrap() }
        if let film = gift.film {
            ShareLink(item: film, preview: SharePreview(book.title, image: Image("GiftBox"))) { StoryWideLabel(text: "Send") }
                .buttonStyle(StoryPress()).accessibilityIdentifier("story-send")
        } else if gift.problem != nil {
            wide("Wrap it again", id: "story-again") { if let renderer = player.renderer { gift.wrap(book, with: renderer) } }
        } else { Spacer(minLength: 0) }
    }

    private func wide(_ text: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { StoryWideLabel(text: text) }.buttonStyle(StoryPress()).accessibilityIdentifier(id)
    }

    // MARK: Before there's a book

    /// The first scan is done, and there are photos to make one of.
    private var found: Bool { !made && scanner.state == .ready && scanner.months.contains { !$0.picks.isEmpty } }

    private var title: String {
        switch scanner.state {
        case .scanning: "Looking through your year"
        case .ready: found ? "Your book is ready" : "No photos yet"
        default: editor.words.title
        }
    }

    private var detail: String {
        switch scanner.state {
        case .idle: "I’ll look through this year’s photos and pick the ones you love. They stay on your iPhone."
        case .denied: "\(Agent.name) needs to see your photos to make your book. They stay on your iPhone."
        case let .scanning(done, total): "\(done) of \(total) photos. Keep \(Agent.name) open; if it stops, it carries on from here."
        case .ready: found ? "Every photo and every word can be changed." : "There are none from the last twelve months that \(Agent.name) can see."
        }
    }

    /// A bead lights up for every month that has been looked through.
    private func passed(_ bead: Int) -> Bool {
        switch scanner.state {
        case .ready: return found
        case .scanning:
            guard let reached = scanner.reached else { return false }
            return bead == 0 || StoryPicker.months(endingAt: Date()).dropFirst(bead).first.map { $0 <= reached } ?? false
        default: return false
        }
    }

    @ViewBuilder private var welcome: some View {
        StoryKnob("Close", "xmark", id: "story-close") { dismiss() }
        switch scanner.state {
        case .idle: wide("Find this year’s photos", id: "story-scan") { scanner.start() }
        case .denied: wide("Open Settings", id: "story-settings") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
        case .scanning:
            Button { scanner.stop() } label: {
                Text("Stop").font(.headline).foregroundStyle(.white).frame(maxWidth: 330).frame(height: 54).contentShape(Capsule()).storyGlass(in: Capsule(), lively: true)
            }
            .buttonStyle(StoryPress()).accessibilityIdentifier("story-stop")
        case .ready:
            if found { wide("Open the book", id: "story-open") { begin() } } else { wide("Look again", id: "story-scan") { scanner.start() } }
        }
    }

    /// The snow whirls up, and the cover's photo is in the globe.
    private func begin() {
        withAnimation(StoryDrawer.slide) { made = true }
        (player.dropping, player.hushed) = (false, nil)
        StoryTips.begin()
    }
}

private struct StoryMetalView: UIViewRepresentable {
    let player: StoryPlayer
    let paused: Bool
    /// Something else is being looked at too: a lighter picture.
    let calm: Bool
    let still: Bool
    /// It's moved up, and the table has to go on below it.
    let raised: Bool

    func makeCoordinator() -> Coordinator { Coordinator(player) }

    func makeUIView(context: Context) -> StoryTable {
        let view = MTKView(frame: .zero, device: player.renderer?.device)
        view.colorPixelFormat = StoryRenderer.format
        view.preferredFramesPerSecond = 60
        // Clear until the storm is drawn, so what's behind it shows and not black.
        view.isOpaque = false
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        return StoryTable(view)
    }

    func updateUIView(_ table: StoryTable, context: Context) {
        context.coordinator.still = still
        context.coordinator.calm = calm
        table.scene.isPaused = paused
        table.goesOn = raised
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let player: StoryPlayer
        var still = false, calm = false
        init(_ player: StoryPlayer) { self.player = player }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            let now = CACurrentMediaTime()
            let size = view.drawableSize, calm = calm && !player.storming, rate = calm && player.scrolling ? 30 : 60
            if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
            player.renderer?.calm = calm
            guard size.width > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let commands = player.draw(to: pass, now: now, height: size.height / size.width, still: still) else { return }
            commands.present(drawable)
            commands.commit()
        }
    }
}

/// The scene and, below it while it's moved up, its reflection: the table goes on under the glass.
private final class StoryTable: UIView {
    let scene: MTKView
    override class var layerClass: AnyClass { CAReplicatorLayer.self }
    var goesOn = false { didSet { if goesOn != oldValue { reflect() } } }

    init(_ scene: MTKView) {
        self.scene = scene
        super.init(frame: .zero)
        addSubview(scene)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        scene.frame = bounds
        reflect()
    }

    private func reflect() {
        guard let layer = layer as? CAReplicatorLayer else { return }
        layer.instanceCount = goesOn ? 2 : 1
        layer.instanceTransform = CATransform3DConcat(CATransform3DMakeScale(1, -1, 1), CATransform3DMakeTranslation(0, bounds.height, 0))
    }
}
