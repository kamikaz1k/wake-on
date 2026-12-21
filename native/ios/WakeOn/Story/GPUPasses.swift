#if DEBUG
import Foundation
import Metal

/// How long each pass takes on the GPU, from timestamps at its start and end. On with `-gpu-passes`;
/// every 120 frames it logs `gpu_passes`: `busy_ms`, how long the GPU worked on a frame, and each
/// pass's share of it in milliseconds. Passes overlap, and so do frames, so each is counted from
/// where the one before it ended. `frame_ms` (what `GlobePace` reads) also counts waiting for the
/// frame before: 36 ms where the GPU was busy for 19.5 (21 Dec 2026). Xcode 26 can't trace iOS 27.
final class GPUPasses: @unchecked Sendable {
    nonisolated(unsafe) static var shared: GPUPasses? = ProcessInfo.processInfo.arguments.contains("-gpu-passes") ? GPUPasses() : nil

    /// `-gpu-skip a,b`: passes left out, to see what the whole frame then costs.
    static let skipped = Set((UserDefaults.standard.string(forKey: "gpu-skip") ?? "").split(separator: ",").map(String.init))
    static func skips(_ name: String) -> Bool { skipped.contains(name) }
    /// `-gpu-split YES`: the page's art timed layer by layer.
    static let split = UserDefaults.standard.bool(forKey: "gpu-split")

    private var samples: MTLCounterSampleBuffer?
    private let size = 4096
    private var next = 0
    private var pending: [(name: String, at: Int)] = []
    private let lock = NSLock()
    private var sums: [String: UInt64] = [:], frames = 0, bad = 0, seconds = 0.0, busy = 0.0, lastEnd: UInt64?, ticks: UInt64 = 0

    func setUp(_ device: MTLDevice) {
        guard samples == nil, device.supportsCounterSampling(.atStageBoundary),
              let set = device.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue }) else { return }
        let d = MTLCounterSampleBufferDescriptor()
        d.counterSet = set
        d.sampleCount = size
        d.storageMode = .shared
        do { samples = try device.makeCounterSampleBuffer(descriptor: d) } catch { VoiceSessionController.appLog("gpu_passes off: \(error)") }
    }

    private func take(_ name: String) -> Int {
        let i = next
        next = (next + 2) % size
        pending.append((name, i))
        return i
    }

    func attach(_ d: MTLRenderPassDescriptor, _ name: String) {
        guard let samples, let a = d.sampleBufferAttachments[0] else { return }
        let i = take(name)
        a.sampleBuffer = samples
        a.startOfVertexSampleIndex = i
        a.endOfVertexSampleIndex = MTLCounterDontSample
        a.startOfFragmentSampleIndex = MTLCounterDontSample
        a.endOfFragmentSampleIndex = i + 1
    }

    func compute(_ commands: MTLCommandBuffer, _ name: String) -> MTLComputeCommandEncoder? {
        guard let samples else { return commands.makeComputeCommandEncoder() }
        let d = MTLComputePassDescriptor()
        let i = take(name)
        d.sampleBufferAttachments[0].sampleBuffer = samples
        d.sampleBufferAttachments[0].startOfEncoderSampleIndex = i
        d.sampleBufferAttachments[0].endOfEncoderSampleIndex = i + 1
        return commands.makeComputeCommandEncoder(descriptor: d)
    }

    func blit(_ commands: MTLCommandBuffer, _ name: String) -> MTLBlitCommandEncoder? {
        guard let samples else { return commands.makeBlitCommandEncoder() }
        let d = MTLBlitPassDescriptor()
        let i = take(name)
        d.sampleBufferAttachments[0].sampleBuffer = samples
        d.sampleBufferAttachments[0].startOfEncoderSampleIndex = i
        d.sampleBufferAttachments[0].endOfEncoderSampleIndex = i + 1
        return commands.makeBlitCommandEncoder(descriptor: d)
    }

    /// The frame's passes are all in `commands`.
    func finish(_ commands: MTLCommandBuffer) {
        guard let samples, !pending.isEmpty else { return }
        let passes = pending
        pending = []
        commands.addCompletedHandler { [self] buffer in
            // Each pass is charged from where the one before it ended to where it ends: they overlap.
            lock.lock()
            var ended = lastEnd
            lock.unlock()
            var frame: [String: UInt64] = [:], first = UInt64.max, last = UInt64.min
            for p in passes {
                guard let data = try? samples.resolveCounterRange(p.at..<(p.at + 2)), data.count >= 16 else { continue }
                let (a, b) = data.withUnsafeBytes { ($0.load(fromByteOffset: 0, as: UInt64.self), $0.load(fromByteOffset: 8, as: UInt64.self)) }
                guard a != MTLCounterErrorValue, b != MTLCounterErrorValue, b > a else { continue }
                let from = max(a, ended ?? a)
                frame[p.name, default: 0] += b > from ? b - from : 0
                ended = max(ended ?? 0, b)
                first = min(first, a)
                last = max(last, b)
            }
            guard last > first else { lock.lock(); lastEnd = ended; bad += 1; if bad == 60 { VoiceSessionController.appLog("gpu_passes unreadable passes=\(passes.count) status=\(buffer.status.rawValue)") }; lock.unlock(); return }
            lock.lock()
            defer { lock.unlock() }
            // Busy only from where the last frame's work ended: frames overlap.
            busy += Double(last - max(first, lastEnd ?? first))
            lastEnd = ended
            for (k, v) in frame { sums[k, default: 0] += v }
            frames += 1
            seconds += buffer.gpuEndTime - buffer.gpuStartTime
            ticks += last - first
            guard frames >= 120 else { return }
            // Timestamps are in the GPU's own ticks: scaled by how long the frames took.
            let ms = seconds * 1000 / Double(ticks)
            let parts = sums.sorted { $0.value > $1.value }.map { String(format: "%@=%.2f", $0.key, Double($0.value) * ms / Double(frames)) }
            VoiceSessionController.appLog(String(format: "gpu_passes frame_ms=%.1f busy_ms=%.1f ", seconds * 1000 / Double(frames), busy * ms / Double(frames)) + parts.joined(separator: " "))
            (sums, frames, seconds, ticks, busy) = ([:], 0, 0, 0, 0)
        }
    }
}
#endif
