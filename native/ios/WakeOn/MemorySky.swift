import SwiftUI

/// The sky behind the home screen: an afternoon in light mode and a moonlit night in dark mode,
/// after the render portfolio's Hanafubuki Anime, with a few clouds drifting low along the
/// horizon and nothing where the memories float. With no memories yet this and the orb are the
/// whole picture. The clouds are drawn by scripts/make-memory-clouds.py.
struct MemorySky: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Colours top to bottom, and the pale clearing round the orb.
    static let colors = [color(0x6F97CF, 0x050920), color(0xA3BDDD, 0x101A3E),
                         color(0xDCE4EE, 0x223A6B), color(0xF6E6D0, 0x34487C)]
    static let gradient = LinearGradient(stops: zip(colors, [0, 0.42, 0.8, 1]).map { .init(color: $0, location: $1) },
                                         startPoint: .top, endPoint: .bottom)
    static let clearing = color(0xF4F8FC, 0x8098D8)
    /// Multiplies the pictures, so they belong to the light round them.
    static let pictureLight = color(0xFFFFFF, 0xA9B6E6)

    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    struct Bank {
        var image: Int
        /// Share of the screen's width, and how far down its middle sits.
        var width: Double, y: Double
        var opacity: Double
        /// Points a second, and where on its way across it starts (0…1).
        var speed: Double, start: Double
    }

    /// Far ones first: smaller, fainter and slower, sunk in the haze.
    static let banks = [
        Bank(image: 1, width: 0.75, y: 0.80, opacity: 0.45, speed: 1.6, start: 0.10),
        Bank(image: 2, width: 0.62, y: 0.84, opacity: 0.50, speed: 2.0, start: 0.62),
        Bank(image: 0, width: 1.05, y: 0.89, opacity: 0.75, speed: 3.2, start: 0.36),
        Bank(image: 2, width: 1.25, y: 0.955, opacity: 0.9, speed: 4.6, start: 0.88),
        Bank(image: 1, width: 1.45, y: 0.985, opacity: 0.95, speed: 5.6, start: 0.40),
    ]

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
                let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Self.gradient
                    ForEach(Self.banks.indices, id: \.self) { index in
                        let bank = Self.banks[index], width = bank.width * proxy.size.width
                        Image("MemoryBank\(bank.image)")
                            .resizable().scaledToFit()
                            .frame(width: width)
                            .opacity(bank.opacity)
                            .position(x: Self.x(bank, at: t, across: proxy.size.width), y: bank.y * proxy.size.height)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Drifts right, and comes back in from the left once it's wholly out of sight.
    static func x(_ bank: Bank, at t: Double, across screen: Double) -> Double {
        let width = bank.width * screen, way = screen + width
        return (bank.start * way + bank.speed * t).truncatingRemainder(dividingBy: way) - width / 2
    }
}
