import CoreMotion
import MetalKit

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
    /// The glass over the scene is moving.
    @ObservationIgnored var easing = StoryEasing()
    @ObservationIgnored private let slides = StoryHitches()
    /// `what`: for the log, which says how smoothly it went.
    func glassMoves(_ what: String) {
        easing.begin(CACurrentMediaTime())
        slides.time("story_slide \(what)", for: StoryEasing.length) { [weak self] in self?.renderer?.spent ?? 0 }
    }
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
    /// Without the globe, for the gift box to stand in its place.
    @ObservationIgnored var bare = false
    /// Words that aren't drawn because they're being written, or something else is said there.
    @ObservationIgnored var hushed: String?
    @ObservationIgnored private var quiet: [String: Double] = [:]
    /// The cover's ornaments are let down on their threads as they come.
    @ObservationIgnored var dropping = false
    @ObservationIgnored private var hung: [String: Double] = [:]

    /// The key of a page's words.
    static func words(_ book: StoryBook, _ page: Int) -> String { page == 0 ? "cover" : book.pages.indices.contains(page - 1) ? "line-\(book.pages[page - 1].month)" : "letter" }

    /// How far above its place each still is, `s` seconds after its photo came.
    private func above(_ book: StoryBook, now: Double, still: Bool) -> [String: Double] {
        guard dropping, !still else { return [:] }
        return book.cover.dropFirst().reduce(into: [:]) { above, photo in
            guard renderer?.has("small-\(photo)") == true else { above[photo] = 3; return }
            let s = now - (hung[photo] ?? now)
            if hung[photo] == nil { hung[photo] = now }
            above[photo] = 1.1 * exp(-4 * s) * (1 + 4 * s)
        }
    }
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
    enum Part: Equatable { case globe, stand, words, top, ornament(page: Int, Int) }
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
        for key in Set(quiet.keys).union(hushed.map { [$0] } ?? []) {
            let next = (quiet[key] ?? 0) + (key == hushed ? 1 : -1) * dt / 0.25
            quiet[key] = next <= 0 && key != hushed ? nil : min(next, 1)
        }
        let quiet = quiet
        let stage = StoryStage(book: book, height: height, flight: still ? nil : flight, bare: bare, above: above(book, now: now, still: still))
        var draws = stage.draws(at: position, t: still ? 0 : now.truncatingRemainder(dividingBy: 10_000), stir: still ? 0 : stir,
                                sinceEnd: still ? 100 : endSince.map { now - $0 } ?? 0) { renderer.shown($0, now: now) * (1 - (quiet[$0] ?? 0)) }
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

/// The scene and the glass moving over it want the GPU at once: drawn at 60 frames a second under it,
/// an iPhone 17 Pro missed 4 to 10 of the 42 frames the drawer slides in, and 0 to 1 with the scene
/// at half that. A lighter picture didn't help.
struct StoryEasing {
    static let length = 0.7
    private var until = -Double.infinity, turn = 0

    mutating func begin(_ now: Double) { until = now + Self.length }
    func on(_ now: Double) -> Bool { now < until }
    /// Whether the scene leaves this frame as the last one was.
    mutating func skips(_ now: Double) -> Bool {
        guard on(now) else { turn = 0; return false }
        turn += 1
        return !turn.isMultiple(of: 2)
    }
}

/// Counts the frames the screen missed while a grid scrolled or the drawer slid, for the log.
@MainActor
final class StoryHitches: NSObject {
    private var link: CADisplayLink?, last = 0.0, frames = 0, late = 0, worst = 0.0, began = 0.0

    /// Watches something that takes this long.
    func time(_ what: String, for seconds: Double, spent: @escaping () -> Double) {
        watch(true)
        let mine = began
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            // Another began before this one was over.
            if began == mine { watch(false, what: what, more: String(format: " gpu_ms=%.1f", spent() * 1000)) }
        }
    }

    func watch(_ on: Bool, what: String = "story_scroll", more: String = "") {
        link?.invalidate()
        link = nil
        if on {
            (last, frames, late, worst, began) = (0, 0, 0, 0, CACurrentMediaTime())
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link?.add(to: .main, forMode: .common)
        } else if frames > 5 {
            VoiceSessionController.appLog(what + String(format: " frames=%d late=%d worst_ms=%.0f s=%.1f", frames, late, worst * 1000, CACurrentMediaTime() - began) + more)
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

