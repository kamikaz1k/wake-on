import Metal
import SwiftUI

/// The blizzard the book opens in. It's there from the first frame, while the pictures load behind
/// it. Then a burst of air from round the globe clears it, and what's left of it falls on the
/// table. This keeps its time; `StormAir` is the air and the snow in it.
struct StoryStorm {
    private(set) var time = 0.0
    /// How long it has been clearing, once it has begun to.
    private(set) var clearing: Double?
    /// How much of what it hides is there, 0…1: a warm light comes up behind it.
    private(set) var light = 0.0

    /// Seconds until nothing is left of it.
    static let clears = 4.6
    /// The shortest it lasts before it clears, so it's a storm and not a flash; and the longest,
    /// for a photo that doesn't come from iCloud.
    static let least = 1.3, most = 9.0

    /// Nothing behind it can be seen yet.
    var covers: Bool { clearing == nil }
    var over: Bool { (clearing ?? 0) >= Self.clears }
    /// How much of it is there: Reduce Motion has no wind, it only fades.
    func share(still: Bool) -> Double {
        let s = (clearing ?? 0) / Self.clears
        return still ? 1 - StoryStage.ease(s) : 1 - StoryStage.ease((s - 0.75) / 0.25)
    }
    /// How hard the wind blows, and the burst that clears it.
    var wind: Double { 1 - StoryStage.ease((clearing ?? 0) / 0.5) }
    var burst: Double { clearing.map { StoryStage.ease($0 / 0.25) * (1 - StoryStage.ease(($0 - 0.55) / 0.9)) } ?? 0 }

    /// `ready`: how much of the page behind is there, 0…1.
    mutating func step(_ dt: Double, ready: Double, still: Bool) {
        time += dt
        light += (min(max(ready, 0), 1) - light) * (1 - exp(-dt * 2.5))
        if let since = clearing { clearing = since + dt * (still ? 5 : 1) }
        else if ready >= 1 && time > Self.least || time > Self.most { clearing = 0 }
    }

    /// About its colour, for the moment before anything is drawn.
    static let sky = Color(red: 0.53, green: 0.57, blue: 0.66)

    /// The air of the storm: dusk, with something of the room it clears to.
    static func air(_ style: GlobeStyle) -> SIMD3<Float> {
        switch style {
        case .ormolu: SIMD3(0.58, 0.63, 0.72)
        case .hearth: SIMD3(0.54, 0.59, 0.68)
        case .palace: SIMD3(0.45, 0.57, 0.77)
        case .delft: SIMD3(0.69, 0.77, 0.86)
        case .classic: SIMD3(0.42, 0.54, 0.75)
        }
    }
}

/// The storm's air and snow, on the GPU: a fluid on a grid that goes round the globe, and flakes
/// with weight and drag that it carries. See StoryStorm.metal.
@MainActor
final class StormAir {
    static let count = 52_000, across = 128, rounds = 28
    /// The flakes' own lens, not as wide open as the book's: the near ones' discs are most of what
    /// the storm costs to draw.
    static let aperture = 0.035
    private let device: MTLDevice
    private let kernels: [String: MTLComputePipelineState]
    private let fogPipeline, flakePipeline: MTLRenderPipelineState
    /// `w` of a flake's place: 0 in the air, more lying on the table, -1 gone.
    let flakes: MTLBuffer
    private var flow: [MTLTexture] = [], press: [MTLTexture] = [], fog: [MTLTexture] = [], spread: MTLTexture?
    private var half = 0.0, number = 0

    init?(device: MTLDevice) {
        guard let library = device.makeDefaultLibrary(), let flakes = device.makeBuffer(length: 32 * Self.count, options: .storageModeShared) else { return nil }
        var kernels: [String: MTLComputePipelineState] = [:]
        for name in ["stormFlow", "stormSpread", "stormPress", "stormSettle", "stormFog", "stormScatter", "stormSnow"] {
            guard let kernel = library.makeFunction(name: name).flatMap({ try? device.makeComputePipelineState(function: $0) }) else { return nil }
            kernels[name] = kernel
        }
        func pipeline(_ name: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: name + "Vertex")
            d.fragmentFunction = library.makeFunction(name: name + "Fragment")
            let c = d.colorAttachments[0]!
            c.pixelFormat = StoryRenderer.format
            c.isBlendingEnabled = true
            (c.sourceRGBBlendFactor, c.sourceAlphaBlendFactor) = (.one, .one)
            (c.destinationRGBBlendFactor, c.destinationAlphaBlendFactor) = (.oneMinusSourceAlpha, .oneMinusSourceAlpha)
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let fog = pipeline("stormFog"), let flake = pipeline("stormFlake") else { return nil }
        (self.device, self.kernels, self.flakes, fogPipeline, flakePipeline) = (device, kernels, flakes, fog, flake)
    }

    /// `globe`: where it stands on the page behind, from the middle of the screen, in its widths.
    private func rows(_ storm: StoryStorm, dt: Double, time: Double, globe: (x: Double, y: Double, r: Double), style: GlobeStyle, still: Bool, pixels: Int) -> [SIMD4<Float>] {
        func row(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        // It veers and rises and falls, never the same twice.
        let gust = 1 + 0.22 * sin(time * 0.9) + 0.16 * sin(time * 2.3 + 1), veer = 0.16 * sin(time * 0.57 + 2)
        return [row(half, dt, time, storm.clearing ?? -1), row(globe.x, globe.y, globe.r, 0.64),
                row(-0.95 * gust, (0.22 + veer) * gust, storm.wind, storm.burst), SIMD4(StoryStorm.air(style), Float(storm.share(still: still))),
                row(Double(pixels), storm.light, 1 / 70, Double(number % 997))]
    }

    private func prepare(_ height: Double) -> Bool {
        guard half != height / 2 else { return true }
        half = height / 2
        let tall = Int((Double(Self.across) * (height + 0.3) / 1.3).rounded())
        func texture(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Self.across, height: tall, mipmapped: false)
            (d.usage, d.storageMode) = ([.shaderRead, .shaderWrite], .private)
            return device.makeTexture(descriptor: d)
        }
        flow = [texture(.rg16Float), texture(.rg16Float)].compactMap(\.self)
        press = [texture(.r16Float), texture(.r16Float)].compactMap(\.self)
        fog = [texture(.r16Float), texture(.r16Float)].compactMap(\.self)
        spread = texture(.rg16Float)
        number = 0
        return flow.count == 2 && press.count == 2 && fog.count == 2 && spread != nil
    }

    /// Moves the air and the snow on by `dt`, in small steps. The first time, the storm has been
    /// blowing for a while already.
    func step(_ storm: StoryStorm, dt: Double, height: Double, globe: (x: Double, y: Double, r: Double), style: GlobeStyle, into commands: MTLCommandBuffer) {
        guard prepare(height), let spread, let encoder = commands.makeComputeCommandEncoder() else { return }
        defer { encoder.endEncoding() }
        let groups = MTLSize(width: (Self.across + 7) / 8, height: (flow[0].height + 7) / 8, depth: 1)
        func run(_ name: String, _ textures: [MTLTexture]) {
            encoder.setComputePipelineState(kernels[name]!)
            encoder.setTextures(textures, range: 0..<textures.count)
            encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        func each(_ name: String) {
            encoder.setComputePipelineState(kernels[name]!)
            encoder.setTexture(flow[0], index: 0)
            encoder.dispatchThreadgroups(MTLSize(width: (Self.count + 63) / 64, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        }
        encoder.setBuffer(flakes, offset: 0, index: 1)
        let first = number == 0, steps = first ? 36 : min(max(Int((dt * 60).rounded()), dt > 0 ? 1 : 0), 4), each1 = first ? 1.0 / 24 : dt / Double(max(steps, 1))
        for i in 0..<steps {
            let time = 20 + storm.time - Double(steps - 1 - i) * each1
            number += 1
            let rows = rows(storm, dt: each1, time: time, globe: globe, style: style, still: false, pixels: 1)
            encoder.setBytes(rows, length: rows.count * 16, index: 0)
            if first, i == 0 { each("stormScatter") }
            run("stormFlow", [flow[0], flow[1]])
            run("stormSpread", [flow[1], spread])
            for _ in 0..<Self.rounds { run("stormPress", [press[0], press[1], spread]); press.swapAt(0, 1) }
            run("stormSettle", [flow[1], flow[0], press[0]])
            run("stormFog", [fog[0], fog[1], flow[0], spread])
            fog.swapAt(0, 1)
            each("stormSnow")
        }
    }

    /// Over everything else. `still`: only its fog.
    func draw(_ storm: StoryStorm, globe: (x: Double, y: Double, r: Double), style: GlobeStyle, still: Bool, pixels: Int, into encoder: MTLRenderCommandEncoder) {
        guard number > 0 else { return }
        var rows = rows(storm, dt: 0, time: 20 + storm.time, globe: globe, style: style, still: still, pixels: pixels)
        if still { rows[0].w = -1 }
        encoder.setRenderPipelineState(fogPipeline)
        encoder.setVertexBytes(rows, length: rows.count * 16, index: 0)
        encoder.setFragmentBytes(rows, length: rows.count * 16, index: 0)
        encoder.setFragmentTexture(fog[0], index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        guard !still else { return }
        var lens = SIMD2(Float(Self.aperture), Float(StoryLens.sharp))
        encoder.setRenderPipelineState(flakePipeline)
        encoder.setVertexBuffer(flakes, offset: 0, index: 1)
        encoder.setVertexBytes(&lens, length: 8, index: 2)
        encoder.setVertexTexture(fog[0], index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Self.count)
    }
}
