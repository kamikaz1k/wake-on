import SwiftUI

/// The blizzard the book opens in. It's there from the first frame, while the pictures load behind
/// it. Then it's blown clear the way the snow in a globe is: a turn of wind round the globe carries
/// it outwards, and what's left of it falls.
struct StoryStorm {
    private struct Flake { var at: SIMD2<Double>, speed: SIMD2<Double>, distance: Double, real: Double, seed: Double }
    private var flakes: [Flake]
    private var time = 0.0
    /// How long it has been blowing clear, once it has begun to.
    private(set) var clearing: Double?
    /// How much of what it hides is there, 0…1: a warm light comes up behind it.
    private var light = 0.0

    /// Seconds until nothing is left of it.
    static let clears = 3.8
    /// The shortest it lasts before it clears, so it's a storm and not a flash; and the longest,
    /// for a photo that doesn't come from iCloud.
    static let least = 1.3, most = 9.0
    /// Where the lens is focused in the storm: among the far flakes.
    private static let focus = 1.7
    /// It turns round where the globe is.
    static let middle = SIMD2(0.0, 0.12)

    init(flakes count: Int = 1000) {
        flakes = (0..<count).map { i in
            let n = Double(i), far = StoryStage.hash(n + 0.7), large = StoryStage.hash(n + 5)
            let at = SIMD2<Double>(1.5 * (StoryStage.hash(n * 1.3) - 0.5), 2.6 * (StoryStage.hash(n * 2.1 + 9) - 0.5))
            // Most are far. A few pass right by the lens, large and soft.
            let distance: Double = i % 16 == 0 ? 0.42 + 0.3 * far : 0.8 + 2.0 * far.squareRoot()
            return Flake(at: at, speed: .zero, distance: distance, real: 0.0028 + 0.0070 * large * large * large, seed: StoryStage.hash(n * 3.7 + 1))
        }
    }

    /// Nothing behind it can be seen yet.
    var covers: Bool { clearing == nil }
    var over: Bool { (clearing ?? 0) >= Self.clears }

    /// `ready`: how much of the page behind is there, 0…1. `still` (Reduce Motion): no wind; it only fades.
    mutating func step(_ dt: Double, ready: Double, height: Double, still: Bool) {
        time += dt
        light += (min(max(ready, 0), 1) - light) * (1 - exp(-dt * 2.5))
        if let since = clearing { clearing = since + dt * (still ? 4 : 1) }
        else if ready >= 1 && time > Self.least || time > Self.most { clearing = 0 }
        guard !still else { return }
        let half = height / 2, since = clearing ?? 0, going = StoryStage.ease(since / 0.7), gust = 1.15 + 0.35 * sin(time * 1.7) + 0.2 * sin(time * 3.1 + 1)
        // The turn of wind that opens it: quick, then spent.
        let turn = 2.3 * going * exp(-max(0, since - 0.5) / 0.8)
        let storm = SIMD2<Double>(-0.62 * gust, 0.30 + 0.10 * gust) * (1 - going)
        for i in flakes.indices {
            var f = flakes[i]
            // Eddies: the same curl everywhere, so neighbours go together.
            let px: Double = f.at.x * 4.2 + time * 0.9, py: Double = f.at.y * 4.2 + time * 0.5 + f.distance
            let across: Double = cos(py + 1.3 * sin(px * 0.6)), down: Double = sin(px * 1.1 + 0.8 * cos(py * 0.7))
            let calm: Double = 0.16 * (1 - 0.6 * going)
            var wind = storm
            wind.x += across * calm
            wind.y += down * calm + (0.16 + 0.10 * f.seed) * going
            let from = f.at - Self.middle, r: Double = max((from * from).sum().squareRoot(), 0.08)
            wind.x += (0.75 * from.y + 0.80 * from.x) / r * turn
            wind.y += (0.80 * from.y - 0.75 * from.x) / r * turn
            let follow: Double = 1 - exp(-dt * (3.5 + 3 * f.seed))
            f.speed += (wind / f.distance - f.speed) * follow
            f.at += f.speed * dt
            if clearing == nil {
                // It never ends: what's blown out of one side comes in at the other.
                let wide = 0.75, tall = half + 0.2
                if f.at.x < -wide { f.at.x += 2 * wide } else if f.at.x > wide { f.at.x -= 2 * wide }
                if f.at.y < -tall { f.at.y += 2 * tall } else if f.at.y > tall { f.at.y -= 2 * tall }
            }
            flakes[i] = f
        }
    }

    /// Over everything else. `style`: whose room is behind it.
    func draws(height: Double, style: GlobeStyle, still: Bool) -> [StoryDraw] {
        let half = height / 2, since = clearing ?? 0, share = min(since / Self.clears, 1)
        func draw(_ kind: StorySprite.Kind, _ at: SIMD2<Double>, _ size: SIMD2<Double>, turn: Double = 0, alpha: Double, color: SIMD3<Float>, param: Double = 0, extra: SIMD4<Float> = .zero) -> StoryDraw {
            StoryDraw(sprite: StorySprite(place: SIMD4(Float(at.x), Float(at.y), Float(size.x), Float(size.y)), look: SIMD4(Float(turn), kind.rawValue, Float(alpha), Float(param)),
                                          color: SIMD4(color, 1), clip: SIMD4(Float(Self.middle.x), Float(Self.middle.y), 0, 0), extra: extra), texture: nil)
        }
        let alpha = still ? 1 - StoryStage.ease(share) : 1 - StoryStage.ease((share - 0.55) / 0.35)
        var out: [StoryDraw] = []
        if alpha > 0 {
            out.append(draw(.storm, .zero, SIMD2(0.5, half), alpha: alpha, color: Self.air(style), param: still ? 0 : since,
                            extra: SIMD4(still ? 0 : Float(time), Float(half), Float(light), 0)))
        }
        guard !still else { return out }
        let left = 1 - StoryStage.ease((share - 0.55) / 0.45)
        for f in flakes where abs(f.at.x) < 0.62 && abs(f.at.y) < half + 0.12 {
            // Its size and its blur come from how far it is; its length from how fast it goes.
            let spread = StoryLens.spread(at: f.distance / Self.focus), r = StoryLens.size(f.real, at: f.distance) + 0.7 * spread
            let speed = (f.speed * f.speed).sum().squareRoot(), long = r + speed * 0.010
            let faint = min(1, 0.0075 / r) * r / long
            out.append(draw(.snow, f.at, SIMD2(r, long), turn: -atan2(f.speed.x, f.speed.y), alpha: min(0.95, 0.12 + faint) * left, color: SIMD3(0.97, 0.985, 1)))
        }
        return out
    }

    /// About the same, for the moment before anything is drawn.
    static let sky = Color(red: 0.53, green: 0.57, blue: 0.66)

    /// The air of the storm: dusk, with something of the room it clears to.
    static func air(_ style: GlobeStyle) -> SIMD3<Float> {
        switch style {
        case .ormolu: SIMD3(0.60, 0.65, 0.74)
        case .hearth: SIMD3(0.56, 0.60, 0.69)
        case .palace: SIMD3(0.46, 0.58, 0.78)
        case .delft: SIMD3(0.70, 0.78, 0.87)
        case .classic: SIMD3(0.43, 0.55, 0.76)
        }
    }
}
