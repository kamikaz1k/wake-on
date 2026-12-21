import AVKit
import SwiftUI

/// The book being made into a video to send: it's wrapped, month by month.
@MainActor
@Observable
final class StoryGift {
    private(set) var progress = 0.0
    private(set) var film: URL?
    private(set) var problem: String?
    /// The renderer is busy with it, and can't draw the scene as well.
    private(set) var filming = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func wrap(_ book: StoryBook, with renderer: StoryRenderer) {
        task?.cancel()
        (progress, film, problem) = (0, nil, nil)
        task = Task { await make(book, renderer) }
    }

    func unwrap() {
        task?.cancel()
        task = nil
        (progress, film, problem, filming) = (0, nil, nil, false)
    }

    private func make(_ book: StoryBook, _ renderer: StoryRenderer) async {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let started = Date()
        do {
            // The box comes down first.
            try await Task.sleep(for: .seconds(1.2))
            await renderer.prepare(book) { progress = $0 * 0.1 }
            await renderer.gather(book) { progress = 0.1 + $0 * 0.1 }
            try Task.checkCancellation()
            filming = true
            let url = try await StoryFilm.make(book, with: renderer) { progress = 0.2 + $0 * 0.8 }
            try Task.checkCancellation()
            filming = false
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            VoiceSessionController.appLog("story_film pages=\(book.count) ms=\(Int(Date().timeIntervalSince(started) * 1000)) bytes=\(size)")
            progress = 1
            film = url
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            filming = false
            VoiceSessionController.appLog("story_film failed \(error)")
            problem = error.localizedDescription
        }
    }
}

/// The box it's in, standing where the globe stood.
struct StoryBox: View {
    /// The screen's.
    let size: CGSize
    let open: (() -> Void)?

    var body: some View {
        let width = size.width * 1.077, height = width * 1.316
        Button { open?() } label: {
            Image("GiftBox").resizable().frame(width: width, height: height)
                .mask { LinearGradient(stops: [.init(color: .black, location: 0.93), .init(color: .clear, location: 0.99)], startPoint: .top, endPoint: .bottom) }
                .contentShape(Rectangle().inset(by: width * 0.1))
        }
        .buttonStyle(StoryPress())
        .disabled(open == nil)
        // The box's lower edge is 0.914 down the picture; it stands a little nearer than the globe did.
        .position(x: size.width / 2, y: size.height / 2 + size.width * 0.645 + height * (0.5 - 0.914))
        .accessibilityLabel("Gift box")
        .accessibilityHint(open == nil ? "" : "Plays the video")
        .accessibilityIdentifier("story-box")
    }
}

/// The video in the system's own player, full screen, with its own Close button.
final class StoryWatch: AVPlayerViewController {
    private var closed: () -> Void = {}

    static func present(_ film: URL, closed: @escaping () -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return closed() }
        while let next = top.presentedViewController { top = next }
        let watch = StoryWatch()
        watch.player = AVPlayer(url: film)
        watch.closed = closed
        // Over the book and not in its place: it would count as closed, and unwrap the box.
        watch.modalPresentationStyle = .overFullScreen
        top.present(watch, animated: true) { watch.player?.play() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        player?.pause()
        closed()
    }
}
