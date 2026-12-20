import Foundation
import simd

/// A page turning the globe, by how far along the turn is. `yaw`: the stand and the glass, in
/// radians, once round a page. `sway`: the scene inside, which leaves a little to one side and
/// comes back from the other. `mist`: 0…1, the fine snow whirled up, most half way round.
/// `clear`: how much of the photo and its people is there, 1…0: they go into the mist and the
/// next come out of it.
struct GlobeTurn: Equatable {
    var yaw = 0.0, sway = 0.0, mist = 0.0, clear = 1.0
}

/// How the globe is held, and the liquid in it. Lengths are in ball radii (a 100 mm globe), so
/// gravity is 196. Ported from scripts/globes/src/07_sim.js and 09_app.js.
struct GlobeMotion {
    typealias V = SIMD3<Double>
    static let gravity = 196.0
    /// Height of the ball's centre.
    let center0: Double
    private(set) var q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    /// How what stands in the ball is turned. It floats: a page turns the stand and the glass
    /// right round, and the scene only sways.
    private(set) var inside = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    private(set) var pos = V.zero, center: V
    private var vel = V.zero, tilt = SIMD2<Double>.zero, tiltV = SIMD2<Double>.zero
    private var lastQ: (glass: simd_quatd, inside: simd_quatd)?, lastCenter: V, lastV = V.zero, smoothed = V.zero
    private var shakeAt: Double?
    private var liquid = Liquid()
    /// The phone's own movement: acceleration in g, turning in radians a second.
    var phone = (acceleration: V.zero, turning: V.zero)

    init(center: Double) { center0 = center; self.center = V(0, center, 0); lastCenter = self.center }

    mutating func shake(after wait: Double = 0) { if shakeAt == nil { shakeAt = -wait } }
    var shaking: Bool { shakeAt != nil }

    /// Standing still, for Reduce Motion: the page still has to face you.
    mutating func rest(_ turn: GlobeTurn) {
        (q, inside) = (simd_quatd(angle: turn.yaw, axis: V(0, 1, 0)), simd_quatd(angle: turn.sway, axis: V(0, 1, 0)))
        (pos, vel, center) = (.zero, .zero, V(0, center0, 0))
        (tilt, tiltV, shakeAt, lastQ, lastCenter, lastV) = (.zero, .zero, nil, nil, center, .zero)
    }

    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

    mutating func step(_ dt: Double, _ turn: GlobeTurn) -> [SIMD4<Float>] {
        var wanted = V.zero, lean = SIMD2<Double>.zero, twist = 0.0
        if let t = shakeAt {
            // A hand picking it up, swirling and rocking it, and putting it down.
            let env = Self.smooth(0, 0.14, t) * (1 - Self.smooth(1.12, 1.42, t)), lift = Self.smooth(0, 0.2, t) * (1 - Self.smooth(1.2, 1.55, t)), a = 2 * .pi * 2.7 * t
            wanted = V(0.30 * env * cos(a), 0.46 * lift + 0.06 * env * sin(2 * a + 0.5), 0.20 * env * sin(a))
            lean = SIMD2(0.20 * env * sin(a * 0.83 + 0.2), 0.30 * env * sin(a + 0.9))
            twist = 0.38 * env * sin(a * 0.5)
            shakeAt = t + dt > 1.8 ? nil : t + dt
        }
        let w = shakeAt == nil ? 16.0 : 34
        vel += (-2 * w * vel - w * w * (pos - wanted)) * dt
        pos += vel * dt
        tiltV += (-2 * w * tiltV - w * w * (tilt - lean)) * dt
        tilt += tiltV * dt
        if pos.y < 0 { pos.y = 0; if vel.y < 0 { vel.y *= -0.25 } }
        let tip = simd_quatd(angle: tilt.y, axis: V(0, 0, 1)) * simd_quatd(angle: tilt.x, axis: V(1, 0, 0))
        q = simd_normalize(tip * simd_quatd(angle: turn.yaw + twist, axis: V(0, 1, 0)))
        inside = simd_normalize(tip * simd_quatd(angle: turn.sway + twist, axis: V(0, 1, 0)))
        center = pos + tip.act(V(0, center0, 0))
        func spin(_ now: simd_quatd, _ before: simd_quatd) -> V { let d = now * before.inverse; return d.imag * (d.real < 0 ? -2 : 2) / dt }
        let glass = lastQ.map { spin(q, $0.glass) } ?? .zero, frame = lastQ.map { spin(inside, $0.inside) } ?? .zero
        let v = (center - lastCenter) / dt
        smoothed = simd_mix(smoothed, (v - lastV) / dt, V(repeating: 0.5))
        // The hand is never quite still; that isn't a shake.
        let felt = simd_length(phone.acceleration), push = felt > 0.06 ? phone.acceleration * ((felt - 0.06) / felt) * Self.gravity : .zero
        var acc = smoothed + push
        if simd_length(acc) > 900 { acc *= 900 / simd_length(acc) }
        (lastQ, lastCenter, lastV) = ((q, inside), center, v)
        return liquid.step(dt, spin: glass + phone.turning, frame: frame + phone.turning, acc: acc, gust: turn.mist, inverse: inside.inverse)
    }

    /// A few numbers instead of a fluid: eight shells that lag the glass, the circulation their
    /// lag drives (tea leaves), a dipole from jolts, shed vortices, and how lively the eddies are.
    private struct Liquid {
        struct Vortex { var c = V.zero, g = V.zero, size = 0.3, life = 1.0 }
        var shells = [V](repeating: .zero, count: 8), hill = V.zero, vortices = [Vortex](repeating: Vortex(), count: 8)
        var large = 0.0, small = 0.0, off1 = V(3, 7, 11), off2 = V(13, 5, 2), wait = 0.0, time = 0.0, lastSpin = V.zero, frame = 0.0
        var seed: UInt32 = 4242

        mutating func random() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed >> 8) / Double(1 << 24) }
        mutating func direction() -> V {
            let v = V(random() * 2 - 1, random() * 2 - 1, random() * 2 - 1), l = simd_length(v)
            return l > 1e-6 ? v / l : V(0, 1, 0)
        }

        /// `spin`: how the glass turns, which is what drags the liquid round. `frame`: how the
        /// scene inside turns, which is where the snow is kept and drawn. Returns the rows of
        /// `GlobeF` in GlobeShaders.metal, in the scene's frame. `gust`: 0…1, the weather a page
        /// turning brings, however slowly a finger turns it.
        mutating func step(_ dt: Double, spin: V, frame scene: V, acc: V, gust: Double, inverse: simd_quatd) -> [SIMD4<Float>] {
            time += dt; frame = (frame + 1).truncatingRemainder(dividingBy: 4096)
            let up = V(0, 1, 0), push = simd_cross(up, acc) * 0.10, old = shells
            var stirred = 0.0
            for i in 0..<8 {
                let r = (Double(i) + 0.5) / 8, lag = old[i] - spin, speed = simd_length(lag), rate = 1 / (4.2 + (0.9 - 4.2) * r * r * r) + 0.05 * speed
                let inner = old[max(i - 1, 0)], outer = i == 7 ? spin : old[i + 1]
                var pull: V = (inner + outer - old[i] * 2) * 1.3
                pull -= lag * rate
                pull += push * (0.4 + 0.6 * r)
                shells[i] = old[i] + pull * dt
                stirred += speed * speed * rate * r * r * 0.05
            }
            let jolt = simd_length(acc)
            stirred += jolt * 0.004 + gust * 0.5
            large += dt * (stirred - large / 2.6)
            small += dt * (0.7 * stirred + 0.45 * large / 2.6 - small / 0.95)
            let a1 = min(large.squareRoot(), 2.2), a2 = min(small.squareRoot(), 2.2), drift = dt * (0.12 + 1.2 * (a1 + a2))
            off1 += V(0.9, 0.5, -0.7) * drift
            off2 += V(-1.3, 1.1, 0.8) * drift
            hill = hill * exp(-dt / 1.1) - inverse.act(acc) * 0.004 * dt
            if simd_length(hill) > 1.2 { hill *= 1.2 / simd_length(hill) }
            let mean = shells.reduce(.zero, +) / 8, mf = simd_length(mean), mg = simd_length(spin), axis = mf > mg ? mean : spin
            let along = simd_normalize(inverse.act(simd_length(axis) > 1e-5 ? axis : up))
            let circulation = min(max(-0.11 * (mf - mg) * (0.5 * (mf + mg)).squareRoot(), -0.7), 0.7)
            let jerk = simd_length(spin - lastSpin) / dt * 0.02 + jolt / GlobeMotion.gravity
            lastSpin = spin
            wait -= dt
            if jerk > 0.35, wait <= 0 {
                wait = 0.11
                let i = vortices.indices.min { simd_length(vortices[$0].g) * vortices[$0].size < simd_length(vortices[$1].g) * vortices[$1].size }!
                let out = 0.55 * cbrt(random()), strong = (1.4 + 2.6 * random()) * min(jerk, 2.5) * (random() < 0.5 ? -1 : 1)
                let at = direction() * out, turn = direction() * strong
                vortices[i] = Vortex(c: at, g: turn, size: 0.2 + 0.2 * random(), life: 2.2 + 3 * random())
            }
            for i in vortices.indices {
                var b = vortices[i]
                let wide = b.size * b.size + 0.016 * dt
                b.g *= exp(-dt / b.life) * b.size * b.size / wide
                b.size = wide.squareRoot()
                let shell = min(Int(simd_length(b.c) * 8), 7)
                b.c += simd_cross(inverse.act(shells[shell] - scene), b.c) * dt
                if simd_length(b.c) > 0.62 { b.c *= 0.62 / simd_length(b.c) }
                vortices[i] = b
            }
            func row(_ v: V, _ w: Double = 0) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w)) }
            var rows = shells.map { row(inverse.act($0 - scene)) }
            rows += [row(hill), row(along, circulation)]
            rows += vortices.map { row($0.c, $0.size) }
            rows += vortices.map { row($0.g) }
            rows += [row(V(a1 + 0.012, a2 + 0.0072, min(a1 + a2, 1.5) * 0.5), time), row(off1), row(off2)]
            let pull = inverse.act(V(0, -GlobeMotion.gravity, 0) - acc) / GlobeMotion.gravity
            rows += [row(pull, dt), row(inverse.act(scene), frame), row(inverse.act(spin - scene))]
            return rows
        }
    }
}
