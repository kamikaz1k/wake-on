import AVFoundation
import MetalKit
import UIKit

/// Makes the book into a video, on the phone: the same drawing as on screen, with its music.
@MainActor
enum StoryFilm {
    static let width = 1080, height = 1920, fps = 30

    enum Failure: LocalizedError {
        case setup, writing(Error?)
        var errorDescription: String? { "The video couldn’t be finished. Keep \(Agent.name) open while it’s being made." }
    }

    static func url(_ book: StoryBook) -> URL {
        let name = "\(book.title) \(book.year)".components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: " ")
        return FileManager.default.temporaryDirectory.appendingPathComponent(name.trimmingCharacters(in: .whitespaces)).appendingPathExtension("mp4")
    }

    /// `seconds`: only that stretch, for tests.
    static func make(_ book: StoryBook, with renderer: StoryRenderer, seconds: ClosedRange<Double>? = nil, progress: (Double) -> Void) async throws -> URL {
        let timing = StoryTiming(count: book.count), range = seconds ?? 0...timing.length
        let url = url(book), frames = Int((range.upperBound - range.lowerBound) * Double(fps))
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: StoryMusic.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height, kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        video.expectsMediaDataInRealTime = false
        audio.expectsMediaDataInRealTime = false
        writer.add(video)
        writer.add(audio)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, renderer.device, nil, &cache)
        guard let cache, writer.startWriting() else { throw Failure.setup }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)

        let music = await Task.detached(priority: .userInitiated) { StoryMusic.samples(seconds: range.upperBound - range.lowerBound) }.value
        var played = 0, soundDone = false
        /// Keeps the sound a little ahead of the picture, as the writer interleaves them. It has to
        /// hear at once that the sound is over: it would take no more pictures, waiting for some.
        func feed(until time: Double) {
            while played < music.count, Double(played) / StoryMusic.rate < time, audio.isReadyForMoreMediaData {
                let end = min(played + 8192, music.count)
                if let buffer = StoryMusic.buffer(music[played..<end], at: played) { audio.append(buffer) }
                played = end
            }
            if played == music.count, !soundDone { audio.markAsFinished(); soundDone = true }
        }
        let stage = StoryStage(book: book, height: Double(height) / Double(width))
        let globe = renderer.filmGlobe(book.style)
        // It opens with the snow in the air.
        globe?.shake()
        var frame = 0
        while frame < frames {
            try Task.checkCancellation()
            // The GPU is off limits in the background.
            guard UIApplication.shared.applicationState != .background else { try await Task.sleep(for: .milliseconds(200)); continue }
            guard writer.status == .writing else { throw Failure.writing(writer.error) }
            let t = range.lowerBound + Double(frame) / Double(fps)
            feed(until: Double(frame) / Double(fps) + 1)
            guard video.isReadyForMoreMediaData else { try await Task.sleep(for: .milliseconds(4)); continue }
            var buffer: CVPixelBuffer?, texture: CVMetalTexture?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
                  CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, StoryRenderer.format, width, height, 0, &texture) == kCVReturnSuccess,
                  let target = texture.flatMap(CVMetalTextureGetTexture) else { throw Failure.setup }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            let position = timing.position(at: t)
            let draws = stage.draws(at: position, t: t + 40, stir: timing.stir(at: t), sinceEnd: timing.sinceEnd(at: t)) {
                renderer.has($0) || $0 == "globe" ? 1 : 0
            }
            guard let commands = renderer.encode(draws, to: pass, height: stage.height, globe: stage.moment(at: position).map {
                ($0, stage, 1 / Double(fps), 0, globe)
            }) else { throw Failure.setup }
            await withCheckedContinuation { done in
                commands.addCompletedHandler { _ in done.resume() }
                commands.commit()
            }
            // Left the app just then: draw it again when it's back.
            if commands.status == .error { try await Task.sleep(for: .milliseconds(200)); continue }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))) else { throw Failure.writing(writer.error) }
            frame += 1
            if frame % 10 == 0 { progress(Double(frame) / Double(frames)) }
        }
        video.markAsFinished()
        while !soundDone {
            guard writer.status == .writing else { throw Failure.writing(writer.error) }
            feed(until: .infinity)
            if !soundDone { try await Task.sleep(for: .milliseconds(4)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure.writing(writer.error) }
        return url
    }
}
