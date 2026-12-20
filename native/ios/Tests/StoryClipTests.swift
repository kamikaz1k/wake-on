import AVFoundation
import Metal
import XCTest
@testable import WakeOn

/// Live Photos moving in the globes.
final class StoryClipTests: XCTestCase {
    private static let size = CGSize(width: 960, height: 720)

    /// A still scene with a red ball going across it, seen by a hand that shakes. `n` nil: the photo.
    private func picture(_ n: Int?, of count: Int) -> CGImage {
        let t = Double(n ?? count / 2) / Double(count), hand = n.map { CGPoint(x: 14 * sin(Double($0) * 0.9), y: 9 * cos(Double($0) * 0.6)) } ?? .zero
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: Self.size, format: format).image { c in
            UIColor(white: 0.5, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: Self.size))
            c.cgContext.translateBy(x: hand.x, y: hand.y)
            var seed: UInt32 = 7
            func random() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed >> 8) / Double(1 << 24) }
            for _ in 0..<260 {
                UIColor(red: 0.1 + 0.3 * random(), green: 0.3 + 0.6 * random(), blue: 0.3 + 0.6 * random(), alpha: 1).setFill()
                c.fill(CGRect(x: random() * 1100 - 70, y: random() * 860 - 70, width: 20 + 70 * random(), height: 20 + 70 * random()))
            }
            UIColor.red.setFill()
            c.cgContext.fillEllipse(in: CGRect(x: 340 + 200 * t, y: 280, width: 130, height: 130))
        }.cgImage!
    }

    /// `sides`: how much wider than the photo it is, on each side.
    private func film(_ count: Int, sides: Int = 0) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 960 + 2 * sides, AVVideoHeightKey: 720, AVVideoColorPropertiesKey: StoryClip.color])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 960 + 2 * sides, kCVPixelBufferHeightKey as String: 720])
        writer.add(input); XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for i in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let b = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(b, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: 960 + 2 * sides, height: 720, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            c?.setFillColor(gray: 0.35, alpha: 1); c?.fill(CGRect(x: 0, y: 0, width: 2000, height: 720))
            c?.draw(picture(i, of: count), in: CGRect(origin: CGPoint(x: sides, y: 0), size: Self.size))
            CVPixelBufferUnlockBaseAddress(b, [])
            XCTAssertTrue(adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    /// Red is who's in the picture.
    @Sendable private static func red(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let c = StoryArt.canvas(w, h) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<w * h { let on: UInt8 = p[i * 4 + 2] > 200 && p[i * 4 + 1] < 60 ? 255 : 0; for k in 0..<3 { p[i * 4 + k] = on } }
        guard let gray = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let image = c.makeImage() else { return nil }
        gray.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return gray.makeImage()
    }

    private func frames(_ url: URL) throws -> [[UInt8]] {
        let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset), track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output); reader.startReading()
        var all: [[UInt8]] = []
        while let sample = output.copyNextSampleBuffer(), let b = CMSampleBufferGetImageBuffer(sample) {
            CVPixelBufferLockBaseAddress(b, .readOnly)
            let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), p = CVPixelBufferGetBaseAddress(b)!
            all.append((0..<h).flatMap { [UInt8](UnsafeRawBufferPointer(start: p + $0 * row, count: w * 4)) })
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
        }
        return all
    }

    /// How different two frames are in a rectangle, on average.
    private func difference(_ a: [UInt8], _ b: [UInt8], _ wide: Int, x: Range<Int>, y: Range<Int>) -> Double {
        var sum = 0, n = 0
        for j in stride(from: y.lowerBound, to: y.upperBound, by: 3) { for i in stride(from: x.lowerBound, to: x.upperBound, by: 3) { for k in 0..<3 { let at = (j * wide + i) * 4 + k; sum += abs(Int(a[at]) - Int(b[at])); n += 1 } } }
        return Double(sum) / Double(n)
    }

    /// Held still against the photo, the people cut out as they move, and no jump where it begins again.
    @MainActor func testALivePhotoBecomesASteadyLoop() async throws {
        let video = try await film(80), url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test-\(UUID().uuidString).mov")
        defer { for u in [video, url] { try? FileManager.default.removeItem(at: u) } }
        let photo = picture(nil, of: 80), small = try XCTUnwrap(StoryArt.canvas(320, 240))
        small.draw(photo, in: CGRect(x: 0, y: 0, width: 320, height: 240))
        let crop = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 480 / 720.0), cut = StoryArt.Cut(crop: crop, people: true, still: try XCTUnwrap(small.makeImage()))
        let count = try await StoryClip.make(video, as: cut, to: url, find: Self.red)
        XCTAssertEqual(count, StoryClip.thereAndBack(80, from: 40).count, accuracy: 4)
        let all = try frames(url), wide = StoryClip.side * 3
        XCTAssertEqual(all.count, count); XCTAssertEqual(all[0].count, wide * StoryClip.side * 4)
        // The photo's own crop, where nobody is.
        let same = try XCTUnwrap(StoryArt.canvas(640, 640))
        same.draw(try XCTUnwrap(photo.cropping(to: CGRect(x: 240, y: 144, width: 480, height: 480))), in: CGRect(x: 0, y: 0, width: 640, height: 640))
        let still = Array(UnsafeBufferPointer(start: same.data!.assumingMemoryBound(to: UInt8.self), count: 640 * 640 * 4))
        var corner: [Double] = []
        for n in stride(from: 14, to: count, by: 9) {
            func patch(_ f: [UInt8], _ w: Int) -> [UInt8] { (10..<160).flatMap { (y: Int) -> ArraySlice<UInt8> in let from = y * w * 4; return f[from..<from + 2400] } }
            corner.append(difference(patch(all[n], wide), patch(still, 640), 600, x: 20..<580, y: 0..<150))
        }
        print("clip corner", corner)
        XCTAssertLessThan(corner.max() ?? 99, 14, "the same picture as the photo, in the same place and the same colors")
        // The ball goes to the right, in the cut-out and its outline.
        func middle(_ f: [UInt8], square: Int) -> Double { var sum = 0.0, n = 0.0; for x in 0..<640 where f[(330 * wide + square * 640 + x) * 4 + 2] > 160 { sum += Double(x); n += 1 }; return n > 0 ? sum / n : -1 }
        XCTAssertGreaterThan(middle(all[20], square: 2) - middle(all[0], square: 2), 40)
        XCTAssertEqual(middle(all[0], square: 2), (340 + 100 + 65 - 240) / 480.0 * 640, accuracy: 12, "it begins at the photo's moment")
        XCTAssertEqual(middle(all[20], square: 1), middle(all[20], square: 2), accuracy: 12)
        // Gone from behind itself.
        let x = Int(middle(all[20], square: 2)), behind = (330 * wide + x) * 4
        XCTAssertLessThan(Int(all[20][behind + 2]) - Int(all[20][behind + 1]), 60, "no ball on the card behind the ball")
        // Where it begins again, it changes no more than anywhere else.
        let steps = (1..<count).map { difference(all[$0 - 1], all[$0], wide, x: 0..<wide, y: 0..<640) }, seam = difference(all[count - 1], all[0], wide, x: 0..<wide, y: 0..<640)
        print("clip seam", seam, "steps", steps.max()!, steps.reduce(0, +) / Double(steps.count))
        XCTAssertLessThan(seam, steps.max()! * 1.25)

        // In the globe, it takes the photo's place and moves.
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), kit = try XCTUnwrap(GlobeKit(device: device)), queue = try XCTUnwrap(device.makeCommandQueue())
        let people = StoryArt.trimmed(try XCTUnwrap(same.makeImage()), to: CIImage(cgImage: try XCTUnwrap(Self.red(XCTUnwrap(same.makeImage())))))
        let inside = try XCTUnwrap(GlobeInside(photo: same.makeImage(), people: people, trees: kit.trees, device: device))
        let player = try XCTUnwrap(StoryClipPlayer(url, in: inside, trees: kit.trees, device: device, film: true))
        func card(_ inside: GlobeInside, _ commands: MTLCommandBuffer, people: Bool) throws -> [UInt8] {
            let t = try XCTUnwrap(inside.layers.first { $0.photo && $0.card != people }).texture, buffer = try XCTUnwrap(device.makeBuffer(length: t.width * t.height * 4))
            let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
            blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: buffer, destinationOffset: 0, destinationBytesPerRow: t.width * 4, destinationBytesPerImage: t.width * t.height * 4)
            blit.endEncoding(); commands.commit(); commands.waitUntilCompleted()
            XCTAssertNil(commands.error)
            return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: t.width * t.height * 4))
        }
        var seen: [Double] = []
        for n in 0..<(count + 30) {
            let commands = try XCTUnwrap(queue.makeCommandBuffer()), now = player.step(1 / 30, into: commands)
            guard [2, 24, count + 2].contains(n) else { commands.commit(); continue }
            let p = try card(now, commands, people: true)
            var sum = 0.0, m = 0.0
            for x in 0..<640 where p[(330 * 640 + x) * 4 + 3] > 128 { sum += Double(x); m += 1 }
            seen.append(sum / m)
            XCTAssertEqual(p[(20 * 640 + 20) * 4 + 3], 0, "clear where they aren't")
        }
        XCTAssertGreaterThan(seen[1] - seen[0], 40, "it moves")
        XCTAssertEqual(seen[2], seen[0], accuracy: 4, "and comes round again")
    }

    /// A photo that fills its globe from top to bottom leaves nothing to spare at the edges, and a
    /// hand moves by less than a pixel at a time: it used to hop by whole ones, and to drift.
    @MainActor func testItIsHeldStillToAPartOfAPixel() async throws { try await hold(sides: 0) }

    /// A phone's videos can be wider than their photos.
    @MainActor func testAVideoWiderThanItsPhotoFitsToo() async throws { try await hold(sides: 48) }

    @MainActor private func hold(sides: Int) async throws {
        let video = try await film(70, sides: sides), url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-test-\(UUID().uuidString).mov")
        defer { for u in [video, url] { try? FileManager.default.removeItem(at: u) } }
        let small = try XCTUnwrap(StoryArt.canvas(320, 240))
        small.draw(picture(nil, of: 70), in: CGRect(x: 0, y: 0, width: 320, height: 240))
        let cut = StoryArt.Cut(crop: CGRect(x: 0.125, y: 0, width: 0.75, height: 1), people: false, still: try XCTUnwrap(small.makeImage()))
        try await StoryClip.make(video, as: cut, to: url)
        let all = try frames(url), side = StoryClip.side
        func gray(_ f: [UInt8]) throws -> StoryHolder.Gray {
            // Without the edge, which isn't in every frame.
            let n = side - 80, bytes = (0..<n * n).map { f[(($0 / n + 40) * side + $0 % n + 40) * 4 + 1] }
            let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(), provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            return try XCTUnwrap(StoryHolder.Gray(XCTUnwrap(image)))
        }
        // In the photo's own place, at its size.
        let same = try XCTUnwrap(StoryArt.canvas(side, side))
        same.draw(try XCTUnwrap(picture(nil, of: 70).cropping(to: CGRect(x: 120, y: 0, width: 720, height: 720))), in: CGRect(x: 0, y: 0, width: side, height: side))
        let place = try XCTUnwrap(StoryHolder(gray(Array(UnsafeBufferPointer(start: same.data!.assumingMemoryBound(to: UInt8.self), count: side * side * 4)))).find(in: gray(all[0])))
        print("clip place", place)
        XCTAssertLessThan(max(abs(place.move.x), abs(place.move.y)), 1.5); XCTAssertEqual(place.turn.x, 1, accuracy: 0.004)
        let holder = StoryHolder(try gray(all[0])), moves = try stride(from: 0, to: all.count, by: 3).map { try XCTUnwrap(holder.find(in: gray(all[$0]))) }
        let most = moves.map { max(abs($0.move.x), abs($0.move.y)) }.max() ?? 99
        print("clip held, of 640", most, moves.map { String(format: "%.2f,%.2f", $0.move.x, $0.move.y) })
        XCTAssertLessThan(most, 0.6)
    }

    /// A turn, a zoom and a move that are known.
    func testAHoldIsFoundToAPartOfAPixel() throws {
        let hold = StoryHold(turn: SIMD2(1.012, 0.008), move: SIMD2(5.37, -3.61)), photo = picture(nil, of: 80)
        func gray(_ hold: StoryHold, light: CGFloat) throws -> StoryHolder.Gray {
            let c = try XCTUnwrap(CGContext(data: nil, width: 480, height: 360, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            c.interpolationQuality = .high
            c.translateBy(x: 240 + hold.move.x, y: 180 - hold.move.y)
            c.concatenate(CGAffineTransform(a: hold.turn.x, b: -hold.turn.y, c: hold.turn.y, d: hold.turn.x, tx: 0, ty: 0))
            c.draw(photo, in: CGRect(x: -240, y: -180, width: 480, height: 360))
            c.resetClip(); c.setFillColor(gray: 1, alpha: light); c.fill(CGRect(x: -900, y: -900, width: 1800, height: 1800))
            return try XCTUnwrap(StoryHolder.Gray(XCTUnwrap(c.makeImage())))
        }
        let found = try XCTUnwrap(StoryHolder(gray(StoryHold(), light: 0)).find(in: gray(hold, light: 0.1)), "in another light too")
        XCTAssertEqual(found.move.x, hold.move.x, accuracy: 0.1); XCTAssertEqual(found.move.y, hold.move.y, accuracy: 0.1)
        XCTAssertEqual(found.turn.x, hold.turn.x, accuracy: 0.001); XCTAssertEqual(found.turn.y, hold.turn.y, accuracy: 0.001)
    }

    /// People go there and back without a jump, and slow down before they turn.
    func testPeopleGoThereAndBack() {
        let shots = StoryClip.thereAndBack(44, from: 20), at = shots.map { Double($0.frame) + Double($0.share) }
        XCTAssertEqual(at[0], 20, accuracy: 0.001, "it begins at the photo's moment")
        XCTAssertEqual(at.min()!, 0, accuracy: 0.001); XCTAssertEqual(at.max()!, 43, accuracy: 0.001)
        let steps = at.indices.map { at[($0 + 1) % at.count] - at[$0] }
        XCTAssertLessThan(steps.map(abs).max()!, 1.001)
        XCTAssertLessThan(steps.indices.map { abs(steps[($0 + 1) % steps.count] - steps[$0]) }.max()!, 0.12, "no sudden turn")
        XCTAssertTrue(shots.allSatisfy { $0.next < 44 && $0.share < 1 })
    }

    /// Only the part where the phone was held still enough, round the photo.
    func testTheStartAndEndWithThePhoneMovingAreLeftOut() {
        XCTAssertEqual(StoryClip.steady([0.3, 0.2, 0.01, 0.02, 0, 0.01, 0.02, 0.2, 0.01]), 2..<7)
        XCTAssertEqual(StoryClip.steady([0, 0, 0]), 0..<3)
        XCTAssertNil(StoryClip.steady([0, 0.5, 0]))
        XCTAssertNil(StoryClip.steady([]))
    }
}
