import SwiftUI
import TipKit

/// What can be done in the book, said once and one at a time: the next waits until the one before
/// has been tried or closed.
enum StoryTips {
    struct Turn: Tip {
        @Parameter static var ready: Bool = false
        var title: Text { Text("Swipe to Turn the Page") }
        var message: Text? { Text("Shake your iPhone to make it snow.") }
        var image: Image? { Image(systemName: "hand.draw") }
        var rules: [Rule] { #Rule(Self.$ready) { $0 } }
    }
    struct Play: Tip {
        @Parameter static var ready: Bool = false
        var title: Text { Text("Tap an Ornament") }
        var message: Text? { Text("Its photo trades places with the one in the globe.") }
        var image: Image? { Image(systemName: "hand.tap") }
        var rules: [Rule] { #Rule(Self.$ready) { $0 } }
    }
    struct Change: Tip {
        @Parameter static var ready: Bool = false
        var title: Text { Text("Hold Anything to Change It") }
        var message: Text? { Text("The globe, its stand, an ornament, or the words. It’s all under Edit too.") }
        var image: Image? { Image(systemName: "hand.point.up.left") }
        var rules: [Rule] { #Rule(Self.$ready) { $0 } }
    }
    static let turn = Turn(), play = Play(), change = Change()

    @MainActor private static var begun = false
    @MainActor static func begin() {
        guard !begun else { return }
        begun = true
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-no-tips") { Tips.hideAllTipsForTesting() }
        if ProcessInfo.processInfo.arguments.contains("-new-tips") { try? Tips.resetDatastore() }
        #endif
        try? Tips.configure([.displayFrequency(.immediate)])
    }
}

/// Over the stand, clear of the ornaments, the globe and the words they speak of.
struct StoryTipsView: View {
    let ready: Bool

    var body: some View {
        VStack {
            Spacer()
            TipView(StoryTips.turn)
            TipView(StoryTips.play)
            TipView(StoryTips.change)
        }
        .padding(.horizontal)
        .padding(.bottom, 206)
        .onChange(of: ready, initial: true) { if ready { StoryTips.Turn.ready = true } }
        .task { for await status in StoryTips.turn.statusUpdates { if case .invalidated = status { StoryTips.Play.ready = true } } }
        .task { for await status in StoryTips.play.statusUpdates { if case .invalidated = status { StoryTips.Change.ready = true } } }
    }
}
