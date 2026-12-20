import CoreGraphics
import Vision
import simd

/// How one picture lies on another of the same scene: moved, turned and a little larger or smaller.
/// From the middle of the picture, in pixels, down and to the right.
struct StoryHold: Equatable {
    /// 1 + how much larger, and how far it's turned.
    var turn = SIMD2(1.0, 0.0), move = SIMD2(0.0, 0.0)

    private static func times(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SIMD2<Double> { SIMD2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x) }
    func callAsFunction(_ p: SIMD2<Double>) -> SIMD2<Double> { Self.times(turn, p) + move }
    /// First `other`, then this.
    func after(_ other: StoryHold) -> StoryHold { StoryHold(turn: Self.times(turn, other.turn), move: self(other.move)) }
}

/// Finds where a scene went from frame to frame to a small part of a pixel, so a clip can be held
/// still. Vision's own registration finds whole pixels, which hop; this begins there and follows
/// the picture's edges. What moves by itself, as people do, is left out.
struct StoryHolder: @unchecked Sendable {
    /// A gray picture.
    struct Gray: @unchecked Sendable {
        let image: CGImage, width: Int, height: Int, bytes: [UInt8]
        /// `image`: 8 bits of gray.
        init?(_ image: CGImage) {
            guard image.bitsPerPixel == 8, let data = image.dataProvider?.data as Data?, data.count >= image.bytesPerRow * (image.height - 1) + image.width else { return nil }
            (self.image, width, height) = (image, image.width, image.height)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(width * height)
            for y in 0..<height { bytes += data[data.startIndex + y * image.bytesPerRow..<data.startIndex + y * image.bytesPerRow + width] }
            self.bytes = bytes
        }
    }

    private struct Point { var at: SIMD2<Double>, slope: SIMD2<Double>, value: Double }
    private let points: [Point], gray: Gray

    /// `within`: the part of it that's a picture, in pixels; all of it when nil.
    init(_ gray: Gray, within part: CGRect? = nil) {
        self.gray = gray
        var points: [Point] = []
        let (w, h, cell) = (gray.width, gray.height, 8)
        gray.bytes.withUnsafeBufferPointer { p in
            // The strongest edge of every small square, so all of the picture has its say.
            for top in stride(from: 3, to: h - cell - 3, by: cell) {
                for left in stride(from: 3, to: w - cell - 3, by: cell) {
                    if let part, !part.contains(CGRect(x: left - 2, y: top - 2, width: cell + 4, height: cell + 4)) { continue }
                    var best = 0, found: Point?
                    for y in top..<top + cell {
                        for x in left..<left + cell {
                            let i = y * w + x, dx = Int(p[i + 1]) - Int(p[i - 1]), dy = Int(p[i + w]) - Int(p[i - w]), size = dx * dx + dy * dy
                            if size > best {
                                best = size
                                found = Point(at: SIMD2(Double(x) - Double(w) / 2, Double(y) - Double(h) / 2), slope: SIMD2(Double(dx), Double(dy)) / 2, value: Double(p[i]))
                            }
                        }
                    }
                    if best > 36, let found { points.append(found) }
                }
            }
        }
        self.points = points
    }

    /// Where this picture's points are in `other`, which has the same size. Nil when it can't tell.
    func find(in other: Gray) -> StoryHold? { search(other)?.hold }

    /// `left`: how much they still differ there, in shades of gray.
    func search(_ other: Gray) -> (hold: StoryHold, left: Double)? {
        guard other.width == gray.width, other.height == gray.height, points.count > 40 else { return nil }
        var start = StoryHold()
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: other.image)
        if (try? VNImageRequestHandler(cgImage: gray.image).perform([request])) != nil, let found = request.results?.first?.alignmentTransform {
            start.move = SIMD2(-found.tx, found.ty)
        }
        // It's sometimes far off; then they're nearer as they are.
        return [start, StoryHold()].compactMap { follow($0, other) }.min { $0.left < $1.left }.flatMap { $0.left < 24 ? $0 : nil }
    }

    /// `left`: how much they differ in the end, in shades of gray, for most of the points.
    private func follow(_ start: StoryHold, _ other: Gray) -> (hold: StoryHold, left: Double)? {
        var hold = start, gain = 1.0, shade = 0.0, left = 255.0
        let (w, h) = (other.width, other.height), middle = SIMD2(Double(w), Double(h)) / 2
        var off = [Double](repeating: 0, count: points.count)
        return other.bytes.withUnsafeBufferPointer { p -> (hold: StoryHold, left: Double)? in
            for _ in 0..<20 {
                var sizes: [Double] = []
                sizes.reserveCapacity(points.count)
                for (i, point) in points.enumerated() {
                    let q = hold(point.at) + middle, x = Int(q.x.rounded(.down)), y = Int(q.y.rounded(.down))
                    guard x >= 0, y >= 0, x < w - 1, y < h - 1 else { off[i] = .nan; continue }
                    let fx = q.x - Double(x), fy = q.y - Double(y), at = y * w + x
                    let upper = Double(p[at]) * (1 - fx) + Double(p[at + 1]) * fx, lower = Double(p[at + w]) * (1 - fx) + Double(p[at + w + 1]) * fx
                    off[i] = upper * (1 - fy) + lower * fy - gain * point.value - shade
                    sizes.append(abs(off[i]))
                }
                guard sizes.count > points.count / 2 else { return nil }
                sizes.sort()
                left = sizes[sizes.count / 2]
                // Whatever differs much more than the rest moved by itself.
                let most = max(left * 1.48, 1) * 4.7
                var sums = [Double](repeating: 0, count: 36), right = [Double](repeating: 0, count: 6)
                for (i, point) in points.enumerated() where abs(off[i]) < most {
                    let u = off[i] / most, weight = (1 - u * u) * (1 - u * u), g = point.slope, a = point.at
                    let row = (g.x * a.x + g.y * a.y, g.y * a.x - g.x * a.y, g.x, g.y, -point.value, -1.0)
                    withUnsafeBytes(of: row) { raw in
                        let r = raw.bindMemory(to: Double.self)
                        for j in 0..<6 { right[j] -= weight * r[j] * off[i]; for k in j..<6 { sums[j * 6 + k] += weight * r[j] * r[k] } }
                    }
                }
                for j in 0..<6 { for k in 0..<j { sums[j * 6 + k] = sums[k * 6 + j] } }
                guard let d = Self.solve(&sums, &right) else { return nil }
                hold.turn += SIMD2(d[0], d[1]); hold.move += SIMD2(d[2], d[3]); gain += d[4]; shade += d[5]
                guard abs(hold.turn.x - 1) < 0.15, abs(hold.turn.y) < 0.15 else { return nil }
                if abs(d[2]) + abs(d[3]) < 0.003, abs(d[0]) + abs(d[1]) < 0.00002 { break }
            }
            return (hold, left)
        }
    }

    private static func solve(_ m: inout [Double], _ b: inout [Double]) -> [Double]? {
        for i in 0..<6 {
            let best = (i..<6).max { abs(m[$0 * 6 + i]) < abs(m[$1 * 6 + i]) }!
            guard abs(m[best * 6 + i]) > 1e-9 else { return nil }
            if best != i { for k in 0..<6 { m.swapAt(i * 6 + k, best * 6 + k) }; b.swapAt(i, best) }
            for j in 0..<6 where j != i {
                let f = m[j * 6 + i] / m[i * 6 + i]
                for k in i..<6 { m[j * 6 + k] -= f * m[i * 6 + k] }
                b[j] -= f * b[i]
            }
        }
        return (0..<6).map { b[$0] / m[$0 * 6 + $0] }
    }
}
