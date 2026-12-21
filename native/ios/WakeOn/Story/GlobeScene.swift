import MetalKit
import simd

/// What every ornate globe shares: the pipelines, the trees, the designs already read in.
@MainActor
final class GlobeKit {
    let device: MTLDevice
    let trees: GlobeInside.Trees
    private let library: MTLLibrary
    private var designs: [GlobeStyle: GlobeDesign] = [:]
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    let step, start: MTLComputePipelineState
    let solid, through, open: MTLDepthStencilState
    /// Stands in for a texture that isn't there.
    let blank: MTLTexture

    init?(device: MTLDevice) {
        guard let library = device.makeDefaultLibrary(), let trees = try? GlobeInside.Trees(device: device),
              let step = library.makeFunction(name: "globeSnow").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let start = library.makeFunction(name: "globeSnowStart").flatMap({ try? device.makeComputePipelineState(function: $0) }),
              let blank = GlobeInside.texture(device, Data(count: 4), 1, 1, .rgba8Unorm) else { return nil }
        func depth(_ compare: MTLCompareFunction, _ write: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            return device.makeDepthStencilState(descriptor: d)
        }
        guard let solid = depth(.lessEqual, true), let through = depth(.lessEqual, false), let open = depth(.always, false) else { return nil }
        (self.device, self.library, self.trees, self.step, self.start, self.blank) = (device, library, trees, step, start, blank)
        (self.solid, self.through, self.open) = (solid, through, open)
    }

    /// Reads a design in, away from the main thread.
    func load(_ style: GlobeStyle) async -> Bool {
        guard style != .classic else { return false }
        if designs[style] != nil { return true }
        let device = device
        guard let design = await Task.detached(priority: .userInitiated, operation: { try? GlobeDesign(style, device: device) }).value else { return false }
        designs = [style: design]   // one at a time is plenty
        return true
    }

    func design(_ style: GlobeStyle) -> GlobeDesign? { designs[style] }

    enum Blend { case none, over, cover, add }

    func pipeline(_ vertex: String, _ fragment: String?, _ format: MTLPixelFormat, depth: Bool = false, samples: Int = 1, blend: Blend = .none) -> MTLRenderPipelineState {
        let key = "\(vertex) \(fragment ?? "") \(format.rawValue) \(depth) \(samples) \(blend)"
        if let made = pipelines[key] { return made }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
        d.rasterSampleCount = samples
        if depth { d.depthAttachmentPixelFormat = .depth32Float }
        if format != .invalid {
            let c = d.colorAttachments[0]!
            c.pixelFormat = format
            c.isBlendingEnabled = blend != .none
            switch blend {
            case .none: break
            case .over:
                (c.sourceRGBBlendFactor, c.destinationRGBBlendFactor) = (.sourceAlpha, .oneMinusSourceAlpha)
                (c.sourceAlphaBlendFactor, c.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            case .cover:
                (c.sourceRGBBlendFactor, c.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
                (c.sourceAlphaBlendFactor, c.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            case .add:
                (c.sourceRGBBlendFactor, c.destinationRGBBlendFactor) = (.one, .one)
                (c.sourceAlphaBlendFactor, c.destinationAlphaBlendFactor) = (.one, .one)
            }
        }
        // The shaders ship in the app: if one can't be built, that's a bug to see at once.
        let made = try! device.makeRenderPipelineState(descriptor: d)
        pipelines[key] = made
        return made
    }
}

/// One globe on its table, in its room: the photo, the snow and the light. Draws a frame at a time
/// into its own texture.
@MainActor
final class GlobeScene {
    struct Quality { var flakes: Int, samples: Int; static let live = Quality(flakes: 16_384, samples: 2), film = Quality(flakes: 40_960, samples: 4) }

    let kit: GlobeKit
    let design: GlobeDesign
    let quality: Quality
    private(set) var motion: GlobeMotion
    private var turn: GlobeTurn?
    private var time = 0.0
    private let flakes: MTLBuffer
    private let snow: [MTLTexture]
    private let shadowDepth: MTLTexture
    private var fresh = true
    private var targets: Targets?

    private struct Targets {
        var width: Int, height: Int, place: GlobePlace
        var many, depth, color, room, mirror, mirrorDepth, out: MTLTexture
        var bloom: [MTLTexture]
    }

    init?(_ design: GlobeDesign, kit: GlobeKit, quality: Quality) {
        var quality = quality
        if !kit.device.supportsTextureSampleCount(quality.samples) { quality.samples = 4 }
        (self.kit, self.design, self.quality) = (kit, design, quality)
        motion = GlobeMotion(center: Double(design.info.yc))
        let snow = (0..<3).compactMap { _ in Self.target(kit.device, .r16Float, 256, 256) }
        guard snow.count == 3, let flakes = kit.device.makeBuffer(length: 48 * quality.flakes, options: .storageModePrivate),
              let depth = Self.target(kit.device, .depth32Float, 1024, 1024) else { return nil }
        (self.snow, self.flakes, shadowDepth) = (snow, flakes, depth)
    }

    private static func target(_ device: MTLDevice, _ format: MTLPixelFormat, _ w: Int, _ h: Int, mips: Bool = false, samples: Int = 1) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(w, 1), height: max(h, 1), mipmapped: mips)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples; d.usage = .renderTarget }
        return device.makeTexture(descriptor: d)
    }

    private func resize(_ w: Int, _ h: Int, _ place: GlobePlace) -> Bool {
        if let targets, targets.width == w, targets.height == h, targets.place == place { return true }
        let hdr = MTLPixelFormat.rgba16Float, device = kit.device
        var bloom: [MTLTexture] = [], bw = w / 2, bh = h / 2
        while bloom.count < 6, bw > 8, bh > 8, let t = Self.target(device, hdr, bw, bh) { bloom.append(t); bw /= 2; bh /= 2 }
        guard !bloom.isEmpty, let many = Self.target(device, hdr, w, h, samples: quality.samples), let depth = Self.target(device, .depth32Float, w, h, samples: quality.samples),
              let color = Self.target(device, hdr, w, h), let room = Self.target(device, hdr, w, h), let mirror = Self.target(device, hdr, w / 2, h / 2, mips: true),
              let mirrorDepth = Self.target(device, .depth32Float, w / 2, h / 2), let out = Self.target(device, StoryRenderer.format, w, h) else { return false }
        targets = Targets(width: w, height: h, place: place, many: many, depth: depth, color: color, room: room, mirror: mirror, mirrorDepth: mirrorDepth, out: out, bloom: bloom)
        roomDrawn = false
        return true
    }
    private var roomDrawn = false

    func shake(after wait: Double = 0) { motion.shake(after: wait) }
    func feel(acceleration: SIMD3<Double>, turning: SIMD3<Double>) { motion.phone = (acceleration, turning) }

    /// `inside`: what stands in the ball. `seen`: how far its photo has faded in. `words`: the
    /// plate's. `turn`: where the pages have turned the globe to.
    /// `along`: how far the book's camera has walked along the garland, in screen widths: the room passes behind.
    /// `bare`: the room and the table without the globe.
    func draw(_ inside: GlobeInside, seen: Double, words: MTLTexture?, turn: GlobeTurn, dt: Double, width: Int, height: Int, place: GlobePlace, along: Double = 0, bare: Bool = false, into commands: MTLCommandBuffer) -> MTLTexture? {
        guard resize(width, height, place), let targets else { return nil }
        if fresh, let encoder = commands.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(kit.start)
            encoder.setBuffer(flakes, offset: 0, index: 2)
            encoder.dispatchThreadgroups(MTLSize(width: quality.flakes / 64, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            encoder.endEncoding()
            fresh = false
            settle(commands)
            self.turn = turn
        }
        // The snow, in small steps.
        let steps = dt > 0 ? min(max(Int((dt * 120).rounded()), 1), 8) : 0, from = self.turn ?? turn, seen = seen * turn.clear
        var view = View(self, targets, inside, seen)
        for i in 0..<steps {
        #if DEBUG
            if GPUPasses.skips("snowStep") { break }
        #endif
            let part = Double(i + 1) / Double(steps)
            let fluid = motion.step(dt / Double(steps), GlobeTurn(yaw: from.yaw + (turn.yaw - from.yaw) * part, sway: from.sway + (turn.sway - from.sway) * part, mist: turn.mist))
            if let encoder = Self.compute(commands, "snowStep") {
                encoder.setComputePipelineState(kit.step)
                encoder.setBytes(view.rows, length: view.rows.count * 16, index: 0)
                encoder.setBytes(fluid, length: fluid.count * 16, index: 1)
                encoder.setBuffer(flakes, offset: 0, index: 2)
                encoder.setTexture(snow[2], index: 1)
                encoder.setTexture(inside.top, index: 2)
                encoder.setTextures(view.layers, range: 3..<8)
                encoder.dispatchThreadgroups(MTLSize(width: quality.flakes / 64, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
                encoder.endEncoding()
            }
        }
        if steps == 0 { motion.rest(turn) }
        self.turn = turn
        #if DEBUG
        if steps > 0, !GPUPasses.skips("settle") { settle(commands) }
        #else
        if steps > 0 { settle(commands) }
        #endif
        time += dt
        view = View(self, targets, inside, seen)

        let hdr = MTLPixelFormat.rgba16Float
        func pass(_ texture: MTLTexture?, depth: MTLTexture? = nil, load: MTLLoadAction = .dontCare, clear: Double = 0, resolve: MTLTexture? = nil, keepDepth: Bool = false, _ name: String = "", line: Int = #line) -> MTLRenderCommandEncoder? {
            let d = MTLRenderPassDescriptor()
            if let texture {
                d.colorAttachments[0].texture = texture
                d.colorAttachments[0].loadAction = load
                d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: clear)
                d.colorAttachments[0].storeAction = resolve == nil ? .store : .multisampleResolve
                d.colorAttachments[0].resolveTexture = resolve
            }
            if let depth {
                d.depthAttachment.texture = depth
                d.depthAttachment.loadAction = .clear
                d.depthAttachment.storeAction = keepDepth ? .store : .dontCare
            }
            #if DEBUG
            GPUPasses.shared?.attach(d, name.isEmpty ? "L\(line)" : name)
            #endif
            return commands.makeRenderCommandEncoder(descriptor: d)
        }
        func full(_ fragment: String, to texture: MTLTexture, from sources: [MTLTexture], blend: GlobeKit.Blend = .none, format: MTLPixelFormat = .rgba16Float, _ set: (MTLRenderCommandEncoder) -> Void = { _ in }) {
            guard let e = pass(texture, load: blend == .none ? .dontCare : .load, fragment) else { return }
            e.setRenderPipelineState(kit.pipeline("globeQuad", fragment, format, blend: blend))
            e.setFragmentTextures(sources, range: 0..<sources.count)
            set(e)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }

        // The key light's view, for the base's shadow.
        if let e = pass(nil, depth: shadowDepth, keepDepth: true, "shadow") {
            e.setRenderPipelineState(kit.pipeline("globeShadowVertex", nil, .invalid, depth: true))
            e.setDepthStencilState(kit.solid)
            if !bare { base(e, view, GlobePass(mirror: 0, lod: 0), words, shade: false) }
            e.endEncoding()
        }
        // What the table mirrors.
        let shiny = design.info.table.spec > 0.01
        if let e = pass(targets.mirror, depth: targets.mirrorDepth, load: .clear, "mirror") {
            if shiny, !bare {
                e.setDepthStencilState(kit.solid)
                e.setRenderPipelineState(kit.pipeline("globeBaseVertex", "globeBase", hdr, depth: true))
                base(e, view, GlobePass(mirror: 1, lod: 1), words, shade: true)
                e.setScissorRect(view.rect(mirror: true, targets.mirror.width, targets.mirror.height))
                glass(e, view, inside, "globeGlassIn", GlobePass(mirror: 1, lod: 1), .over, samples: 1)
                e.setDepthStencilState(kit.through)
                glass(e, view, inside, "globeGlassOut", GlobePass(mirror: 1, lod: 1), .add, samples: 1)
            }
            e.endEncoding()
        }
        if shiny, let blit = Self.blit(commands, "mirrorMips") {
            blit.generateMipmaps(for: targets.mirror)
            blit.endEncoding()
        }
        if let room = design.plates, let e = pass(targets.room, "roomPlates") {
            // The far wall, its lamps, what stands before it, and those lamps: back to front.
            var u = room.uniforms(along: along, eye: GlobeRoom.table + view.eye * room.radius)
            func plate(_ texture: MTLTexture, _ row: Int, _ blend: GlobeKit.Blend) {
                e.setRenderPipelineState(kit.pipeline("globeQuad", "globePlate", hdr, blend: blend))
                e.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0)
                e.setFragmentBytes(&u, length: u.count * 16, index: 1)
                var which = u[row]
                e.setFragmentBytes(&which, length: 16, index: 2)
                e.setFragmentTexture(texture, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            func lamps(_ from: Int, _ count: Int) {
                guard let buffer = room.lamps, count > 0 else { return }
                e.setRenderPipelineState(kit.pipeline("globeLampVertex", "globeLamp", hdr, blend: .add))
                e.setVertexBytes(view.rows, length: view.rows.count * 16, index: 0)
                e.setVertexBytes(&u, length: u.count * 16, index: 1)
                e.setVertexBuffer(buffer, offset: from * 32, index: 2)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            }
            plate(room.wall, 2, .none)
            lamps(0, room.count.wall)
            plate(room.mid, 3, .cover)
            lamps(room.count.wall, room.count.mid)
            e.endEncoding()
        } else if !roomDrawn {
            full("globeRoom", to: targets.room, from: [design.background]) { e in
                e.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0)
                e.setFragmentBytes(design.lights, length: design.lights.count * 16, index: 1)
            }
            roomDrawn = true
        }
        if let e = pass(targets.many, depth: targets.depth, resolve: targets.color, "main") {
            let n = quality.samples
            e.setDepthStencilState(kit.open)
            e.setRenderPipelineState(kit.pipeline("globeQuad", "globeCopy", hdr, depth: true, samples: n))
            e.setFragmentTexture(targets.room, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.setDepthStencilState(kit.solid)
            e.setRenderPipelineState(kit.pipeline("globeTableVertex", "globeTable", hdr, depth: true, samples: n, blend: .cover))
            e.setVertexBytes(view.rows, length: view.rows.count * 16, index: 0)
            e.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0)
            e.setFragmentTextures([design.room, shadowDepth, targets.mirror, design.caustic], range: 0..<4)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            if !bare {
                e.setRenderPipelineState(kit.pipeline("globeBaseVertex", "globeBase", hdr, depth: true, samples: n))
                base(e, view, GlobePass(mirror: 0, lod: 0), words, shade: true)
                e.setScissorRect(view.rect(mirror: false, width, height))
                glass(e, view, inside, "globeGlassIn", GlobePass(mirror: 0, lod: 0), .over, samples: n)
                e.setDepthStencilState(kit.through)
                e.setRenderPipelineState(kit.pipeline("globeFlakeVertex", "globeFlake", hdr, depth: true, samples: n, blend: .cover))
                e.setVertexBytes(view.rows, length: view.rows.count * 16, index: 0)
                e.setVertexBuffer(flakes, offset: 0, index: 1)
                e.setVertexTextures([design.room, snow[2], inside.top] + view.layers, range: 0..<8)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: quality.flakes)
                glass(e, view, inside, "globeGlassOut", GlobePass(mirror: 0, lod: 0), .add, samples: n)
            }
            e.endEncoding()
        }
        // Light spilling over on the lens, then the film's response.
        var source = targets.color
        for (i, level) in targets.bloom.enumerated() {
            var first: Float = i == 0 ? 1 : 0
            full("globeDown", to: level, from: [source]) { $0.setFragmentBytes(&first, length: 4, index: 0) }
            source = level
        }
        for i in stride(from: targets.bloom.count - 1, to: 0, by: -1) { full("globeUp", to: targets.bloom[i - 1], from: [targets.bloom[i]], blend: .add) }
        full("globeFinal", to: targets.out, from: [targets.color, targets.bloom[0]], format: StoryRenderer.format) { $0.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0) }
        return targets.out
    }

    private struct GlobePass { var mirror: Float, lod: Float }

    private static func compute(_ commands: MTLCommandBuffer, _ name: String) -> MTLComputeCommandEncoder? {
        #if DEBUG
        if let p = GPUPasses.shared { return p.compute(commands, name) }
        #endif
        return commands.makeComputeCommandEncoder()
    }

    private static func blit(_ commands: MTLCommandBuffer, _ name: String) -> MTLBlitCommandEncoder? {
        #if DEBUG
        if let p = GPUPasses.shared { return p.blit(commands, name) }
        #endif
        return commands.makeBlitCommandEncoder()
    }

    private func base(_ e: MTLRenderCommandEncoder, _ view: View, _ pass: GlobePass, _ words: MTLTexture?, shade: Bool) {
        var pass = pass
        e.setVertexBytes(view.rows, length: view.rows.count * 16, index: 0)
        e.setVertexBytes(&pass, length: 8, index: 2)
        if shade {
            e.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0)
            e.setFragmentBytes(&pass, length: 8, index: 2)
            e.setFragmentTexture(design.room, index: 3)
            e.setFragmentTexture(words ?? kit.blank, index: 4)
        }
        for part in design.parts {
            var m = part.uniforms
            e.setVertexBytes(&m, length: MemoryLayout.size(ofValue: m), index: 1)
            e.setVertexBuffer(part.shape, offset: 0, index: 3)
            e.setVertexTexture(part.relief ?? kit.blank, index: 0)
            if shade {
                e.setFragmentBytes(&m, length: MemoryLayout.size(ofValue: m), index: 1)
                e.setFragmentTextures([part.relief ?? kit.blank, part.color ?? kit.blank, part.material ?? kit.blank], range: 0..<3)
            }
            e.drawIndexedPrimitives(type: .triangle, indexCount: part.index.length / 4, indexType: .uint32, indexBuffer: part.index, indexBufferOffset: 0)
        }
    }

    private func glass(_ e: MTLRenderCommandEncoder, _ view: View, _ inside: GlobeInside, _ fragment: String, _ pass: GlobePass, _ blend: GlobeKit.Blend, samples: Int) {
        var pass = pass
        e.setRenderPipelineState(kit.pipeline("globeQuad", fragment, .rgba16Float, depth: true, samples: samples, blend: blend))
        e.setFragmentBytes(view.rows, length: view.rows.count * 16, index: 0)
        e.setFragmentBytes(&pass, length: 8, index: 2)
        e.setFragmentTextures([design.room, snow[2], inside.top] + view.layers + view.glows, range: 0..<13)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    #if DEBUG
    /// The share of the snow that's lying down, for tests. Waits for the GPU.
    func resting() -> Double {
        let length = flakes.length
        guard let copy = kit.device.makeBuffer(length: length), let commands = kit.device.makeCommandQueue()?.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return 0 }
        blit.copy(from: flakes, sourceOffset: 0, to: copy, destinationOffset: 0, size: length)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let rows = copy.contents().bindMemory(to: SIMD4<Float>.self, capacity: quality.flakes * 3)
        return Double((0..<quality.flakes).filter { rows[$0 * 3].w > 0.5 }.count) / Double(quality.flakes)
    }
    #endif

    /// Heaps the flakes lying down into the drift that's drawn.
    private func settle(_ commands: MTLCommandBuffer) {
        func pass(_ texture: MTLTexture) -> MTLRenderCommandEncoder? {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = texture
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].storeAction = .store
            #if DEBUG
            GPUPasses.shared?.attach(d, "settle")
            #endif
            return commands.makeRenderCommandEncoder(descriptor: d)
        }
        if let e = pass(snow[0]) {
            e.setRenderPipelineState(kit.pipeline("globeSplatVertex", "globeSplat", .r16Float, blend: .add))
            e.setVertexBuffer(flakes, offset: 0, index: 0)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: quality.flakes)
            e.endEncoding()
        }
        for i in 1...2 {
            guard let e = pass(snow[i]) else { continue }
            var step = Float(i)
            e.setRenderPipelineState(kit.pipeline("globeQuad", "globeSplatBlur", .r16Float))
            e.setFragmentBytes(&step, length: 4, index: 0)
            e.setFragmentTexture(snow[i - 1], index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
    }

    /// The numbers the shaders need for a frame: the rows of `GlobeU`.
    @MainActor
    private struct View {
        var rows: [SIMD4<Float>] = []
        var layers: [MTLTexture], glows: [MTLTexture]
        private let vp: simd_float4x4, cam: SIMD3<Float>, ball: SIMD3<Float>, frame: Float, aspect: Float
        /// The eye's height above the table, in ball radii.
        var eye: Float { cam.y }

        init(_ scene: GlobeScene, _ targets: Targets, _ inside: GlobeInside, _ seen: Double) {
            let info = scene.design.info, motion = scene.motion, blank = scene.kit.blank
            let w = Float(targets.width), h = Float(targets.height)
            (aspect, frame) = (w / h, Float(targets.place.frame))
            // Slightly from above, as you'd look at something on a table.
            let far: Float = 11, down: Float = 7.5 * .pi / 180, target = SIMD3(0, Float(targets.place.middle), 0)
            cam = SIMD3(0, target.y + far * sin(down), far * cos(down))
            let fov = 2 * atan(frame / 2 / far), near: Float = 1, back: Float = 80, f = 1 / tan(fov / 2)
            let project = simd_float4x4(SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, back / (near - back), -1), SIMD4(0, 0, near * back / (near - back), 0))
            vp = project * Self.look(from: cam, at: target, up: SIMD3(0, 1, 0))
            func turned(_ q: simd_quatd) -> simd_float3x3 { simd_float3x3(simd_quatf(ix: Float(q.imag.x), iy: Float(q.imag.y), iz: Float(q.imag.z), r: Float(q.real))) }
            // The stand turns with the pages; what's in the ball has its own frame.
            let stand = turned(motion.q), r = turned(motion.inside), turn = scene.turn ?? GlobeTurn()
            ball = SIMD3<Float>(motion.center)
            let pos = SIMD3<Float>(motion.pos), model = simd_float4x4(SIMD4(stand[0], 0), SIMD4(stand[1], 0), SIMD4(stand[2], 0), SIMD4(pos, 1))
            // The mist winds up towards the half turn and unwinds after it.
            let round = turn.yaw / (2 * .pi), whirl = Float(2 * .pi * (round - round.rounded(.down) - 0.5))
            let key = SIMD3(info.keyDir[0], info.keyDir[1], info.keyDir[2]), middle = SIMD3(0, info.height / 2, 0)
            let ortho = simd_float4x4(SIMD4(1 / 3.2, 0, 0, 0), SIMD4(0, 1 / 3.2, 0, 0), SIMD4(0, 0, -1 / 15, 0), SIMD4(0, 0, -1 / 15, 1))
            let light = ortho * Self.look(from: middle + key * 8, at: middle, up: abs(key.y) > 0.95 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))
            for m in [vp, vp.inverse, light, model] { rows += [m[0], m[1], m[2], m[3]] }
            rows += [SIMD4(r[0], 0), SIMD4(r[1], 0), SIMD4(r[2], 0)]
            let pixel = frame / h, flat = r.transpose
            rows += [SIMD4(cam, pixel / far), SIMD4(ball, 0.048 * 32800 / (9.05 * Float(scene.quality.flakes))),
                     SIMD4(flat * (cam - ball), log2(pixel * (512 / 1.6) / 1.3)), SIMD4(flat * key, info.emis)]
            typealias D = GlobeDesign
            rows += [D.v(info.key, Float(scene.time.truncatingRemainder(dividingBy: 1000))), D.v(info.amb, info.glassRefl), D.v(info.table.a, info.table.kind), D.v(info.table.b, info.table.rough),
                     D.v(info.tableLight, info.table.spec), D.v(info.baseCol, info.footR), D.v(info.glow, info.collarY), D.v(info.rim, info.table.dof),
                     SIMD4(key, Float(max(motion.pos.y, 0))), D.v(info.keyCol, whirl), SIMD4(w, h, far, 0.012), D.v(info.glitter, Float(turn.mist))]
            let cards = inside.layers.prefix(5), lamps = scene.kit.trees.lamps
            rows += [SIMD4(info.mix[0], info.mix[1], Float(cards.count), Float(scene.design.lights.count / 2)),
                     SIMD4(info.exposure, info.bloom / Float(targets.bloom.count), 0, 0.004), SIMD4(info.lights.bokehR, 0, 0, 0)]
            let empty = 5 - cards.count
            rows += cards.map { SIMD4($0.z, $0.thick, $0.card ? 1 : 0, $0.photo ? Float(seen) : 1) } + Array(repeating: .zero, count: empty)
            rows += cards.map(\.rect) + Array(repeating: SIMD4(0, 0, 1, 1), count: empty)
            rows += (0..<4).map { $0 < lamps.count ? lamps[$0].0 : SIMD4(0, 0, 0, 1) } + (0..<4).map { $0 < lamps.count ? lamps[$0].1 : .zero }
            layers = cards.map(\.texture) + Array(repeating: blank, count: empty)
            glows = cards.map { $0.glow ?? blank } + Array(repeating: blank, count: empty)
        }

        private static func look(from eye: SIMD3<Float>, at: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
            let z = simd_normalize(eye - at), x = simd_normalize(simd_cross(up, z)), y = simd_cross(z, x)
            return simd_float4x4(SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0), SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1))
        }

        /// The ball on screen, with a margin.
        func rect(mirror: Bool, _ w: Int, _ h: Int) -> MTLScissorRect {
            var c = ball
            if mirror { c.y = -c.y }
            let p = vp * SIMD4(c, 1), x = p.x / p.w, y = -p.y / p.w, ry = 1.06 / (frame / 2) * 11 / simd_length(cam - c), rx = ry / aspect
            func place(_ v: Float, _ n: Int) -> Int { Int(min(max(v * 0.5 + 0.5, 0), 1) * Float(n)) }
            let x0 = min(place(x - rx, w), w - 1), y0 = min(place(y - ry, h), h - 1)
            return MTLScissorRect(x: x0, y: y0, width: max(min(place(x + rx, w) + 1, w) - x0, 1), height: max(min(place(y + ry, h) + 1, h) - y0, 1))
        }
    }
}

/// Where the globe is in the picture: how tall the picture is, and the height above the table at
/// its middle, in ball radii.
struct GlobePlace: Equatable { var frame: Double, middle: Double }
