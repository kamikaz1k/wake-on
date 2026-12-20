import AVFoundation
import CoreImage
import CryptoKit
import Metal
import Photos
import UIKit
import Vision

/// A Live Photo made ready to move in a globe: the same crop as its photo, held steady against it,
/// its people cut out of every frame, and no end to it: a scene's end runs into its beginning, and
/// people go there and back, as nobody may have two heads for a moment. It's worked out once,
/// on the phone, and kept as a small video: up to three squares side by side, what's behind the
/// people, the people, and where they are.
enum StoryClip {
    static let side = 640, fps = 30
    /// Frames the end and the beginning share.
    static let overlap = 12
    private static let context = CIContext(options: [.cacheIntermediates: false])

    enum Failure: Error { case notLive, shape(video: CGSize, photo: CGFloat), short, shaky, people, writing }

    private static var folder: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("story-clips", isDirectory: true) }

    /// The clip for a photo, made if it isn't there yet.
    static func file(_ id: String, as globe: StoryArt.Cut) async throws -> URL {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject, asset.mediaSubtypes.contains(.photoLive) else { throw Failure.notLive }
        let c = globe.crop, key = "4 \(id) \(asset.modificationDate?.timeIntervalSince1970 ?? 0) \(Int(c.minX * 1000)) \(Int(c.minY * 1000)) \(Int(c.width * 1000)) \(globe.people)"
        let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent(name).appendingPathExtension("mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        // As edited, if it was.
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizePairedVideo }) ?? resources.first(where: { $0.type == .pairedVideo }) else { throw Failure.notLive }
        let started = Date(), temporary = FileManager.default.temporaryDirectory, video = temporary.appendingPathComponent(UUID().uuidString + ".mov"), made = temporary.appendingPathComponent(UUID().uuidString + ".mov")
        defer { for file in [video, made] { try? FileManager.default.removeItem(at: file) } }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: video, options: options)
        try Task.checkCancellation()
        let loaded = Date(), frames = try await make(video, as: globe, to: made)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: made, to: url)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        VoiceSessionController.appLog("story_clip frames=\(frames) people=\(globe.people) get_ms=\(Int(loaded.timeIntervalSince(started) * 1000)) make_ms=\(Int(Date().timeIntervalSince(loaded) * 1000)) bytes=\(size)")
        return url
    }

    /// Makes a clip of a video. Returns how many frames it has. `find`: where the people are.
    @discardableResult
    static func make(_ video: URL, as globe: StoryArt.Cut, to url: URL, find: @escaping @Sendable (CGImage) -> CGImage? = StoryClip.mask) async throws -> Int {
        let asset = AVURLAsset(url: video)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.notLive }
        // Upright, and evenly spaced.
        let upright = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset), size = upright.renderSize
        upright.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        /// Every few frames, one after the other.
        func each(_ work: ([Sample]) async throws -> Void) async throws {
            let reader = try AVAssetReader(asset: asset), output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            output.videoComposition = upright
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? Failure.notLive }
            defer { reader.cancelReading() }
            var n = 0
            while n < 4 * fps {
                let samples = (0..<atOnce).compactMap { _ in output.copyNextSampleBuffer().flatMap(Sample.init) }
                guard !samples.isEmpty else { break }
                try await work(samples)
                n += samples.count
            }
        }

        var mark = CACurrentMediaTime()
        func lap() -> Double { defer { mark = CACurrentMediaTime() }; return CACurrentMediaTime() - mark }
        // Where the phone was pointed in every frame: each is held against the middle one, and that
        // one against the photo, which looks a little different from its video.
        var grays: [StoryHolder.Gray] = []
        try await each { samples in
            grays += try await together(samples.count) { try gray(CIImage(cvPixelBuffer: samples[$0].image), on: size).gray }
        }
        guard grays.count > 2 else { throw Failure.short }
        let seen = grays, holder = StoryHolder(seen[seen.count / 2])
        // A phone's video can show more than its photo, at the sides or above and below: the photo
        // is tried as high as the video, and as wide. One that was cropped later fits neither.
        var fit: (hold: StoryHold, left: Double, whole: SIMD2<Double>)?
        for high in [true, false] {
            let still = try gray(CIImage(cgImage: globe.still), on: size, high: high)
            if let found = StoryHolder(still.gray, within: still.part).search(seen[seen.count / 2]), found.left < fit?.left ?? 99 {
                fit = (found.hold, found.left, SIMD2(still.part.width, still.part.height))
            }
        }
        let shape = CGFloat(globe.still.width) / CGFloat(globe.still.height)
        guard let fit else { throw Failure.shape(video: size, photo: shape) }
        let photoHold = fit.hold, whole = fit.whole
        var holds: [StoryHold?] = []
        for from in stride(from: 0, to: seen.count, by: atOnce) {
            holds += try await together(min(atOnce, seen.count - from)) { k in
                from + k == seen.count / 2 ? StoryHold() : holder.find(in: seen[from + k])
            }
        }
        // The phone comes up before the photo and goes down after it: only the part that's held.
        let small = SIMD2(Double(seen[0].width), Double(seen[0].height))
        guard let kept = steady(holds.map { hold in hold.map { CGFloat(max(abs($0.move.x) / small.x, abs($0.move.y) / small.y, abs($0.turn.x - 1), abs($0.turn.y))) } ?? 1 }) else { throw Failure.shaky }
        guard kept.count >= fps + (globe.people ? 0 : overlap) else { throw Failure.short }
        grays = []
        let held = holds
        var shots: [CGImage] = [], n = 0
        try await each { samples in
            let from = n
            n += samples.count
            let wanted = samples.indices.filter { kept.contains(from + $0) }
            shots += try await together(wanted.count) { k in
                let i = wanted[k]
                return try square(CIImage(cvPixelBuffer: samples[i].image), as: globe, held: (held[from + i] ?? StoryHold()).after(photoHold), whole: whole, small: small)
            }
        }
        guard shots.count == kept.count else { throw Failure.short }
        let photo = holds.count / 2 - kept.lowerBound, pictures = shots
        let cropped = lap()
        let masks = globe.people ? try await masks(pictures, find) : [], found = lap()

        let wide = side * (globe.people ? 3 : 1)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: wide, AVVideoHeightKey: side, AVVideoColorPropertiesKey: color,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: wide * side * 10],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: side])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writing }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let order = globe.people ? thereAndBack(pictures.count, from: photo) : round(pictures.count, from: photo), count = order.count
        guard let pool = adaptor.pixelBufferPool else { throw Failure.writing }
        let target = Pool(pool: pool)
        for from in stride(from: 0, to: count, by: atOnce) {
            let made = try await together(min(atOnce, count - from)) { k in
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, target.pool, &buffer) == kCVReturnSuccess, let buffer else { throw Failure.writing }
                CVPixelBufferLockBaseAddress(buffer, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: wide, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { throw Failure.writing }
                let shot = order[from + k]
                try squares(pictures, masks, shot.frame, on: canvas, over: 1)
                if shot.share > 0.02 { try squares(pictures, masks, shot.next, on: canvas, over: shot.share) }
                return Frame(buffer: buffer)
            }
            for (k, frame) in made.enumerated() {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                guard adaptor.append(frame.buffer, withPresentationTime: CMTime(value: CMTimeValue(from + k), timescale: CMTimeScale(fps))) else { throw writer.error ?? Failure.writing }
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writing }
        VoiceSessionController.appLog(String(format: "story_clip_times crop=%.1f masks=%.1f write=%.1f", cropped, found, lap()))
        return count
    }

    /// How many frames are worked on at the same time.
    private static let atOnce = 4
    private struct Sample: @unchecked Sendable {
        let image: CVPixelBuffer, buffer: CMSampleBuffer
        init?(_ buffer: CMSampleBuffer) { guard let image = CMSampleBufferGetImageBuffer(buffer) else { return nil }; (self.image, self.buffer) = (image, buffer) }
    }

    /// What's shown when: a frame, and how much of another lies over it.
    struct Shot: Equatable { var frame: Int, next = 0, share: CGFloat = 0 }

    /// All frames in a round, beginning with the photo's. The first come in over what follows the last.
    static func round(_ frames: Int, from photo: Int) -> [Shot] {
        let count = frames - overlap
        return (0..<count).map { k in
            let i = (photo + k) % count
            return i < overlap ? Shot(frame: count + i, next: i, share: CGFloat(i + 1) / CGFloat(overlap + 1)) : Shot(frame: i)
        }
    }

    /// To the last frame and back to the first, slowing down before each turn, from the photo's on.
    static func thereAndBack(_ frames: Int, from photo: Int) -> [Shot] {
        let slow = 10, last = Double(frames - 1), far = Double(slow) / 2
        // From one end, speeding up to a frame at a time over `slow` of them.
        let ends = (0..<slow).map { k in far * pow(Double(k) / Double(slow), 2) }, between = stride(from: far, through: last - far, by: 1)
        let there = ends + between + ends.dropFirst().reversed().map { last - $0 }
        let path = there + [last] + there.dropFirst().reversed()
        let first = there.indices.min { abs(there[$0] - Double(photo)) < abs(there[$1] - Double(photo)) } ?? 0
        return path.indices.map { k in
            let at = path[(first + k) % path.count], frame = min(Int(at + 0.0001), frames - 1)
            return Shot(frame: frame, next: min(frame + 1, frames - 1), share: CGFloat(max(at - Double(frame), 0)))
        }
    }
    private struct Frame: @unchecked Sendable { let buffer: CVPixelBuffer }
    private struct Pool: @unchecked Sendable { let pool: CVPixelBufferPool }

    /// Runs `work` for 0..<count at once, and returns what it made in order.
    private static func together<T: Sendable>(_ count: Int, _ work: @escaping @Sendable (Int) throws -> T) async throws -> [T] {
        try await withThrowingTaskGroup(of: (Int, T).self) { group in
            for i in 0..<count { group.addTask { try Task.checkCancellation(); return (i, try autoreleasepool { try work(i) }) } }
            var made = [T?](repeating: nil, count: count)
            for try await (i, one) in group { made[i] = one }
            return made.compactMap(\.self)
        }
    }

    /// Small and gray, to see where things are: in the middle of a picture with the shape of `size`,
    /// as high as it or else as wide. `part`: where it is there.
    private static func gray(_ image: CIImage, on size: CGSize, high: Bool = true) throws -> (gray: StoryHolder.Gray, part: CGRect) {
        let small = min(480 / max(size.width, size.height), 1), w = (size.width * small).rounded(), h = (size.height * small).rounded()
        let scale = high ? h / image.extent.height : w / image.extent.width, wide = image.extent.width * scale, tall = image.extent.height * scale
        let placed = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
            .transformed(by: CGAffineTransform(translationX: (w - wide) / 2, y: (h - tall) / 2))
        guard let made = context.createCGImage(placed, from: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()), let gray = StoryHolder.Gray(made) else { throw Failure.writing }
        return (gray, CGRect(x: (w - wide) / 2, y: (h - tall) / 2, width: wide, height: tall))
    }

    /// A frame's part that's in the globe, where it was in the photo. `held`: how the photo lies on
    /// this frame, when they're as small as `whole` and `small`. Past the frame's edge its edge goes on.
    private static func square(_ image: CIImage, as globe: StoryArt.Cut, held: StoryHold, whole: SIMD2<Double>, small: SIMD2<Double>) throws -> CGImage {
        let size = image.extent.size, scale = CGFloat(side) / (globe.crop.width * whole.x / small.x * size.width)
        // From a place in the square to the place in the frame, both from the bottom left.
        func place(_ x: Double, _ y: Double) -> CGPoint {
            let share = SIMD2(globe.crop.minX + x * globe.crop.width, globe.crop.minY + (1 - y) * globe.crop.height)
            let at = (held((share - 0.5) * whole) / small + 0.5) * SIMD2(size.width, size.height)
            return CGPoint(x: at.x, y: size.height - at.y)
        }
        let o = place(0, 0), x = place(1, 0), y = place(0, 1)
        // At the frame's own size first, so it can be made smaller well.
        let full = CGFloat(side) / min(scale, 1)
        let there = CGAffineTransform(a: (x.x - o.x) / full, b: (x.y - o.y) / full, c: (y.x - o.x) / full, d: (y.y - o.y) / full, tx: o.x, ty: o.y)
        var square = image.clampedToExtent().transformed(by: there.inverted())
        if scale < 1 { square = square.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale]) }
        guard let made = context.createCGImage(square, from: CGRect(x: 0, y: 0, width: side, height: side), format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw Failure.writing }
        return made
    }

    static let color = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]

    /// The frames round the photo, which is taken half way, in which the phone hasn't gone far.
    static func steady(_ off: [CGFloat], most: CGFloat = 0.07) -> Range<Int>? {
        guard !off.isEmpty else { return nil }
        let middle = off.count / 2
        guard off[middle] <= most else { return nil }
        let first = (0..<middle).last { off[$0] > most }.map { $0 + 1 } ?? 0, last = (middle..<off.count).first { off[$0] > most } ?? off.count
        return first..<last
    }

    /// Where the people are in every frame, without jumps from one to the next.
    private static func masks(_ shots: [CGImage], _ find: @escaping @Sendable (CGImage) -> CGImage?) async throws -> [CGImage] {
        var found = [CGImage?](repeating: nil, count: shots.count)
        try await withThrowingTaskGroup(of: (Int, CGImage?).self) { group in
            var next = 0
            func add() { let i = next; next += 1; group.addTask(priority: .utility) { try Task.checkCancellation(); return (i, autoreleasepool { find(shots[i]) }) } }
            while next < min(3, shots.count) { add() }
            while let (i, mask) = try await group.next() { found[i] = mask; if next < shots.count { add() } }
        }
        guard found.filter({ $0 == nil }).count <= shots.count / 8 else { throw Failure.people }
        // Not found in one: as in the one nearest to it.
        let there = found.indices.filter { found[$0] != nil }
        return try found.indices.map { i in
            let near = (i - 1...i + 1).map { j in found[there.min { abs($0 - j) < abs($1 - j) }!]! }
            guard let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw Failure.writing }
            let all = CGRect(x: 0, y: 0, width: side, height: side)
            // A quarter, a half and a quarter.
            for (image, share) in zip([near[0], near[2], near[1]], [1, 0.5, 0.5]) { canvas.setAlpha(share); canvas.draw(image, in: all) }
            guard let image = canvas.makeImage() else { throw Failure.writing }
            return image
        }
    }

    @Sendable static func mask(_ shot: CGImage) -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: shot), request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        // As numbers, not as a color.
        let image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        return context.createCGImage(image, from: image.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }

    private static func squares(_ shots: [CGImage], _ masks: [CGImage], _ i: Int, on canvas: CGContext, over share: CGFloat) throws {
        func square(_ n: Int) -> CGRect { CGRect(x: n * side, y: 0, width: side, height: side) }
        canvas.setAlpha(share)
        guard !masks.isEmpty else { return canvas.draw(shots[i], in: square(0)) }
        guard let people = StoryArt.trimmed(shots[i], to: CIImage(cgImage: masks[i], options: [.colorSpace: NSNull()])), let behind = StoryArt.without(people, photo: shots[i]),
              let flat = StoryArt.canvas(side, side), let black = StoryArt.canvas(side, side) else { throw Failure.writing }
        canvas.draw(behind, in: square(0))
        black.setFillColor(gray: 0, alpha: 1)
        black.fill(square(0))
        black.draw(people, in: square(0))
        black.makeImage().map { canvas.draw($0, in: square(1)) }
        // White where they are.
        flat.draw(people, in: square(0))
        flat.setBlendMode(.sourceIn)
        flat.setFillColor(gray: 1, alpha: 1)
        flat.fill(square(0))
        black.fill(square(0))
        flat.makeImage().map { black.draw($0, in: square(0)) }
        black.makeImage().map { canvas.draw($0, in: square(2)) }
    }
}

/// Plays a clip in a globe, over and over, in place of its photo.
@MainActor
final class StoryClipPlayer {
    private let device: MTLDevice, kernel: MTLComputePipelineState, still: GlobeInside, frames: Frames
    private var cache: CVMetalTextureCache
    private let card: MTLTexture, person: MTLTexture?
    /// Where snow can lie on them, as they move: taken in turn, as the GPU may still read the last.
    private var tops: [MTLTexture] = [], walls: [SIMD2<Float>]
    private var time = 0.0, share: Double, shown = (frame: -1, share: -1.0), now: GlobeInside
    /// Whether it should take the photo's place, or give it back.
    var plays = true
    var resting: Bool { !plays && share == 0 }

    /// `film`: it's there from the first frame, and every frame is waited for.
    private let film: Bool

    init?(_ url: URL, in still: GlobeInside, trees: GlobeInside.Trees, device: MTLDevice, film: Bool = false) {
        guard let library = device.makeDefaultLibrary(), let kernel = library.makeFunction(name: "clipFrame").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let frames = Frames(url), let slot = still.layers.first(where: \.card) else { return nil }
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        func target(_ w: Int, _ h: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
            (d.usage, d.storageMode) = ([.shaderRead, .shaderWrite], .private)
            return device.makeTexture(descriptor: d)
        }
        let people = still.layers.contains { $0.photo && !$0.card }
        guard let cache, let card = target(StoryClip.side, Int((Float(StoryClip.side) * slot.rect.w / slot.rect.z).rounded())), frames.people == people else { return nil }
        (self.device, self.kernel, self.still, self.frames, self.cache, self.card, self.film) = (device, kernel, still, frames, cache, card, film)
        person = people ? target(StoryClip.side, StoryClip.side) : nil
        walls = GlobeInside.walls(trees.walls)
        (now, share) = (still, film ? 1 : 0)
        if people { tops = (0..<4).compactMap { _ in GlobeInside.texture(walls, device: device) } }
    }

    /// What stands in the globe `dt` later.
    func step(_ dt: Double, into commands: MTLCommandBuffer) -> GlobeInside {
        guard dt > 0 else { return share > 0 ? now : still }
        let frame = Int(time * Double(StoryClip.fps) + 0.001)
        guard let buffer = frames.frame(frame, wait: film) else { return share > 0 ? now : still }
        time += dt
        share = film ? 1 : min(max(share + (plays ? dt : -dt) / 0.8, 0), 1)
        guard share > 0 else { return still }
        guard buffer.number != shown.frame || share != shown.share else { return now }
        shown = (buffer.number, share)
        var wrapped: CVMetalTexture?
        let w = CVPixelBufferGetWidth(buffer.image), h = CVPixelBufferGetHeight(buffer.image)
        guard CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer.image, nil, .bgra8Unorm, w, h, 0, &wrapped) == kCVReturnSuccess, let wrapped, let source = CVMetalTextureGetTexture(wrapped),
              let encoder = commands.makeComputeCommandEncoder() else { return now }
        now = still
        encoder.setComputePipelineState(kernel)
        for (i, layer) in still.layers.enumerated() where layer.photo {
            guard let target = layer.card ? card : person else { continue }
            var settings = SIMD4<Float>(Float(StoryStage.ease(share)), layer.card ? 1 : 0, Float(w / h), 0)
            encoder.setTextures([source, layer.texture, target], range: 0..<3)
            encoder.setBytes(&settings, length: 16, index: 0)
            encoder.dispatchThreadgroups(MTLSize(width: (target.width + 7) / 8, height: (target.height + 7) / 8, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            now.layers[i].texture = target
        }
        encoder.endEncoding()
        if let blit = commands.makeBlitCommandEncoder() {
            for target in [card, person].compactMap(\.self) { blit.generateMipmaps(for: target) }
            blit.endEncoding()
        }
        // The frame has to last until the GPU is done with it.
        commands.addCompletedHandler { _ in withExtendedLifetime((wrapped, buffer)) {} }
        if person != nil, share >= 0.5, !tops.isEmpty {
            let top = tops.removeFirst()
            tops.append(top)
            GlobeInside.place(outline(buffer.image), on: walls, in: top)
            now.top = top
        }
        return now
    }

    /// The people's top edge in this frame, as `GlobeInside.tops`.
    private func outline(_ image: CVPixelBuffer) -> [Float] {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let row = CVPixelBufferGetBytesPerRow(image), n = StoryClip.side
        return GlobeInside.tops { column in
            let x = 2 * n + Int(column * Float(n))
            return stride(from: 0, to: n, by: 2).first { data[$0 * row + x * 4] > 128 }.map { Float($0) / Float(n) }
        }
    }

    /// A clip's frames, decoded a few ahead on a thread of their own, going round for ever.
    private final class Frames: @unchecked Sendable {
        let people: Bool
        private let lock = NSCondition()
        private var ready: [(number: Int, image: CVPixelBuffer)] = [], over = false

        init?(_ url: URL) {
            let asset = AVURLAsset(url: url)
            // It's a small file of our own, on the phone.
            guard let track = asset.tracks(withMediaType: .video).first else { return nil }
            people = track.naturalSize.width > track.naturalSize.height * 1.5
            let thread = Thread { [weak self] in
                var number = 0
                while true {
                    guard let reader = try? AVAssetReader(asset: asset) else { break }
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true])
                    output.alwaysCopiesSampleData = false
                    reader.add(output)
                    guard reader.startReading() else { break }
                    let before = number
                    while let sample = autoreleasepool(invoking: { output.copyNextSampleBuffer() }) {
                        guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                        guard self?.add(number, image) == true else { reader.cancelReading(); return }
                        number += 1
                    }
                    // The app went away, or the file did.
                    if number == before { Thread.sleep(forTimeInterval: 0.3); if self == nil { return } }
                }
                self?.end()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }

        private func add(_ number: Int, _ image: CVPixelBuffer) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            ready.append((number, image))
            lock.broadcast()
            // Not for ever, so the thread ends soon after the player does.
            if ready.count >= 4 { lock.wait(until: Date().addingTimeInterval(0.25)) }
            return !over
        }
        private func end() { lock.lock(); over = true; lock.broadcast(); lock.unlock() }

        func frame(_ number: Int, wait: Bool) -> (number: Int, image: CVPixelBuffer)? {
            lock.lock()
            defer { lock.unlock() }
            let until = Date().addingTimeInterval(5)
            while wait, !over, ready.last.map({ $0.number < number }) ?? true { guard lock.wait(until: until) else { break } }
            while ready.count > 1, ready[1].number <= number { ready.removeFirst() }
            lock.broadcast()
            return ready.first
        }
    }
}
