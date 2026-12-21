import AVKit
import CoreMotion
import MetalKit
import SwiftUI

/// The finished book, full screen. Tapping plays with it and holding changes it: swipe to walk along
/// it, tap an ornament to put it in the globe, shake the phone to make it snow; hold the globe for
/// another photo, an ornament for what it hangs in, the words to write them.
struct StoryBookView: View {
    let months: [StoryPicker.Month]
    @State private var words = StoryWords.load()
    /// Seen in the globe, but not chosen yet.
    @State private var trying: StoryCoverPick?
    @State private var player = StoryPlayer()
    @State private var editing = false
    /// The month whose globe gets another photo; nil for the cover.
    @State private var trier: StoryPage?
    @State private var browsing = false
    @State private var styling = false
    @State private var filming = false
    @State private var choosing = false
    @State private var covering = false
    /// The ornament that was held, and when: lifting the finger again isn't a tap.
    @State private var held: String?
    @State private var heldAt = Date.distantPast
    @GestureState private var touch: CGPoint?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// As tall as fits under the globe, to see what is chosen for it.
    private static let under = PresentationDetent.fraction(0.36)

    private var book: StoryBook { StoryBook(months: months, words: words) }
    /// With what's being tried on.
    private var tried: StoryBook {
        guard let trying else { return book }
        if let trier { if case let .photo(id) = trying { return book.trying(id, on: trier) } else { return book } }
        return StoryBook(months: months, words: covered(trying))
    }
    private func covered(_ pick: StoryCoverPick) -> StoryWords {
        var words = words
        if case let .photo(id) = pick { words.putOnCover(id, book: book) } else { words.putOnCover(nil, book: book) }
        return words
    }
    /// Puts what was tried in the book.
    private func use() {
        guard let trying else { return }
        guard let page = trier else { return words = covered(trying) }
        guard case let .photo(id) = trying, id != page.main else { return }
        if let hung = page.photos.firstIndex(of: id) { return words.swap(page, ornament: hung - 1) }
        guard let month = months.first(where: { $0.start == page.start }), let new = StoryScanner.shared.all(in: month).first(where: { $0.id == id }) else { return }
        StoryScanner.shared.use(new, insteadOf: month.candidates.first { $0.id == page.main })
        words.follow(from: months, to: StoryScanner.shared.months)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                StoryMetalView(player: player, paused: scenePhase != .active || filming || editing || browsing, calm: covering || choosing || styling, still: reduceMotion)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 8)
                        .onChanged { player.drag($0.translation.width / proxy.size.width, down: $0.translation.height / proxy.size.width) }
                        .onEnded { player.release($0.predictedEndTranslation.width / proxy.size.width, speed: $0.velocity, in: proxy.size, still: reduceMotion) })
                    .simultaneousGesture(SpatialTapGesture().onEnded { tap($0.location, in: proxy.size) })
                    // The tree's page can be looked at closer (StoryZoom).
                    .simultaneousGesture(MagnifyGesture().onChanged { player.pinch($0.magnification, at: $0.startLocation, in: proxy.size) }.onEnded { _ in player.unpinch(still: reduceMotion) })
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { player.tapTwice($0.location, in: proxy.size, still: reduceMotion) })
                    // A long press doesn't say where; the touch under it does.
                    .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touch) { value, touch, _ in touch = value.startLocation })
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in if let touch { hold(touch, in: proxy.size) } })
            }
            .background(StoryStorm.sky)
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(player.description)
            .accessibilityAdjustableAction { player.turn($0 == .increment ? 1 : -1) }
            .accessibilityAction(named: "Change the Ornaments") { choosing = true }
            .accessibilityZoomAction { player.closer($0.direction == .zoomIn, still: reduceMotion) }
            .accessibilityIdentifier("story-book")
            .toolbar {
                // On the snow, clear of the garland.
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("story-close")
                    Spacer()
                    Menu {
                        Picker("Go to", selection: Binding { player.page } set: { player.turn($0 - player.page) }) {
                            ForEach(0..<book.count, id: \.self) { Text(name($0)).tag($0) }
                        }
                    } label: {
                        Text(name(player.page)).contentTransition(.opacity)
                    }
                    .accessibilityLabel("Page, \(name(player.page))")
                    .accessibilityIdentifier("story-pages")
                    Spacer()
                    Menu("Edit", systemImage: "pencil") {
                        Section(name(player.page)) {
                            if !player.atEnd { Button("Photo…", systemImage: "photo") { changePhoto() }.accessibilityIdentifier("story-cover") }
                            Button("Words…", systemImage: "text.quote") { editing = true }.accessibilityIdentifier("story-words")
                            Button("Ornaments…", systemImage: "circle.hexagongrid") { held = nil; choosing = true }.accessibilityIdentifier("story-ornaments")
                        }
                        Section("Whole Book") {
                            Button("Globe Style…", systemImage: "snowflake") { styling = true }.accessibilityIdentifier("story-style")
                            Button("All Photos…", systemImage: "photo.on.rectangle.angled") { browsing = true }.accessibilityIdentifier("story-photos")
                            Toggle("Live Photos Move", systemImage: "livephoto", isOn: $words.moves)
                        }
                    }
                    // From the top down, whichever way the menu opens.
                    .menuOrder(.fixed)
                    .accessibilityIdentifier("story-edit")
                    Button("Share as a Video", systemImage: "square.and.arrow.up") { filming = true }.accessibilityIdentifier("story-share")
                }
            }
            .toolbarBackground(.hidden, for: .bottomBar)
            .toolbarColorScheme(words.style == .classic || words.style.pale || player.atEnd ? .light : .dark, for: .bottomBar)
            .toolbar(.hidden, for: .navigationBar)
            .statusBarHidden()
        }
        .overlay { StoryTipsView(ready: player.cleared) }
        .presentationBackground(StoryStorm.sky)
        .task {
            StoryTips.begin()
            await player.open(book)
            #if DEBUG
            // `-story-film`: make the video straight away.
            if ProcessInfo.processInfo.arguments.contains("-story-film") { filming = true }
            #endif
        }
        .onChange(of: words) {
            words.save()
            player.change(to: book)
        }
        // Photos were exchanged, or new ones found.
        .onChange(of: months) { before, after in
            words.follow(from: before, to: after)
            player.change(to: StoryBook(months: after, words: words))
        }
        // A picture of the cover for the main screen, once it stands still.
        .task(id: "\(words.style.rawValue) \(book.cover.first ?? "") \(player.cleared)") {
            guard player.cleared, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            if let picture = await player.renderer?.keepsake(book) { StoryKeepsake.save(picture, words.style) }
        }
        .onChange(of: trying) { player.change(to: tried) }
        .onChange(of: covering) {
            guard !covering else { return }
            trying = nil
        }
        .onAppear { player.watchForShakes(true) }
        .onDisappear { player.watchForShakes(false) }
        .onChange(of: player.page) { held = nil; StoryTips.turn.invalidate(reason: .actionPerformed) }
        .sheet(isPresented: $choosing) {
            StoryOrnamentsView(words: $words, book: book, page: player.page, photo: held, renderer: player.renderer)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $covering) {
            StoryCoverView(months: months, month: trier, shown: trier == nil ? tried.cover.first : tried.pages.first { $0.start == trier?.start }?.main, trying: $trying, scrolling: { player.scrolling = $0 }) {
                use()
                covering = false
            }
                .presentationDetents([Self.under, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: Self.under))
        }
        .sheet(isPresented: $styling) {
            StoryGlobesView(style: $words.style)
                .presentationDetents([Self.under])
                .presentationBackgroundInteraction(.enabled(upThrough: Self.under))
        }
        .sheet(isPresented: $browsing) { StoryPhotosView(month: page?.start) }
        .sensoryFeedback(.impact(weight: .medium), trigger: heldAt)
        .sheet(isPresented: $editing) { StoryWordsView(words: $words, book: book, page: page) }
        .sheet(isPresented: $filming) { if let renderer = player.renderer { StoryFilmSheet(book: book, renderer: renderer) } }
        .sensoryFeedback(.impact(weight: .light), trigger: player.page)
    }

    /// The month in view; nil on the cover and at the tree.
    private var page: StoryPage? { let pages = book.pages, i = player.page - 1; return pages.indices.contains(i) ? pages[i] : nil }
    private func name(_ n: Int) -> String { let pages = book.pages; return n == 0 ? "Cover" : pages.indices.contains(n - 1) ? pages[n - 1].name : "The Tree" }

    /// Another photo for the globe in view.
    private func changePhoto() {
        guard !player.atEnd else { return }
        (trier, covering) = (page, true)
    }

    private func hold(_ point: CGPoint, in size: CGSize) {
        guard !player.flying, !choosing, !covering, !styling else { return }
        switch player.part(at: point, in: size) {
        case .globe: heldAt = Date(); changePhoto()
        case .words: heldAt = Date(); editing = true
        case .top: (held, heldAt, choosing) = (nil, Date(), true)
        case let .ornament(page, ornament): hold(ornament, of: page)
        case nil: return
        }
        StoryTips.change.invalidate(reason: .actionPerformed)
    }

    private func hold(_ ornament: Int, of page: Int) {
        let book = book, photos = page == 0 ? book.cover : book.pages[page - 1].photos
        guard photos.indices.contains(ornament + 1) else { return }
        (held, heldAt, choosing) = (photos[ornament + 1], Date(), true)
    }

    private func tap(_ point: CGPoint, in size: CGSize) {
        // Lifted after holding one.
        guard Date().timeIntervalSince(heldAt) > 1.5 else { return }
        guard let (page, ornament) = player.ornament(at: point, in: size) else { return player.shake() }
        // Under a sheet nothing trades places. The ornaments' one takes the one that's tapped.
        if choosing { return hold(ornament, of: page) }
        guard !player.flying, !covering, !styling else { return }
        StoryTips.play.invalidate(reason: .actionPerformed)
        if !reduceMotion { player.bring(ornament, of: page) }
        let book = book
        if page == 0 { words.swapCover(book, ornament: ornament) } else { words.swap(book.pages[page - 1], ornament: ornament) }
    }
}

/// Where the reader is in the book, and how shaken it is.
@MainActor
@Observable
final class StoryPlayer {
    @ObservationIgnored let renderer = StoryRenderer()
    @ObservationIgnored private var book: StoryBook?
    @ObservationIgnored private(set) var position = 0.0
    @ObservationIgnored private var speed = 0.0
    @ObservationIgnored private var stir = 0.0
    @ObservationIgnored private var grabbed: Double?
    @ObservationIgnored private var last: Double?
    @ObservationIgnored private var endSince: Double?
    @ObservationIgnored private let motion = CMMotionManager()
    /// The grid over it moves, and needs the phone's time more.
    @ObservationIgnored var scrolling = false { didSet { if scrolling != oldValue { hitches.watch(scrolling) } } }
    @ObservationIgnored private let hitches = StoryHitches()
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// What the book opens in, until it has blown clear.
    @ObservationIgnored private var storm: StoryStorm? = StoryStorm()
    @ObservationIgnored private var opened = CACurrentMediaTime()
    @ObservationIgnored private var slowest = 0.0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private var late = 0
    /// Nothing can be seen to swipe or tap yet.
    private var hidden: Bool { storm?.covers == true }
    var storming: Bool { storm != nil }
    /// The storm is over.
    private(set) var cleared = false
    /// An ornament on its way into the globe. The book stays as it was until it gets there.
    private struct Trip { var page: Int, ornament: Int, photo: String? = nil, next: StoryBook? = nil, left: Double, arrived: Double? = nil }
    @ObservationIgnored private var trip: Trip?
    var flying: Bool { trip != nil }
    /// Another photo for the globe in view. Snow whirls up over the one before, and settles once
    /// the new one is there.
    private struct Change { var next: StoryBook, photo: String, began: Double, swapped: Double? = nil }
    @ObservationIgnored private var changing: Change?
    private(set) var page = 0
    private var style: GlobeStyle { book?.style ?? StoryWords.load().style }
    /// The last page is out in the snow, whatever the globe stands on.
    var atEnd: Bool { book.map { page == $0.count - 1 } ?? false }

    var description: String {
        guard let book else { return "Storybook" }
        if page == 0 { return "\(book.title), \(book.dedication)" }
        if page == book.count - 1 { return book.letter }
        return "\(book.pages[page - 1].name). \(book.pages[page - 1].line)"
    }

    func open(_ book: StoryBook) async {
        self.book = book
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-story-page"), i + 1 < args.count, let n = Int(args[i + 1]) { page = min(max(n, 0), book.count - 1); position = Double(page) }
        #endif
        await renderer?.prepare(book, page: page)
    }

    /// Sends an ornament of this page to the globe; `change` then says what the book becomes.
    func bring(_ ornament: Int, of page: Int) { trip = Trip(page: page, ornament: ornament, left: CACurrentMediaTime()) }

    func change(to book: StoryBook) {
        if let going = trip, going.next == nil {
            trip?.next = book
            trip?.photo = going.page == 0 ? book.cover.first : book.pages[going.page - 1].main
        } else if let photo = inGlobe(book), let before = self.book, photo != inGlobe(before), before.style == book.style, !hidden {
            trip = nil
            // Tapping through photos, the snow stays up.
            let now = CACurrentMediaTime(), veil = veil(now)
            changing = Change(next: book, photo: photo, began: now - Self.rise * veil)
        } else {
            trip = nil
            if changing?.swapped == nil { changing = nil }
            self.book = book
        }
        renderer?.words(book)
        loading?.cancel()
        loading = Task { await renderer?.prepare(book, page: page) }
    }

    private func inGlobe(_ book: StoryBook) -> String? { page == 0 ? book.cover.first : book.pages.indices.contains(page - 1) ? book.pages[page - 1].main : nil }

    /// The photo whose Live Photo was asked for.
    @ObservationIgnored private var playing = ""

    private static let rise = 0.6, settle = 1.1
    /// How far the snow hides the photo that's changing, 0…1.
    private func veil(_ now: Double) -> Double {
        guard let changing else { return 0 }
        return changing.swapped.map { max(1 - (now - $0) / Self.settle, 0) } ?? min((now - changing.began) / Self.rise, 1)
    }

    private func exchange(_ now: Double) {
        guard let going = changing else { return }
        if let swapped = going.swapped { if now - swapped > Self.settle { changing = nil }; return }
        // A photo still coming from iCloud is waited for, but not for ever.
        guard now - going.began >= Self.rise, renderer?.stands(going.photo) == true || now - going.began > 12 else { return }
        book = going.next
        changing?.swapped = now
        stir = 1
        renderer?.shake()
    }

    // MARK: Looking closer at the tree

    /// Only the tree's page zooms, and only once it has stopped there.
    @ObservationIgnored private var zoom = StoryZoom()
    /// A pinch has been part of the touch that's down: its drag turns no page.
    @ObservationIgnored private var pinched = false
    @ObservationIgnored private var dragging = false
    private var zooms: Bool { atEnd && !hidden && abs(position - Double(page)) < 0.02 }
    private func spot(_ point: CGPoint, in size: CGSize) -> SIMD2<Double> { SIMD2(point.x / size.width - 0.5, (point.y - size.height / 2) / size.width) }
    func pinch(_ by: Double, at point: CGPoint, in size: CGSize) {
        guard zooms, size.width > 0 else { return }
        if grabbed != nil { position = Double(page); grabbed = nil }
        pinched = true
        zoom.pinch(by, about: spot(point, in: size), now: CACurrentMediaTime())
    }
    func unpinch(still: Bool) { zoom.release(now: CACurrentMediaTime(), still: still); if !dragging { pinched = false } }
    func tapTwice(_ point: CGPoint, in size: CGSize, still: Bool) {
        guard zooms, size.width > 0 else { return }
        zoom.tapTwice(at: spot(point, in: size), now: CACurrentMediaTime(), still: still)
    }
    func closer(_ closer: Bool, still: Bool) {
        guard zooms else { return }
        zoom.nudge(closer: closer, now: CACurrentMediaTime(), still: still)
    }

    func drag(_ share: Double, down: Double = 0) {
        guard let book, !hidden else { return }
        dragging = true
        if zooms, zoom.zoomed || zoom.pinching { return zoom.pan(SIMD2(share, down), now: CACurrentMediaTime()) }
        guard !pinched else { return }
        if grabbed == nil { grabbed = position }
        let wanted = (grabbed ?? 0) - share / StoryStage.spacing, end = Double(book.count - 1)
        // Gives a little past the ends.
        position = wanted < 0 ? wanted * 0.3 : wanted > end ? end + (wanted - end) * 0.3 : wanted
    }

    func release(_ share: Double, speed: CGSize = .zero, in size: CGSize = CGSize(width: 1, height: 1), still: Bool = false) {
        (pinched, dragging) = (false, false)
        zoom.release(velocity: SIMD2(speed.width, speed.height) / max(size.width, 1), now: CACurrentMediaTime(), still: still)
        guard let book, let from = grabbed else { return }
        grabbed = nil
        let step = share < -0.3 ? 1.0 : share > 0.3 ? -1.0 : 0
        page = Int(min(max(from.rounded() + step, 0), Double(book.count - 1)))
    }

    func turn(_ step: Int) {
        guard let book else { return }
        page = min(max(page + step, 0), book.count - 1)
    }

    func shake() {
        stir = 1
        renderer?.shake()
    }

    func watchForShakes(_ on: Bool) {
        guard on, motion.isDeviceMotionAvailable else { return motion.stopDeviceMotionUpdates() }
        motion.deviceMotionUpdateInterval = 1.0 / 60
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.userAcceleration, let r = data?.rotationRate else { return }
            let force = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            MainActor.assumeIsolated {
                if force > 0.9 { self?.stir = 1 }
                // The ornate globes hold real snow: it feels what the phone feels.
                self?.renderer?.feel(acceleration: SIMD3(a.x, a.y, a.z), turning: SIMD3(r.x, r.y, r.z))
            }
        }
    }

    /// Where the ornament in the air is now. Changes the book when it's in the globe.
    private func flight(_ now: Double) -> StoryStage.Flight? {
        guard let trip else { return nil }
        if let arrived = trip.arrived {
            guard now - arrived < StoryStage.Flight.back else { self.trip = nil; return nil }
            return .returning(trip.page, trip.ornament, after: now - arrived)
        }
        let s = now - trip.left
        // A photo still coming from iCloud is waited for, but not for ever.
        if s >= StoryStage.Flight.there, let next = trip.next, let photo = trip.photo, s > 12 || renderer?.stands(photo) == true {
            book = next
            self.trip?.arrived = now
            stir = 1
            renderer?.shake(after: StoryStage.Flight.back)   // once the other one is on its thread
            return .returning(trip.page, trip.ornament, after: 0)
        }
        return .going(trip.page, trip.ornament, after: s)
    }

    /// The page in view, and which of its ornaments is there.
    func ornament(at point: CGPoint, in size: CGSize) -> (page: Int, ornament: Int)? {
        guard let book, size.width > 0, !hidden else { return nil }
        let at = zoom.point(at: spot(point, in: size))
        let hit = StoryStage(book: book, height: size.height / size.width).ornament(at: (at.x, at.y), position: position)
        VoiceSessionController.appLog(String(format: "story_tap page=%.2f x=%.2f y=%.2f ornament=%d", position, point.x / size.width, point.y / size.width, hit?.ornament ?? -1))
        return hit
    }

    /// What can be held to change it.
    enum Part: Equatable { case globe, words, top, ornament(page: Int, Int) }
    func part(at point: CGPoint, in size: CGSize) -> Part? {
        if let hit = ornament(at: point, in: size) { return .ornament(page: hit.page, hit.ornament) }
        // Two fingers resting on the tree aren't holding anything.
        guard let book, size.width > 0, !hidden, !pinched, abs(position - Double(page)) < 0.1 else { return nil }
        let at = zoom.point(at: spot(point, in: size))
        return StoryStage(book: book, height: size.height / size.width).part(at: (at.x, at.y), page: page)
    }

    /// Moves the storm the book opens in along.
    private func weather(_ dt: Double, now: Double, still: Bool) {
        guard var storm else { return }
        let hid = storm.covers
        storm.step(dt, ready: book.map { renderer?.ready($0, page: page, now: now) ?? 0 } ?? 0, still: still)
        slowest = max(slowest, dt)
        if hid, !storm.covers {
            // The same wind shakes the globe.
            stir = 1
            renderer?.shake(after: 0.25)
            VoiceSessionController.appLog("story_open page=\(page) ms=\(Int((now - opened) * 1000)) slowest_frame_ms=\(Int(slowest * 1000))")
            slowest = 0
        }
        frames += 1
        if dt > 0.025 { late += 1 }
        if storm.over {
            let cost = (renderer?.stormCost ?? []).sorted()
            VoiceSessionController.appLog("story_clear slowest_frame_ms=\(Int(slowest * 1000)) frames=\(frames) late=\(late)" + (cost.isEmpty ? "" : String(format: " gpu_ms=%.1f worst=%.1f", cost[cost.count / 2] * 1000, cost[cost.count * 95 / 100] * 1000)))
        }
        self.storm = storm.over ? nil : storm
        if storm.over { cleared = true }
    }

    /// `still` (Reduce Motion): nothing falls or sways, and pages change at once.
    func draw(to pass: MTLRenderPassDescriptor, now: Double, height: Double, still: Bool) -> MTLCommandBuffer? {
        guard let renderer else { return nil }
        let flight = flight(now), gap = last.map { now - $0 } ?? 0
        let dt = min(max(gap, 0), 0.1), before = position
        last = now
        exchange(now)
        weather(dt, now: now, still: still)
        // Until the storm is about to clear, there's only the storm.
        guard let book, !hidden || renderer.ready(book, page: page, now: now) > 0.9 else {
            let globe = StoryStage(book: book ?? StoryBook(months: [], words: StoryWords.load()), height: height).place(at: position)
            return renderer.encode([], to: pass, height: height, storm: storm.map { ($0, globe, style, dt, still) })
        }
        if grabbed != nil || still {
            if still, grabbed == nil { position = Double(page) }
        } else if book.style == .classic {
            position += (Double(page) - position) * (1 - exp(-dt * 4.5))
        } else {
            // A globe has weight: it gathers speed and slows down.
            let pull = 5.5, off = position - Double(page), push = (speed + pull * off) * dt, k = exp(-pull * dt)
            position = Double(page) + (off + push) * k
            speed = (speed - pull * push) * k
        }
        if abs(Double(page) - position) < 0.0005 { position = Double(page) }
        // The Live Photo of the page that was turned to.
        if grabbed == nil, storm == nil, changing?.swapped != nil || changing == nil {
            let wanted = book.moves && !still ? inGlobe(book) : nil, key = (wanted ?? "") + book.style.rawValue
            if key != playing { playing = key; renderer.play(book, page: wanted == nil ? nil : page) }
        }
        // Moving along shakes the globes a little.
        stir = max(stir * exp(-dt / 1.1), min(1, abs(position - before) / max(dt, 0.001) * 0.8))
        let atEnd = position > Double(book.count) - 1.5
        endSince = atEnd ? (endSince ?? now) : nil
        if grabbed != nil, dt > 0 { speed = min(max((position - before) / dt, -3), 3) }
        let stage = StoryStage(book: book, height: height, flight: still ? nil : flight)
        var draws = stage.draws(at: position, t: still ? 0 : now.truncatingRemainder(dividingBy: 10_000), stir: still ? 0 : stir,
                                sinceEnd: still ? 100 : endSince.map { now - $0 } ?? 0) { renderer.shown($0, now: now) }
        // Closer to the tree, if the reader has gone closer; back to the whole page on leaving it.
        zoom.half = height / 2
        if zooms { zoom.step(now) } else if zoom != StoryZoom(half: height / 2) { zoom.reset(); renderer.drop("scene-detail") }
        if zoom.fine > 0, StoryTrim.fine, !renderer.has("scene-detail") { Task { await renderer.load("scene-detail") { StoryTrim.detail() } } }
        draws = zoom.apply(draws, detail: StoryTrim.tree?.detail.map { SIMD4($0[0], $0[1], $0[2], $0[3]) }, shown: renderer.shown("scene-detail", now: now))
        var moment = stage.moment(at: position)
        let veil = StoryStage.ease(veil(now))
        if let mist = moment?.turn.mist { moment?.turn.mist = max(mist, veil) }
        if let clear = moment?.turn.clear { moment?.turn.clear = clear * (1 - veil) }
        return renderer.encode(draws, to: pass, height: height, globe: moment.map { ($0, stage, still ? 0 : dt, now, nil) },
                               storm: storm.map { ($0, stage.place(at: position), style, dt, still) })
    }
}

/// Counts the frames the screen missed while a grid scrolled, for the log.
@MainActor
final class StoryHitches: NSObject {
    private var link: CADisplayLink?, last = 0.0, frames = 0, late = 0, worst = 0.0, began = 0.0

    func watch(_ on: Bool) {
        link?.invalidate()
        link = nil
        if on {
            (last, frames, late, worst, began) = (0, 0, 0, 0, CACurrentMediaTime())
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link?.add(to: .main, forMode: .common)
        } else if frames > 20 {
            VoiceSessionController.appLog(String(format: "story_scroll frames=%d late=%d worst_ms=%.0f s=%.1f", frames, late, worst * 1000, CACurrentMediaTime() - began))
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        let gap = link.timestamp - last
        frames += 1
        worst = max(worst, gap)
        // Longer than two frames at 60.
        if gap > 0.025 { late += 1 }
    }
}

private struct StoryMetalView: UIViewRepresentable {
    let player: StoryPlayer
    let paused: Bool
    /// Something else is being looked at too: a lighter picture.
    let calm: Bool
    let still: Bool

    func makeCoordinator() -> Coordinator { Coordinator(player) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: player.renderer?.device)
        view.colorPixelFormat = StoryRenderer.format
        view.preferredFramesPerSecond = 60
        // Clear until the storm is drawn, so what's behind it shows and not black.
        view.isOpaque = false
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.still = still
        context.coordinator.calm = calm
        view.isPaused = paused
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let player: StoryPlayer
        var still = false, calm = false
        init(_ player: StoryPlayer) { self.player = player }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            let size = view.drawableSize, calm = calm && !player.storming, rate = calm && player.scrolling ? 30 : 60
            if view.preferredFramesPerSecond != rate { view.preferredFramesPerSecond = rate }
            player.renderer?.calm = calm
            guard size.width > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let commands = player.draw(to: pass, now: CACurrentMediaTime(), height: size.height / size.width, still: still) else { return }
            commands.present(drawable)
            commands.commit()
        }
    }
}

/// Every word in the book.
private struct StoryWordsView: View {
    @Binding var words: StoryWords
    let book: StoryBook
    /// Opened at this month's line.
    let page: StoryPage?
    @State private var path: [Date]
    @Environment(\.dismiss) private var dismiss

    init(words: Binding<StoryWords>, book: StoryBook, page: StoryPage?) {
        (_words, self.book, self.page) = (words, book, page)
        _path = State(initialValue: page.map { [$0.start] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section("Cover") {
                    TextField("Title", text: $words.title)
                    TextField("For", text: $words.dedication, axis: .vertical)
                }
                Section("Months") {
                    ForEach(book.pages, id: \.start) { page in
                        NavigationLink(value: page.start) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.name)
                                Text(page.line).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Letter on the Last Page") {
                    TextField("Letter", text: $words.letter, axis: .vertical).lineLimit(4...12)
                }
            }
            .navigationTitle("Words")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Date.self) { start in
                if let page = book.pages.first(where: { $0.start == start }) {
                    StoryLineView(page: page, line: line(page))
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func line(_ page: StoryPage) -> Binding<String> {
        let key = StoryWords.key(page.start)
        return Binding { words.lines[key] ?? StoryWords.lines[page.month - 1] } set: { words.lines[key] = $0 }
    }
}

/// One month's line: write it, or say what happened and have one suggested on the phone.
private struct StoryLineView: View {
    let page: StoryPage
    @Binding var line: String
    @State private var notes = ""
    @State private var suggestion: String?
    @State private var writing = false
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                TextField("Line", text: $line, axis: .vertical)
            } header: {
                Text("On the Page")
            }
            if StoryWriter.available {
                Section {
                    TextField("What was happening?", text: $notes, axis: .vertical).lineLimit(2...6)
                    Button(writing ? "Writing…" : suggestion == nil ? "Suggest a Line" : "Suggest Another") { suggest() }
                        .disabled(writing || notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let suggestion {
                        Text(suggestion).italic()
                        Button("Use This Line") { line = suggestion }
                    }
                } header: {
                    Text("Help Me Write")
                } footer: {
                    Text(failed ? "That didn’t work. Try again in other words." : "Written on your iPhone. Your notes aren’t sent anywhere.")
                }
            }
        }
        .navigationTitle(page.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func suggest() {
        writing = true
        failed = false
        Task {
            do { suggestion = try await StoryWriter.line(month: page.name, notes: notes) } catch { failed = true }
            writing = false
        }
    }
}

/// Makes the video, plays it, and shares it.
private struct StoryFilmSheet: View {
    let book: StoryBook
    let renderer: StoryRenderer
    @State private var progress = 0.0
    @State private var film: URL?
    @State private var player: AVPlayer?
    @State private var problem: String?
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let film, let player {
                    VStack {
                        VideoPlayer(player: player).clipShape(RoundedRectangle(cornerRadius: 12))
                        ShareLink(item: film) { Label("Share Video", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityIdentifier("story-share-video")
                    }
                    .padding()
                } else if let problem {
                    ContentUnavailableView {
                        Label("No Video Yet", systemImage: "film")
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try Again") { self.problem = nil; attempt += 1 }
                    }
                } else {
                    ProgressView(value: progress) {
                        Text("Making your video")
                    } currentValueLabel: {
                        Text("Keep \(Agent.name) open. It’s made on your iPhone.")
                    }
                    .padding(40)
                }
            }
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(film == nil ? "Cancel" : "Done") { dismiss() } } }
        }
        .interactiveDismissDisabled(film == nil && problem == nil)
        .task(id: attempt) { await make() }
        .onDisappear { player?.pause() }
    }

    private func make() async {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let started = Date()
        do {
            await renderer.prepare(book) { progress = $0 * 0.1 }
            await renderer.gather(book) { progress = 0.1 + $0 * 0.1 }
            let url = try await StoryFilm.make(book, with: renderer) { progress = 0.2 + $0 * 0.8 }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            VoiceSessionController.appLog("story_film pages=\(book.count) ms=\(Int(Date().timeIntervalSince(started) * 1000)) bytes=\(size)")
            player = AVPlayer(url: url)
            film = url
            player?.play()
        } catch is CancellationError {
        } catch {
            VoiceSessionController.appLog("story_film failed \(error)")
            problem = error.localizedDescription
        }
    }
}
