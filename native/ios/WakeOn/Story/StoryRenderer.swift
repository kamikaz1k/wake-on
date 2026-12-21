import MetalKit

/// Draws the book with Metal, on screen or into the film, and looks after its pictures.
@MainActor
final class StoryRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private struct Picture { var texture: MTLTexture; var since: Double }
    private var pictures: [String: Picture] = [:]
    private var asked: Set<String> = []
    /// Photos that couldn't be had, so nothing waits for them.
    private var missing: Set<String> = []
    static let format = MTLPixelFormat.bgra8Unorm
    /// Seconds a picture takes to fade in.
    static let fade = 1.2

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "storyVertex")
        d.fragmentFunction = library.makeFunction(name: "storyFragment")
        let color = d.colorAttachments[0]!
        color.pixelFormat = Self.format
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
        #if DEBUG
        GPUPasses.shared?.setUp(device)
        #endif
    }

    /// How much of a picture shows, fading in from when it was ready.
    func shown(_ key: String, now: Double) -> Double {
        pictures[key].map { StoryStage.ease((now - $0.since) / Self.fade) } ?? 0
    }

    func has(_ key: String) -> Bool { pictures[key] != nil }

    /// How much of what a page shows is there, 0…1. 1 once the last of it has begun to fade in.
    func ready(_ book: StoryBook, page: Int, now: Double) -> Double {
        var since = ["garland", "ornament", "cover"].map { pictures[$0]?.since }
        let (globe, photos) = Self.needs(book, page)
        if book.style == .classic { since += globe.map { pictures["main-\($0)"]?.since ?? (missing.contains($0) ? 0 : nil) } }
        else {
            since.append(scene?.design.style == book.style ? sceneSince : nil)
            since += globe.map { insides[$0]?.since ?? (missing.contains($0) ? 0 : nil) }
        }
        since += photos.map { pictures["small-\($0)"]?.since ?? (missing.contains($0) ? 0 : nil) }
        let there = since.compactMap { $0 }
        // The last one is nearly in by the time anyone can see it.
        guard there.count == since.count, let last = there.max() else { return 0.95 * Double(there.count) / Double(since.count) }
        return now - last > Self.fade * 0.35 ? 1 : 0.95
    }

    /// The photos a page shows: in its globe, and in its ornaments.
    static func needs(_ book: StoryBook, _ page: Int) -> (globe: [String], small: [String]) {
        if book.pages.indices.contains(page - 1) { return ([book.pages[page - 1].main], Array(book.pages[page - 1].photos.dropFirst())) }
        let months = book.pages.map(\.main)
        if page > 0 { return ([], months) }
        return book.style == .classic ? (Array(book.cover.prefix(1)), months) : (Array(book.cover.prefix(1)), Array(book.cover.dropFirst()))
    }

    /// Whether a photo can be shown in the globe yet.
    func stands(_ photo: String) -> Bool { insides[photo] != nil || has("main-\(photo)") }

    // MARK: The ornate globes

    private lazy var kit = GlobeKit(device: device)
    private lazy var lenses = StoryBokeh(device: device)
    private var scene: GlobeScene?
    /// When the globe in use was ready, to fade it in.
    private var sceneSince = 0.0
    private var insides: [String: (inside: GlobeInside, since: Double, cut: StoryArt.Cut)] = [:]
    private var engravings: [String: MTLTexture] = [:]
    private lazy var empty = kit.flatMap { GlobeInside(photo: nil, people: nil, trees: $0.trees, device: device) }
    /// How much of the screen's detail the live globe is drawn in, as the phone can keep up.
    private var pace = GlobePace(), lastFrame = 0.0
    /// Half covered by something else to look at: lighter to draw, and no measure of how the phone keeps up.
    var calm = false
    /// The GPU's time for a frame, lately.
    var spent: Double { pace.busy }

    // MARK: Live Photos

    /// The ones that can play, by photo; on screen, and for the film.
    private var clips: [String: StoryClipPlayer] = [:], filmClips: [String: StoryClipPlayer] = [:]
    private var files: [String: URL] = [:]
    /// Photos with nothing to play.
    private var motionless: Set<String> = []
    private var readying: Task<Void, Never>?

    /// Plays the Live Photo in the globe of this page, once it's ready, and then gets its
    /// neighbours ready. Nil stops them.
    func play(_ book: StoryBook, page: Int?) {
        let pages = book.moves && book.style != .classic ? page.map { [$0, $0 + 1, $0 - 1] } ?? [] : []
        let photos = pages.compactMap { Self.globePhoto(book, $0) }
        clips = clips.filter { !$0.value.resting || photos.prefix(1).contains($0.key) }
        for (photo, clip) in clips { clip.plays = photos.first == photo || (!photos.isEmpty && clip.plays) }
        // What's two pages away isn't in sight.
        if !photos.isEmpty { clips = clips.filter { photos.contains($0.key) } }
        readying?.cancel()
        readying = Task {
            for (i, photo) in photos.enumerated() where clips[photo] == nil {
                guard let url = await clip(photo), !Task.isCancelled else { if Task.isCancelled { return }; continue }
                if i == 0, let kit, let inside = insides[photo]?.inside { clips[photo] = StoryClipPlayer(url, in: inside, trees: kit.trees, device: device) }
            }
        }
    }

    private static func globePhoto(_ book: StoryBook, _ page: Int) -> String? { page == 0 ? book.cover.first : book.pages.indices.contains(page - 1) ? book.pages[page - 1].main : nil }

    /// A photo's clip, made if need be; nil when it isn't a Live Photo, or can't be used.
    private func clip(_ photo: String) async -> URL? {
        // It's fitted to the photo, which may still be on its way.
        for _ in 0..<60 where insides[photo] == nil && !missing.contains(photo) {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return nil }
        }
        guard let cut = insides[photo]?.cut else { return nil }
        if let url = files[photo], FileManager.default.fileExists(atPath: url.path) { return url }
        guard !motionless.contains(photo) else { return nil }
        // Not for one that's only passed by, or while the next is tried on.
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled else { return nil }
        let work = Task.detached(priority: .utility) { try await StoryClip.file(photo, as: cut) }
        do {
            let url = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            files[photo] = url
            return url
        } catch is CancellationError {
        } catch StoryClip.Failure.notLive { motionless.insert(photo)
        } catch {
            if !Task.isCancelled { motionless.insert(photo); VoiceSessionController.appLog("story_clip failed \(error)") }
        }
        return nil
    }

    /// Every clip the book needs, for the film.
    func gather(_ book: StoryBook, progress: (Double) -> Void) async {
        filmClips = [:]
        readying?.cancel()
        guard book.moves, book.style != .classic else { return }
        for page in 0...book.pages.count where !Task.isCancelled {
            if let photo = Self.globePhoto(book, page) { _ = await clip(photo) }
            progress(Double(page + 1) / Double(book.pages.count + 1))
        }
    }

    /// What stands in the globe now: the photo, or its Live Photo at this moment.
    private func living(_ photo: String, _ inside: GlobeInside, moves: Bool, dt: Double, film: Bool, into commands: MTLCommandBuffer) -> GlobeInside {
        if !film { return clips[photo]?.step(dt, into: commands) ?? inside }
        guard moves else { return inside }
        if filmClips[photo] == nil, let url = files[photo], let kit {
            filmClips = [:]   // one at a time is plenty
            filmClips[photo] = StoryClipPlayer(url, in: inside, trees: kit.trees, device: device, film: true)
        }
        return filmClips[photo]?.step(dt, into: commands) ?? inside
    }

    func shake(after wait: Double = 0) { scene?.shake(after: wait) }
    func feel(acceleration: SIMD3<Double>, turning: SIMD3<Double>) { scene?.feel(acceleration: acceleration, turning: turning) }

    /// A globe of its own for the film, with more snow, so the one on screen isn't disturbed.
    func filmGlobe(_ style: GlobeStyle) -> GlobeScene? { kit.flatMap { kit in kit.design(style).flatMap { GlobeScene($0, kit: kit, quality: .film) } } }

    /// Draws the globe for a moment in the book, for the sprite that shows it. `film`: its globe.
    private func globe(_ moment: StoryStage.Moment, of stage: StoryStage, dt: Double, now: Double, size: CGSize, film: GlobeScene?, into commands: MTLCommandBuffer) {
        guard moment.alpha > 0, let globe = film ?? scene, globe.design.style == stage.book.style, let empty else { return }
        let (photo, words) = stage.contents(moment.index), standing = photo.flatMap { insides[$0] }
        let seen = standing.map { film != nil ? 1 : StoryStage.ease((now - $0.since) / Self.fade) } ?? 0
        if engravings[words] == nil, let image = globe.design.engraving(words) { engravings[words] = GlobeInside.texture(device, image) }
        // Behind the storm nobody can tell, and the storm needs the GPU as well.
        let scale = film != nil ? 1 : air != nil ? min(pace.detail, 0.5) : calm ? min(pace.detail, 0.6) : pace.detail
        let inside = standing.flatMap { standing in photo.map { living($0, standing.inside, moves: stage.book.moves, dt: dt, film: film != nil, into: commands) } }
        guard let texture = globe.draw(inside ?? empty, seen: seen, words: engravings[words], turn: moment.turn, dt: dt,
                                       width: Int(size.width * scale), height: Int(size.height * scale), place: moment.place, along: moment.along, bare: stage.bare, into: commands) else { return }
        pictures["globe"] = Picture(texture: texture, since: film == nil ? sceneSince : -.infinity)
        if film == nil {
            commands.addCompletedHandler { [weak self] buffer in
                let spent = buffer.gpuEndTime - buffer.gpuStartTime
                Task { @MainActor in self?.pace.spent(spent) }
            }
            let before = pace.detail
            if air == nil, !calm, pace.frame(after: now - lastFrame) {
                VoiceSessionController.appLog(String(format: "story_globe gpu_ms=%.1f late=%.2f detail=%.2f->%.2f heat=%d", pace.lastSpent * 1000, pace.lastLate, before, pace.detail, ProcessInfo.processInfo.thermalState.rawValue))
            }
            lastFrame = now
        }
    }

    /// Gets the book's style ready, and lets go of what another one needed.
    private func dress(_ book: StoryBook) async {
        func forget(_ prefixes: [String]) {
            for p in prefixes {
                asked = asked.filter { !$0.hasPrefix(p) }
                pictures = pictures.filter { !$0.key.hasPrefix(p) }
            }
        }
        guard book.style != .classic else {
            (scene, insides, engravings, clips) = (nil, [:], [:], [:])
            forget(["inside-", "globe"])
            return
        }
        forget(["main-", "cut-"])
        guard scene?.design.style != book.style, let kit, await kit.load(book.style), !Task.isCancelled, let design = kit.design(book.style) else { return }
        scene = GlobeScene(design, kit: kit, quality: .live)
        scene?.shake(after: Self.fade)   // once it can be seen
        // The one before fades into it.
        pictures["globe-before"] = pictures["globe"]
        pictures["globe"] = nil
        engravings = [:]
        sceneSince = CACurrentMediaTime()
    }

    /// `still`: no fade, for words that change while they show.
    func set(_ key: String, _ image: CGImage?, still: Bool = false) {
        guard let image, let canvas = StoryArt.canvas(image.width, image.height) else { return }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: image.width, height: image.height, mipmapped: true)
        d.usage = .shaderRead
        guard let data = canvas.data, let texture = device.makeTexture(descriptor: d) else { return }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: image.width * 4)
        if let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        pictures[key] = Picture(texture: texture, since: still ? -.infinity : CACurrentMediaTime())
    }

    /// A large picture, made ready off the main thread; nothing if it's there or on its way.
    func load(_ key: String, _ make: @escaping @Sendable () -> CGImage?) async {
        guard pictures[key] == nil, !arriving.contains(key) else { return }
        arriving.insert(key)
        let device = device, format = Self.format
        let texture = await Task.detached(priority: .userInitiated) { () -> MTLTexture? in
            guard let image = make(), let canvas = StoryArt.canvas(image.width, image.height) else { return nil }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: image.width, height: image.height, mipmapped: true)
            d.usage = .shaderRead
            guard let data = canvas.data, let texture = device.makeTexture(descriptor: d) else { return nil }
            texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: data, bytesPerRow: image.width * 4)
            return texture
        }.value
        // Dropped while it was being made: it's no longer wanted.
        guard arriving.remove(key) != nil, let texture else { return }
        if let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        pictures[key] = Picture(texture: texture, since: CACurrentMediaTime())
    }
    private var arriving: Set<String> = []
    func drop(_ key: String) { pictures[key] = nil; arriving.remove(key) }

    /// Makes everything the book needs that isn't there yet: what the page in view shows, then the
    /// globes, then the rest. `progress`: 0…1.
    func prepare(_ book: StoryBook, page: Int = 0, progress: (Double) -> Void = { _ in }) async {
        if !has("garland") {
            let device = device, trim = await Task.detached(priority: .userInitiated) { try? StoryTrim.textures(device: device) }.value
            if trim == nil { VoiceSessionController.appLog("story_trim missing") }
            for (key, texture) in trim ?? [:] { pictures[key] = Picture(texture: texture, since: CACurrentMediaTime()) }
        }
        words(book)
        await dress(book)
        let first = Self.needs(book, page)
        forget(book)
        for id in first.globe where !Task.isCancelled { await stand(id, in: book) }
        for id in first.small where !Task.isCancelled { await hang(id) }
        let globes = book.pages.map(\.main) + book.cover.prefix(1).filter { id in !book.pages.contains { $0.main == id } }
        let small = book.pages.flatMap(\.photos) + book.cover.dropFirst().filter { id in !book.pages.contains { $0.photos.contains(id) } }
        let total = Double(globes.count + small.count)
        var done = 0.0
        for id in globes where !Task.isCancelled {
            await stand(id, in: book)
            done += 1
            progress(done / total)
        }
        for id in small where !Task.isCancelled {
            await hang(id)
            done += 1
            progress(done / total)
        }
    }

    /// Lets go of photos that were only tried on, but for the last few: one may still be in view.
    private func forget(_ book: StoryBook) {
        let kept = Set(book.pages.map(\.main) + book.cover.prefix(1)), others = insides.filter { !kept.contains($0.key) }.sorted { $0.value.since > $1.value.since }
        for (id, _) in others.dropFirst(4) { insides[id] = nil; clips[id] = nil; asked.remove("inside-\(id)") }
    }

    /// Gets a photo ready to stand in the globe.
    private func stand(_ id: String, in book: StoryBook) async {
        // A globe that's still empty. Looking for its photo would have iOS ask for the library.
        guard !id.isEmpty else { missing.insert(id); return }
        if book.style != .classic {
            if asked.insert("inside-\(id)").inserted {
                if let kit, let globe = await StoryArt.globe(id, behind: true) {
                    let trees = kit.trees, device = device
                    let inside = await Task.detached(priority: .userInitiated) { GlobeInside(photo: globe.behind ?? globe.photo, people: globe.people, trees: trees, device: device) }.value
                    insides[id] = inside.map { ($0, CACurrentMediaTime(), globe.cut) }
                } else {
                    asked.remove("inside-\(id)"); missing.insert(id)
                }
            }
        } else if asked.insert("main-\(id)").inserted {
            if let globe = await StoryArt.globe(id) {
                set("main-\(id)", globe.photo)
                set("cut-\(id)", globe.people)
            } else {
                asked.remove("main-\(id)"); missing.insert(id)
            }
        }
    }

    /// Gets a photo ready for an ornament.
    private func hang(_ id: String) async {
        guard asked.insert("small-\(id)").inserted else { return }
        if let image = await StoryArt.small(id) { set("small-\(id)", image) } else { asked.remove("small-\(id)"); missing.insert(id) }
    }

    /// What each frame of the storm took the GPU, in seconds.
    private(set) var stormCost: [Double] = []
    /// The blizzard, while there is one.
    private(set) var air: StormAir?
    private var written: [String: String] = [:]

    /// Draws the words that changed.
    func words(_ book: StoryBook) {
        func write(_ key: String, _ text: String, _ image: () -> CGImage?) {
            guard written[key] != text else { return }
            let first = written.updateValue(text, forKey: key) == nil
            set(key, image(), still: !first)
        }
        write("cover", book.title + "\n" + book.dedication) { StoryArt.cover(book) }
        write("letter", book.letter) { StoryArt.letter(book.letter) }
        write("plate-year", "\(book.year)") { StoryArt.plate("\(book.year)") }
        for page in book.pages {
            write("line-\(page.month)", page.line) { StoryArt.line(page.line) }
            write("plate-\(page.month)", page.name) { StoryArt.plate(page.name) }
        }
    }

    /// Nil when there's nothing to draw into.
    func encode(_ draws: [StoryDraw], to pass: MTLRenderPassDescriptor, height: Double, lens: Bool = false, globe: (moment: StoryStage.Moment, stage: StoryStage, dt: Double, now: Double, film: GlobeScene?)? = nil,
                storm: (storm: StoryStorm, globe: (x: Double, y: Double, r: Double), style: GlobeStyle, dt: Double, still: Bool)? = nil) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        // Out-of-focus ornaments lit once each, for the live book; still pictures and films keep the
        // longer way, the same to look at.
        var draws = draws, atlas: MTLTexture?
        #if DEBUG
        let lens = lens && UserDefaults.standard.string(forKey: "story-lens") != "off"
        #endif
        if lens, let lenses, let blank, let target = pass.colorAttachments[0].texture {
            (draws, atlas) = lenses.prepare(draws, width: target.width, picture: { [pictures, blank] in $0.flatMap { pictures[$0]?.texture } ?? blank },
                                            ornament: pictures["ornament"]?.texture ?? blank, rooms: pictures["rooms"]?.texture ?? blank, into: buffer)
        }
        let sprites = draws.map(\.sprite)
        if let globe, let target = pass.colorAttachments[0].texture {
            self.globe(globe.moment, of: globe.stage, dt: globe.dt, now: globe.now, size: CGSize(width: target.width, height: target.height), film: globe.film, into: buffer)
        }
        if storm == nil { air = nil } else if air == nil { air = StormAir(device: device) }
        if let storm { air?.step(storm.storm, dt: storm.dt, height: height, globe: storm.globe, style: storm.style, into: buffer) }
        if storm != nil {
            buffer.addCompletedHandler { [weak self] buffer in
                let spent = buffer.gpuEndTime - buffer.gpuStartTime
                Task { @MainActor in self?.stormCost.append(spent) }
            }
        }
        #if DEBUG
        if let p = GPUPasses.shared { p.attach(pass, GPUPasses.split ? draws.first.map { $0.texture ?? StorySprite.Kind(rawValue: $0.sprite.look.y).map { "\($0)" } ?? "?" } ?? "none" : "sprites"); p.finish(buffer) }
        #endif
        guard var encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        defer {
            if let storm { air?.draw(storm.storm, globe: storm.globe, style: storm.style, still: storm.still, pixels: pass.colorAttachments[0].texture?.width ?? 1, into: encoder) }
            encoder.endEncoding()
        }
        guard !sprites.isEmpty else { return buffer }
        guard let data = device.makeBuffer(bytes: sprites, length: MemoryLayout<StorySprite>.stride * sprites.count) else { return buffer }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(data, offset: 0, index: 0)
        var h = Float(height)
        encoder.setVertexBytes(&h, length: 4, index: 1)
        // What every crystal and ornament looks things up in.
        for (index, key) in ["crystal", "ornament", "rooms", "garland-rim"].enumerated() { encoder.setFragmentTexture(pictures[key]?.texture ?? blank, index: index + 1) }
        // Runs that share a picture go together.
        var start = 0
        while start < draws.count {
            var end = start + 1
            while end < draws.count, draws[end].texture == draws[start].texture { end += 1 }
            let texture = draws[start].texture == StoryBokeh.key ? atlas ?? blank : draws[start].texture.flatMap { pictures[$0]?.texture } ?? blank
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: end - start, baseInstance: start)
            #if DEBUG
            // Each run its own pass, to be timed by itself.
            if GPUPasses.split, end < draws.count, let next = pass.copy() as? MTLRenderPassDescriptor {
                encoder.endEncoding()
                next.colorAttachments[0].loadAction = .load
                GPUPasses.shared?.attach(next, draws[end].texture ?? StorySprite.Kind(rawValue: draws[end].sprite.look.y).map { "\($0)" } ?? "?")
                guard let more = buffer.makeRenderCommandEncoder(descriptor: next) else { return buffer }
                encoder = more
                encoder.setRenderPipelineState(pipeline)
                encoder.setVertexBuffer(data, offset: 0, index: 0)
                encoder.setVertexBytes(&h, length: 4, index: 1)
                for (index, key) in ["crystal", "ornament", "rooms", "garland-rim"].enumerated() { encoder.setFragmentTexture(pictures[key]?.texture ?? blank, index: index + 1) }
            }
            #endif
            start = end
        }
        return buffer
    }

    /// One of the book's photos in a design, by itself on clear, to choose it by. Nil until both are ready.
    func sample(_ photo: String, in design: OrnamentDesign, of book: StoryBook, side: Int) async -> CGImage? {
        guard has("ornament"), has("small-\(photo)") else { return nil }
        return await still(StoryStage(book: book, height: 1).sample(photo, in: design, t: 2), side: side)
    }

    /// What can stand at the top of the tree, by itself on clear.
    func sample(_ design: TreeTop, of book: StoryBook, side: Int) async -> CGImage? {
        guard has(design.picture ?? "crystal") else { return nil }
        return await still(StoryStage(book: book, height: 1).sample(design), side: side)
    }

    private func still(_ draws: [StoryDraw], side: Int) async -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: side, height: side, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        guard let target = device.makeTexture(descriptor: d), let canvas = StoryArt.canvas(side, side), let data = canvas.data else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let commands = encode(draws, to: pass, height: 1) else { return nil }
        await withCheckedContinuation { done in
            commands.addCompletedHandler { _ in done.resume() }
            commands.commit()
        }
        guard commands.status == .completed else { return nil }
        target.getBytes(data, bytesPerRow: canvas.bytesPerRow, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return canvas.makeImage()
    }

    /// The cover's globe by itself, for the main screen (`StoryKeepsake`). Nil until its photo is ready.
    func keepsake(_ book: StoryBook) async -> CGImage? {
        guard book.style != .classic, let photo = book.cover.first, insides[photo] != nil, let globe = kit?.design(book.style).flatMap({ design in kit.flatMap { GlobeScene(design, kit: $0, quality: .live) } }) else { return nil }
        var still = book
        still.moves = false
        let width = 900, height = 1956, stage = StoryStage(book: still, height: Double(height) / Double(width))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        guard let moment = stage.moment(at: 0), let target = device.makeTexture(descriptor: d), let canvas = StoryArt.canvas(width, height), let data = canvas.data else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let draws = stage.draws(at: 0, t: 0, stir: 0, sinceEnd: 0) { $0 == "globe" ? 1 : 0 }.filter { $0.texture == "globe" }
        // A few frames, for the snow to come to rest.
        for _ in 0..<8 {
            // The book goes on being drawn in between.
            let shown = pictures["globe"]
            let commands = encode(draws, to: pass, height: stage.height, globe: (moment, stage, 1.0 / 30, 0, globe))
            pictures["globe"] = shown
            guard let commands, !Task.isCancelled else { return nil }
            await withCheckedContinuation { done in
                commands.addCompletedHandler { _ in done.resume() }
                commands.commit()
            }
            guard commands.status == .completed else { return nil }
        }
        target.getBytes(data, bytesPerRow: canvas.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return canvas.makeImage().flatMap { StoryKeepsake.cut($0, book.style) }
    }

    /// Clear, for sprites without a picture.
    private lazy var blank: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: 1, height: 1, mipmapped: false)
        let texture = device.makeTexture(descriptor: d)
        var zero: UInt32 = 0
        texture?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
        return texture
    }()
}

/// How much detail the live globe is drawn in: as much as can be had without missing frames. The
/// GPU's own time says little, as its clock slows down whenever it has time left (an iPhone took
/// 16 ms at any detail), so less detail takes both: frames that come late, and a busy GPU.
struct GlobePace {
    private(set) var detail = 0.7, lastSpent = 0.0, lastLate = 0.0
    /// Not to be tried again, once it was too much.
    private var most = 0.9
    private var frames = 0, late = 0, calm = 0
    private(set) var busy = 0.0

    mutating func spent(_ seconds: Double) { busy = busy == 0 ? seconds : busy * 0.9 + seconds * 0.1 }

    /// True when the detail has just changed.
    mutating func frame(after interval: Double) -> Bool {
        // Longer than that, the app was doing something else.
        guard interval < 0.25 else { return false }
        frames += 1
        if interval > 0.025 { late += 1 }
        guard frames >= 90 else { return false }
        let before = detail
        (lastSpent, lastLate) = (busy, Double(late) / Double(frames))
        if lastLate > 0.15, busy > 0.013 {
            most = detail * 0.95
            detail = max(detail * 0.85, 0.45)
            calm = 0
        } else if lastLate < 0.03 {
            calm += 1
            if calm >= 3 { detail = max(detail, min(detail * 1.12, most)); calm = 0 }
        }
        (frames, late) = (0, 0)
        return detail != before
    }
}
