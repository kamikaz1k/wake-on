import Accelerate
import AVFoundation

/// "Silent Night" (Gruber, 1818; public domain) on a music box, made here so the film can carry
/// it anywhere. Twelve bars a verse.
enum StoryMusic {
    static let rate = 44_100.0
    static let eighth = 0.36
    static let bar = 6 * eighth

    /// Semitones above C5, and length in eighths.
    static let melody: [(Int, Double)] = [
        (7, 1.5), (9, 0.5), (7, 1), (4, 3), (7, 1.5), (9, 0.5), (7, 1), (4, 3),
        (14, 2), (14, 1), (11, 3), (12, 2), (12, 1), (7, 3),
        (9, 2), (9, 1), (12, 1.5), (11, 0.5), (9, 1), (7, 1.5), (9, 0.5), (7, 1), (4, 3),
        (9, 2), (9, 1), (12, 1.5), (11, 0.5), (9, 1), (7, 1.5), (9, 0.5), (7, 1), (4, 3),
        (14, 2), (14, 1), (17, 1.5), (14, 0.5), (11, 1), (12, 3), (16, 3),
        (12, 1.5), (7, 0.5), (4, 1), (7, 1.5), (5, 0.5), (2, 1), (0, 6),
    ]
    /// Each half bar's chord, as semitones above C4.
    private static let c = [0, 4, 7], g = [-5, -1, 5], f = [-7, 0, 9]
    private static let chords = [c, c, c, c, g, g, c, c, f, f, c, c, f, f, c, c, g, g, c, c, c, g, c, c]

    /// One pitch of the music box: a bright strike that rings down.
    private static func tone(_ semitone: Int) -> [Float] {
        let f = 523.25 * pow(2, Double(semitone) / 12), n = Int(rate * 2.6)
        return (0..<n).map { i in
            let t = Double(i) / rate, w = 2 * Double.pi * f * t
            let attack = min(1, t / 0.002)
            return Float(attack * (sin(w) * exp(-2.1 * t) + 0.35 * sin(w * 2.0) * exp(-4 * t) + 0.16 * sin(w * 5.4) * exp(-14 * t)))
        }
    }

    /// `seconds` of music, mono, fading out at the end.
    static func samples(seconds: Double) -> [Float] {
        let total = Int(seconds * rate)
        var out = [Float](repeating: 0, count: total), tones: [Int: [Float]] = [:]
        func play(_ semitone: Int, at time: Double, _ gain: Float) {
            let start = Int(time * rate)
            guard start < total else { return }
            let tone = tones[semitone] ?? tone(semitone)
            tones[semitone] = tone
            let n = min(tone.count, total - start)
            var gain = gain
            out.withUnsafeMutableBufferPointer { buffer in
                tone.withUnsafeBufferPointer { vDSP_vsma($0.baseAddress!, 1, &gain, buffer.baseAddress! + start, 1, buffer.baseAddress! + start, 1, vDSP_Length(n)) }
            }
        }
        let verse = 12 * bar
        for v in 0...Int(seconds / verse) {
            var time = Double(v) * verse
            for (note, length) in melody {
                play(note, at: time, 0.30)
                if v % 2 == 1 { play(note + 12, at: time + 0.012, 0.07) } // a sparkle on every other verse
                time += length * eighth
            }
            for (i, chord) in chords.enumerated() {
                for (k, note) in chord.enumerated() {
                    play(note - 12, at: Double(v) * verse + (Double(i) * 3 + Double(k)) * eighth, k == 0 ? 0.15 : 0.085)
                }
            }
        }
        // A small room.
        for (delay, gain) in [(0.031, 0.22), (0.047, 0.18), (0.113, 0.12), (0.197, 0.08)] as [(Double, Float)] {
            let d = Int(delay * rate), dry = out
            guard d < total else { continue }
            var gain = gain
            out.withUnsafeMutableBufferPointer { buffer in
                dry.withUnsafeBufferPointer { vDSP_vsma($0.baseAddress!, 1, &gain, buffer.baseAddress! + d, 1, buffer.baseAddress! + d, 1, vDSP_Length(total - d)) }
            }
        }
        let fade = min(total, Int(3.5 * rate))
        for i in 0..<fade { out[total - 1 - i] *= Float(i) / Float(fade) }
        var peak: Float = 0
        vDSP_maxmgv(out, 1, &peak, vDSP_Length(total))
        return peak > 0 ? vDSP.multiply(0.7 / peak, out) : out
    }

    /// A block of samples as the film's writer wants it.
    static func buffer(_ samples: ArraySlice<Float>, at start: Int) -> CMSampleBuffer? {
        var description = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        let bytes = samples.count * 4
        guard let format, CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: samples.count,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }
}
