import simd
import Metal
import UIKit
import XCTest
@testable import WakeOn

/// The book's garland, tree and crystal, drawn as whole pages. `TRIM_OUT=<folder>`
/// (TEST_RUNNER_TRIM_OUT for xcodebuild) saves them at a phone's size; `TRIM_PHOTOS=<folder>` hangs
/// the pictures in it instead of the drawn ones.
@MainActor
final class StoryTrimTests: XCTestCase {
    /// Crystals turn slowly: nothing about one jumps between two frames, or it flickers.
    func testOrnamentsDoNotFlicker() {
        let months = StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: (0..<4).map { StoryPhoto(id: "m\(m)-\($0)", date: start.addingTimeInterval(Double($0) * 86_400)) }, total: 4)
        }
        let stage = StoryStage(book: StoryBook(months: months, words: StoryWords()), height: 2.17)
        func crystals(_ position: Double, _ t: Double) -> [SIMD4<Float>] {
            stage.draws(at: position, t: t, stir: 0, sinceEnd: 0) { _ in 1 }.map(\.sprite).filter { $0.look.y == StorySprite.Kind.crystal.rawValue }.map(\.extra)
        }
        for i in 0..<300 {
            let t = 40 + Double(i) / 60, sliding = 2 + Double(i) / 3000
            for (a, b) in [(crystals(2, t), crystals(2, t + 1 / 60)), (crystals(sliding, t), crystals(sliding + 0.0003, t + 1 / 60))] {
                XCTAssertFalse(a.isEmpty)
                for (one, next) in zip(a, b) { XCTAssertLessThan(abs(one.x - next.x), 0.02) }
            }
        }
    }

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var saving: Bool { env["TRIM_OUT"] != nil }
    private static let phone = 2868.0 / 1320

    /// Someone drawn: enough of a face to tell whether it still reads in an ornament.
    private func portrait(_ seed: Int) -> CGImage {
        let s: CGFloat = 384, canvas = StoryArt.canvas(Int(s), Int(s))!
        func h(_ n: Int) -> CGFloat { CGFloat(StoryStage.hash(Double(seed * 31 + n))) }
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) { canvas.setFillColor(red: r, green: g, blue: b, alpha: a) }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { canvas.fillEllipse(in: CGRect(x: (x - w / 2) * s, y: (y - h / 2) * s, width: w * s, height: h * s)) }
        // Somewhere out of focus behind them.
        let sky = CGGradient(colorsSpace: nil, colors: [UIColor(hue: h(1), saturation: 0.35, brightness: 0.85, alpha: 1).cgColor,
                                                        UIColor(hue: h(1) + 0.08, saturation: 0.5, brightness: 0.45, alpha: 1).cgColor] as CFArray, locations: nil)!
        canvas.drawLinearGradient(sky, start: CGPoint(x: 0, y: s), end: CGPoint(x: s * 0.3, y: 0), options: [])
        for i in 0..<9 { fill(1, 0.95, 0.8, 0.18); oval(h(10 + i), 0.4 + 0.6 * h(20 + i), 0.12 + 0.1 * h(30 + i), 0.12 + 0.1 * h(30 + i)) }
        let skin: [(CGFloat, CGFloat, CGFloat)] = [(0.96, 0.80, 0.69), (0.87, 0.67, 0.53), (0.62, 0.44, 0.33), (0.99, 0.86, 0.76)]
        let hair: [(CGFloat, CGFloat, CGFloat)] = [(0.12, 0.09, 0.08), (0.35, 0.22, 0.12), (0.75, 0.6, 0.35), (0.5, 0.5, 0.52)]
        func person(_ x: CGFloat, _ y: CGFloat, _ k: CGFloat, _ n: Int) {
            let (r, g, b) = skin[(seed + n) % 4], (hr, hg, hb) = hair[(seed / 2 + n) % 4]
            fill(h(40 + n) * 0.7 + 0.15, h(41 + n) * 0.6 + 0.15, h(42 + n) * 0.7 + 0.2); oval(x, y - 0.50 * k, 0.72 * k, 0.60 * k)   // shoulders
            fill(r * 0.9, g * 0.88, b * 0.86); oval(x, y - 0.22 * k, 0.14 * k, 0.2 * k)                                             // neck
            fill(hr, hg, hb); oval(x, y + 0.04 * k, 0.40 * k, 0.48 * k)                                                             // hair
            if (seed + n) % 2 == 0 { oval(x, y - 0.12 * k, 0.46 * k, 0.5 * k) }
            fill(r, g, b); oval(x, y - 0.02 * k, 0.31 * k, 0.40 * k)                                                                // face
            fill(r * 0.93, g * 0.86, b * 0.84); oval(x - 0.085 * k, y - 0.07 * k, 0.07 * k, 0.05 * k); oval(x + 0.085 * k, y - 0.07 * k, 0.07 * k, 0.05 * k)
            fill(hr, hg, hb); oval(x, y + 0.15 * k, 0.33 * k, 0.16 * k)                                                             // fringe
            fill(1, 1, 1); oval(x - 0.07 * k, y + 0.01 * k, 0.07 * k, 0.035 * k); oval(x + 0.07 * k, y + 0.01 * k, 0.07 * k, 0.035 * k)
            fill(0.15, 0.1, 0.08); oval(x - 0.07 * k, y + 0.01 * k, 0.034 * k, 0.034 * k); oval(x + 0.07 * k, y + 0.01 * k, 0.034 * k, 0.034 * k)
            fill(hr, hg, hb); oval(x - 0.07 * k, y + 0.055 * k, 0.09 * k, 0.014 * k); oval(x + 0.07 * k, y + 0.055 * k, 0.09 * k, 0.014 * k)
            fill(r * 0.86, g * 0.78, b * 0.74); oval(x, y - 0.055 * k, 0.04 * k, 0.03 * k)                                          // nose
            fill(0.72, 0.25, 0.27); oval(x, y - 0.115 * k, 0.12 * k, 0.045 * k)
            fill(r, g, b); oval(x, y - 0.098 * k, 0.13 * k, 0.03 * k)                                                               // a smile
        }
        if seed % 3 == 2 { person(0.34, 0.50, 0.62, 0); person(0.68, 0.44, 0.5, 1) } else { person(0.5, 0.52, 0.8, 0) }
        return canvas.makeImage()!
    }

    private func months() -> [StoryPicker.Month] {
        StoryPicker.months(endingAt: Date()).enumerated().map { m, start in
            StoryPicker.Month(start: start, candidates: (0..<5).map { StoryPhoto(id: "m\(m)p\($0)", date: start) }, total: 5)
        }
    }

    /// A renderer with the book's trim and pictures hung in its ornaments.
    /// `design`: every photo hangs in this one; nil, a mix.
    private func ready(_ style: GlobeStyle, design: OrnamentDesign? = nil) async throws -> (StoryRenderer, StoryBook, GlobeScene?) {
        let renderer = try XCTUnwrap(StoryRenderer())
        var words = StoryWords()
        words.style = style
        words.hangAll(in: design)
        let book = StoryBook(months: months(), words: words)
        await renderer.prepare(book)
        XCTAssertTrue(renderer.has("garland") && renderer.has("scene") && renderer.has("crystal"), "trim.globe is in the app")
        let files = env["TRIM_PHOTOS"].flatMap { folder in try? FileManager.default.contentsOfDirectory(atPath: folder).sorted().map { folder + "/" + $0 } } ?? []
        for (n, id) in book.pages.flatMap(\.photos).enumerated() {
            let image = files.isEmpty ? nil : UIImage(contentsOfFile: files[n % files.count])?.cgImage
            renderer.set("small-\(id)", image ?? portrait(n))
        }
        return (renderer, book, renderer.filmGlobe(style))
    }

    /// Draws a moment of the book; returns its pixels (blue, green, red, alpha) and width.
    private func draw(_ renderer: StoryRenderer, _ book: StoryBook, _ globe: GlobeScene?, at position: Double, t: Double = 43, sinceEnd: Double = -1,
                      height: Double = StoryTrimTests.phone, flight: StoryStage.Flight? = nil, room: Bool = true, zoom: StoryZoom? = nil, lens: Bool = false, wide: Bool = false, keep: String? = nil) throws -> (pixels: [UInt8], width: Int, height: Int) {
        // Looked at closer, at a phone's size: what's finer is lost in a small picture.
        let w = saving || zoom != nil || wide ? 1320 : 330, h = Int((Double(w) * height).rounded())
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StoryRenderer.format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: d)), stage = StoryStage(book: book, height: height, flight: flight)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        var draws = stage.draws(at: position, t: t, stir: 0, sinceEnd: sinceEnd) { $0 == "globe" ? (room ? 1 : 0) : renderer.has($0) ? 1 : 0 }
        if let zoom { draws = zoom.apply(draws, detail: StoryTrim.tree?.detail.map { SIMD4($0[0], $0[1], $0[2], $0[3]) }, shown: renderer.has("scene-detail") ? 1 : 0) }
        let commands = try XCTUnwrap(renderer.encode(draws, to: pass, height: height, lens: lens, globe: !room ? nil : stage.moment(at: position).map { ($0, stage, 1.0 / 30, 0, globe) }))
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        if let keep, let folder = env["TRIM_OUT"], let canvas = StoryArt.canvas(w, h), let data = canvas.data {
            memcpy(data, pixels, pixels.count)
            try UIImage(cgImage: XCTUnwrap(canvas.makeImage())).pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(keep + ".png"))
        }
        return (pixels, w, h)
    }

    /// Mean red, green, blue (0…255) of a box given in screen widths from the middle.
    private func mean(_ shot: (pixels: [UInt8], width: Int, height: Int), x: ClosedRange<Double>, y: ClosedRange<Double>) -> SIMD3<Double> {
        let w = Double(shot.width), mid = Double(shot.height) / 2
        var sum = SIMD3<Double>(), n = 0.0
        for j in Int(mid + y.lowerBound * w)..<Int(mid + y.upperBound * w) where j >= 0 && j < shot.height {
            for i in Int((0.5 + x.lowerBound) * w)..<Int((0.5 + x.upperBound) * w) where i >= 0 && i < shot.width {
                let p = (j * shot.width + i) * 4
                sum += SIMD3(Double(shot.pixels[p + 2]), Double(shot.pixels[p + 1]), Double(shot.pixels[p]))
                n += 1
            }
        }
        return sum / max(n, 1)
    }

    /// Ornaments out of focus look the same lit once and blurred from that light (`StoryBokeh`) as
    /// lit at every point of the blur. Neither is exact; they part only round the brightest spots.
    func testBlurredOrnamentsLookTheSameTheQuickWay() async throws {
        for design in OrnamentDesign.allCases {
            let (renderer, book, globe) = try await ready(.ormolu, design: design)
            for t in [43.0, 44.5] {
                let draws = StoryStage(book: book, height: Self.phone).draws(at: 10, t: t, stir: 0, sinceEnd: -1) { _ in 1 }
                XCTAssertTrue(draws.contains { $0.sprite.look.y == StorySprite.Kind.crystal.rawValue && $0.sprite.clip.x > 0.01 }, "\(design): something out of focus")
                let slow = try draw(renderer, book, globe, at: 10, t: t, room: false, wide: true, keep: "lens-\(design)-\(t)-slow")
                let quick = try draw(renderer, book, globe, at: 10, t: t, room: false, lens: true, wide: true, keep: "lens-\(design)-\(t)-quick")
                var total = 0, off = 0
                for i in stride(from: 0, to: slow.pixels.count, by: 4) {
                    let d = (0..<3).map { abs(Int(slow.pixels[i + $0]) - Int(quick.pixels[i + $0])) }.max() ?? 0
                    total += d
                    if d > 12 { off += 1 }
                }
                let pixels = Double(slow.pixels.count / 4)
                // 21 Dec 2026: at most 0.19 and 0.61%, jewelled.
                XCTAssertLessThan(Double(total) / pixels, 0.3, "\(design) at \(t): on average")
                XCTAssertLessThan(Double(off) / pixels, 0.01, "\(design) at \(t): pixels more than a little apart")
            }
        }
    }

    func testEveryStyleHasItsGarlandAndCrystal() async throws {
        for style in GlobeStyle.allCases {
            let (renderer, book, globe) = try await ready(style), stage = StoryStage(book: book, height: Self.phone)
            // A plain photo, to find again through the crystal's window.
            let first = try XCTUnwrap(stage.ornaments(of: book.pages[9]).first)
            let green = try XCTUnwrap(StoryArt.canvas(64, 64))
            green.setFillColor(red: 0.1, green: 0.8, blue: 0.2, alpha: 1)
            green.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            let kept = portrait(45)
            renderer.set("small-\(first.photo)", green.makeImage())
            var shot = try draw(renderer, book, globe, at: 10)
            let seen = mean(shot, x: (first.x - 0.02)...(first.x + 0.02), y: (first.y - 0.02)...(first.y + 0.02))
            XCTAssertGreaterThan(seen.y, max(seen.x, seen.z) + 70, "\(style): the photo shows through the crystal")
            // A dressed garland has ribbon or a bow in places, so: wherever along the top it's greenest.
            let along = stride(from: -0.45, to: 0.44, by: 0.1).map { mean(shot, x: $0...($0 + 0.1), y: (-Self.phone / 2 + 0.13)...(-Self.phone / 2 + 0.17)) }
            let fir = try XCTUnwrap(along.max { $0.y - $0.z < $1.y - $1.z })
            XCTAssertGreaterThan(fir.y, fir.z + 8, "\(style): fir across the top")
            XCTAssertGreaterThan(fir.x + fir.y + fir.z, 60, "\(style): and it's lit")
            guard saving else { continue }
            renderer.set("small-\(first.photo)", kept)
            shot = try draw(renderer, book, globe, at: 10, keep: "\(style)-page")
            _ = try draw(renderer, book, globe, at: 10, t: 44.5, keep: "\(style)-page-later")
            if saving, style == .ormolu || style == .delft {
                // Each design by itself: half way up to the globe, and as the sheet shows it to choose by.
                for design in OrnamentDesign.allCases {
                    let (one, all, _) = try await ready(style, design: design)
                    _ = try draw(one, all, globe, at: 10, flight: .going(10, 0, after: 0.5), keep: "\(style)-flight-\(design)")
                    _ = try draw(one, all, globe, at: 10, keep: "\(style)-all-\(design)")
                    if let folder = env["TRIM_OUT"], let sample = await one.sample(all.pages[9].photos[1], in: design, of: all, side: 600) {
                        try UIImage(cgImage: sample).pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("sample-\(style)-\(design).png"))
                    }
                }
            }
            _ = try draw(renderer, book, globe, at: 9.5, keep: "\(style)-turning")
            _ = try draw(renderer, book, globe, at: 0, keep: "\(style)-cover")
            if saving { for page in 1...5 { _ = try draw(renderer, book, globe, at: Double(page), keep: "\(style)-month-\(page)") } }
            _ = try draw(renderer, book, globe, at: 10, height: 16.0 / 9, keep: "\(style)-page-film")
            _ = try draw(renderer, book, globe, at: 12.4, sinceEnd: 0, keep: "\(style)-to-tree")
            _ = try draw(renderer, book, globe, at: 13, sinceEnd: 8, keep: "\(style)-tree")
        }
    }

    /// The pictures of the globes by themselves (Assets.xcassets/Globes): `TRIM_OUT` saves each on its
    /// table without a photo, and scripts/globes/cutout.swift cuts it out.
    func testGlobePictures() async throws {
        try XCTSkipUnless(saving, "only makes pictures")
        for style in GlobeStyle.allCases {
            let (renderer, book, globe) = try await ready(style), w = 1320, h = Int((Double(w) * Self.phone).rounded())
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StoryRenderer.format, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: d)), stage = StoryStage(book: book, height: Self.phone)
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            var moment = stage.moment(at: 0)
            moment?.turn = GlobeTurn(yaw: 0, sway: 0, mist: 0, clear: 0)
            let draws = stage.draws(at: style == .classic ? 12 : 0, t: 43, stir: 0, sinceEnd: -1) { $0 == "globe" || $0 == "plate-12" ? 1 : 0 }
                .filter { style == .classic || $0.texture == "globe" }
            for _ in 0..<(style == .classic ? 1 : 12) {
                let commands = try XCTUnwrap(renderer.encode(draws, to: pass, height: Self.phone, globe: moment.map { ($0, stage, 1.0 / 30, 0, globe) }))
                commands.commit()
                commands.waitUntilCompleted()
                XCTAssertNil(commands.error)
            }
            let canvas = try XCTUnwrap(StoryArt.canvas(w, h)), data = try XCTUnwrap(canvas.data)
            target.getBytes(data, bytesPerRow: canvas.bytesPerRow, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            try UIImage(cgImage: XCTUnwrap(canvas.makeImage())).pngData()?.write(to: URL(fileURLWithPath: XCTUnwrap(env["TRIM_OUT"])).appendingPathComponent("globe-\(style.rawValue).png"))
        }
    }

    /// Looked at closer, the tree's page stays sharp: a finer picture of the tree comes in over it,
    /// and what hangs on the tree stays where it hung.
    func testTheTreeUpClose() async throws {
        let (renderer, book, globe) = try await ready(.hearth), last = Double(book.count - 1)
        var zoom = StoryZoom(half: Self.phone / 2)
        let hook = StoryStage.treeHooks[5], spot = SIMD2(hook.0, hook.1 + 0.05)
        zoom.tapTwice(at: spot, now: 0, still: true)
        _ = try draw(renderer, book, globe, at: last, sinceEnd: 9, zoom: zoom, keep: "tree-zoom-2.5-coarse")
        zoom.nudge(closer: true, now: 0, still: true)
        XCTAssertEqual(zoom.scale, StoryZoom.most)
        let coarse = try draw(renderer, book, globe, at: last, sinceEnd: 9, zoom: zoom, keep: "tree-zoom-4-coarse")
        try XCTSkipUnless(StoryTrim.fine, "this tree has no finer picture (scripts/trim/tree.js, `detail`)")
        await renderer.load("scene-detail") { StoryTrim.detail() }
        XCTAssertTrue(renderer.has("scene-detail"))
        let fine = try draw(renderer, book, globe, at: last, sinceEnd: 9, zoom: zoom, keep: "tree-zoom-4")
        zoom.nudge(closer: false, now: 0, still: true)
        _ = try draw(renderer, book, globe, at: last, sinceEnd: 9, zoom: zoom, keep: "tree-zoom-2")
        // Finer: more changes from one pixel to the next, where the tree is.
        func detail(_ shot: (pixels: [UInt8], width: Int, height: Int)) -> Double {
            var sum = 0.0, n = 0.0
            for y in stride(from: shot.height / 4, to: shot.height * 3 / 4, by: 3) { for x in shot.width / 4..<shot.width * 3 / 4 {
                let i = (y * shot.width + x) * 4
                sum += abs(Double(shot.pixels[i + 1]) - Double(shot.pixels[i + 5])); n += 1
            } }
            return sum / n
        }
        // (At a phone's size: drawn small, as when nothing is saved, the page's own picture is fine enough.)
        if saving { XCTAssertGreaterThan(detail(fine), detail(coarse) * 1.2, "sharper than the page's own picture stretched") }
        // And it's the same picture: the two agree on the whole.
        let a = mean(fine, x: -0.3...0.3, y: -0.5...0.5), b = mean(coarse, x: -0.3...0.3, y: -0.5...0.5)
        XCTAssertLessThan(simd_length(a - b), 6, "the finer picture lies where the page's does and is lit the same")
        renderer.drop("scene-detail")
        XCTAssertFalse(renderer.has("scene-detail"), "let go on leaving the page")
    }

    /// The tree's lights come on from the bottom up, then the star, then the letter.
    func testTheTreeLightsUp() async throws {
        let (renderer, book, globe) = try await ready(.classic), last = Double(book.count - 1)
        var shots: [Double: (pixels: [UInt8], width: Int, height: Int)] = [:]
        for since in [0, 1.6, 2.6, 3.6, 4.6, 9] { shots[since] = try draw(renderer, book, globe, at: last, sinceEnd: since, keep: "tree-\(since)") }
        _ = try draw(renderer, book, globe, at: last, sinceEnd: 9, height: 16.0 / 9, keep: "tree-film")
        func light(_ since: Double, _ y: ClosedRange<Double>) -> Double { let m = mean(shots[since]!, x: -0.2...0.2, y: y); return m.x + m.y + m.z }
        let low = 0.15...0.40, high = -0.45...(-0.20), star = (StoryStage.scene.star.y - 0.04)...(StoryStage.scene.star.y + 0.04)
        XCTAssertGreaterThan(light(1.6, low), light(0, low) + 20, "the low boughs first")
        XCTAssertLessThan(light(1.6, high), light(0, high) + 8, "not yet the top")
        XCTAssertGreaterThan(light(3.6, high), light(0, high) + 20, "then the top")
        func starLight(_ since: Double) -> Double { let m = mean(shots[since]!, x: -0.04...0.04, y: star); return m.x + m.y + m.z }
        XCTAssertGreaterThan(starLight(4.6), starLight(1.6) + 40, "then the star")
        // The letter: pale words on the snow, there at the end and not before.
        let words = min(0.80, (0.635 + Self.phone / 2) / 2)
        func brightest(_ since: Double) -> Int {
            let shot = shots[since]!, w = Double(shot.width), mid = Double(shot.height) / 2
            var count = 0
            for j in Int(mid + (words - 0.08) * w)..<Int(mid + (words + 0.08) * w) {
                for i in 0..<shot.width where shot.pixels[(j * shot.width + i) * 4 + 1] > 215 { count += 1 }
            }
            return count
        }
        let width = shots[9]!.width
        XCTAssertGreaterThan(brightest(9), brightest(3.6) + width * width / 6000, "the letter can be read")
    }

    /// The top of the tree can be chosen: each looks different there, is kept, and can be held to change it.
    func testTheTopOfTheTreeCanBeChosen() async throws {
        let (renderer, plain, globe) = try await ready(.ormolu)
        let last = Double(plain.count - 1), at = (x: StoryStage.scene.star.x, y: StoryStage.scene.star.y + (StoryStage.scene.tall - Self.phone) / 2 * 0.4)
        var seen: [TreeTop: SIMD3<Double>] = [:]
        for top in TreeTop.allCases {
            var book = plain
            book.top = top
            let shot = try draw(renderer, book, globe, at: last, sinceEnd: 9, keep: "top-\(top)")
            seen[top] = mean(shot, x: (at.x - 0.05)...(at.x + 0.05), y: (at.y - 0.05)...(at.y + 0.05))
            let sample = await renderer.sample(top, of: book, side: 120)
            XCTAssertNotNil(sample, "\(top) has a picture to choose it by")
        }
        for (i, a) in TreeTop.allCases.enumerated() { for b in TreeTop.allCases.dropFirst(i + 1) {
            let d = seen[a]! - seen[b]!
            XCTAssertGreaterThan(abs(d.x) + abs(d.y) + abs(d.z), 6, "\(a) and \(b) look different")
        } }
        let stage = StoryStage(book: plain, height: Self.phone)
        XCTAssertTrue(stage.onTop(at, position: last))
        XCTAssertEqual(stage.part(at: at, page: Int(last)), .top, "holding it changes it")
        XCTAssertFalse(stage.onTop(at, position: last - 1), "only on the tree's page")
        XCTAssertFalse(stage.onTop((at.x, at.y + 0.4), position: last))
        var words = StoryWords()
        words.top = .bow
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: JSONEncoder().encode(words)).top, .bow)
        XCTAssertEqual(try JSONDecoder().decode(StoryWords.self, from: Data("{}".utf8)).top, .snowflake, "a book from before gets the one it starts with")
    }

    /// Nothing shimmers. A sixtieth of a second on, an ornament looks as it did, hanging still
    /// or sliding with the page: what it looks like must never depend on where it is.
    func testOrnamentsDontFlicker() async throws {
        for (n, design) in OrnamentDesign.allCases.enumerated() {
            let style = n % 2 == 0 ? GlobeStyle.palace : .classic
            let (renderer, book, globe) = try await ready(style, design: design), stage = StoryStage(book: book, height: Self.phone)
            // One photo is plain green, so its ornament can be found wherever the page has got to.
            let first = try XCTUnwrap(stage.ornaments(of: book.pages[9]).first), green = try XCTUnwrap(StoryArt.canvas(64, 64))
            green.setFillColor(red: 0.1, green: 0.8, blue: 0.2, alpha: 1)
            green.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            renderer.set("small-\(first.photo)", green.makeImage())
            let width = saving ? 1320 : 330, slide = max(1, (0.011 * StoryStage.spacing * Double(width)).rounded())
            for (name, position, step) in [("still", 10.0, 0.0), ("sliding", 9.8, slide * first.distance / (StoryStage.spacing * Double(width)))] {
                var worst = 0.0
                for frame in 0..<5 {
                    let t = 43 + Double(frame) / 60, at = position + Double(frame) * step
                    // Sliding, without the room: its lamps pass behind at their own speed, and that isn't the ornament changing.
                    let room = step == 0
                    let a = try draw(renderer, book, globe, at: at, t: t, room: room, keep: "\(design)-\(name)-\(frame)"), b = try draw(renderer, book, globe, at: at + step, t: t + 1.0 / 60, room: room)
                    var sum = SIMD2<Double>(), n = 0.0
                    for j in 0..<a.height { for i in 0..<a.width { let p = (j * a.width + i) * 4, g = Int(a.pixels[p + 1])
                        if g > Int(a.pixels[p]) + 70, g > Int(a.pixels[p + 2]) + 70 { sum += SIMD2(Double(i), Double(j)); n += 1 } } }
                    XCTAssertGreaterThan(n, 40, "\(design), \(name): the green photo is on the page")
                    guard n > 40 else { continue }
                    let x = sum.x / n / Double(a.width) - 0.5, y = (sum.y / n - Double(a.height) / 2) / Double(a.width)
                    // The photo, the drift under it and the chips up the glass.
                    worst = max(worst, change(a, b, x: x, y: y + 0.3 * first.r, w: first.r * 0.6, h: first.r * 0.8, within: Int(slide) + 2))
                }
                // Of 255. Still, nothing but its slow turn; sliding, what a move of whole pixels leaves.
                print("ornament change", design, name, worst)
                XCTAssertLessThan(worst, name == "still" ? 0.7 : 1.5, "\(design), \(name): an ornament from one frame to the next")
            }
        }
    }

    /// How much a box (centre and half size, in screen widths) differs between two frames: the
    /// mean difference of a colour, 0…255, at the best fit when the second has moved sideways.
    private func change(_ a: (pixels: [UInt8], width: Int, height: Int), _ b: (pixels: [UInt8], width: Int, height: Int), x: Double, y: Double, w: Double, h: Double, within: Int) -> Double {
        let width = Double(a.width), mid = Double(a.height) / 2
        let x0 = Int((0.5 + x - w) * width), x1 = Int((0.5 + x + w) * width), y0 = max(0, Int(mid + (y - h) * width)), y1 = min(a.height, Int(mid + (y + h) * width))
        var best = Double.infinity
        for shift in -within...within {
            var sum = 0, n = 0
            for j in y0..<y1 {
                for i in x0..<x1 where i >= 0 && i < a.width && i + shift >= 0 && i + shift < a.width {
                    let p = (j * a.width + i) * 4, q = (j * a.width + i + shift) * 4
                    for c in 0..<3 { sum += abs(Int(a.pixels[p + c]) - Int(b.pixels[q + c])) }
                    n += 3
                }
            }
            if n > 0 { best = min(best, Double(sum) / Double(n)) }
        }
        return best
    }

    /// One camera for everything: how far a thing is says how large its blur is, and the room's
    /// lamps, which are all far, differ a little in size and not a lot.
    func testDistanceSetsTheSizeOfEveryBlur() throws {
        XCTAssertEqual(StoryLens.spread(at: 1), 0, "the garland is in focus")
        XCTAssertEqual(StoryLens.spread(at: 1e9), StoryLens.aperture - StoryLens.sharp, accuracy: 1e-6, "endlessly far, the whole aperture")
        var before = 0.0
        for d in stride(from: 1.1, to: 30, by: 0.05) { XCTAssertGreaterThan(StoryLens.spread(at: d), before); before = StoryLens.spread(at: d) }
        XCTAssertEqual(StoryLens.spread(at: 2) / StoryLens.aperture, 0.5, accuracy: 0.05, "twice as far: half the aperture")
        // Hung level with the garland but further off, a thing is nearer the eye's own height.
        XCTAssertEqual(StoryLens.height(-1, at: 1), -1)
        XCTAssertGreaterThan(StoryLens.height(-1, at: StoryStage.far), -1)
        XCTAssertLessThan(StoryLens.height(-1, at: StoryStage.far), StoryLens.horizon)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        for style in GlobeStyle.allCases where style != .classic {
            let room = try GlobeRoom(style, device: device), info = room.info
            XCTAssertEqual(Double(info.aperture), StoryLens.aperture, accuracy: 1e-6, "\(style): the room was rendered through the book's lens")
            XCTAssertGreaterThan(room.count.wall, 20, "\(style): lamps on the far wall")
            XCTAssertGreaterThan(room.count.mid, 20, "\(style): and on the tree")
            // The disc of each lamp, in screen widths, as `globeLampVertex` has it.
            let discs = stride(from: 0, to: info.lamps.count, by: 8).map { Double(info.aperture * (1 - info.focus / info.lamps[$0 + 1])) }
            let small = try XCTUnwrap(discs.min()), large = try XCTUnwrap(discs.max())
            XCTAssertGreaterThan(large / small, 1.15, "\(style): nearer lamps make smaller discs")
            XCTAssertLessThan(large / small, 1.9, "\(style): but not by much")
            XCTAssertLessThanOrEqual(large, StoryLens.aperture)
            for (i, d) in discs.enumerated() { XCTAssertEqual(d, StoryLens.spread(at: Double(info.lamps[i * 8 + 1] / info.focus)) + StoryLens.sharp, accuracy: 1e-5) }
            // The camera's walk moves a plate by less the further it is.
            let u = room.uniforms(along: 3 * StoryStage.spacing, eye: info.eye)
            XCTAssertEqual(u[1].w, Float(3 * StoryStage.spacing) * info.width, accuracy: 1e-5)
            XCTAssertGreaterThan(info.wall.depth, info.mid.depth)
            // Both plates reach as far as the book does, and a screen's half more.
            let walk = Float(13 * StoryStage.spacing) * info.width, half = 0.5 * info.width / info.focus
            for plate in [info.wall, info.mid] {
                XCTAssertLessThanOrEqual(plate.from, (0 - info.at) / plate.depth - half, "\(style): the plate covers the cover")
                XCTAssertGreaterThanOrEqual(plate.to, (walk - info.at) / plate.depth + half, "\(style): and the last page")
            }
        }
    }

    /// The garland and the strand behind it are stretches laid end to end: each begins where
    /// the one before ends, and together they reach across the screen wherever the book is open.
    func testGarlandsReachAcrossWithoutAGap() {
        for style in [GlobeStyle.hearth, .classic] {
            var words = StoryWords()
            words.style = style
            let book = StoryBook(months: months(), words: words), stage = StoryStage(book: book, height: Self.phone)
            for step in 0...(book.count - 1) * 8 {
                let position = Double(step) / 8
                let draws = stage.draws(at: position, t: 5, stir: 0, sinceEnd: 0) { _ in 1 }
                // Behind a dressed garland there's no second strand.
                if StoryTrim.garland != nil { XCTAssertFalse(draws.contains { $0.texture == "garland-far" }) }
                for name in StoryTrim.garland == nil ? ["garland", "garland-far"] : ["garland"] {
                    let tiles = draws.filter { $0.texture == name }.map(\.sprite.place).sorted { $0.x < $1.x }
                    XCTAssertFalse(tiles.isEmpty, "\(style) \(name) at \(position)")
                    guard let first = tiles.first, let last = tiles.last else { continue }
                    XCTAssertLessThanOrEqual(first.x - first.z, -0.5, "\(style) \(name) at \(position): reaches the left edge")
                    XCTAssertGreaterThanOrEqual(last.x + last.z, 0.5, "\(style) \(name) at \(position): and the right")
                    for (a, b) in zip(tiles, tiles.dropFirst()) { XCTAssertEqual(a.x + a.z, b.x - b.z, accuracy: 1e-4, "\(style) \(name) at \(position): no gap, no overlap") }
                }
            }
            // What hangs behind the garland hangs from the strand behind it, which is lower on the screen.
            let far = stage.ornaments(of: book.pages[0]).filter(\.behind)
            XCTAssertFalse(far.isEmpty)
            for o in far {
                // Behind a dressed one its thread comes down from among the greens.
                if StoryTrim.garland == nil { XCTAssertGreaterThan(o.hook, StoryStage.garlandY(o.x, half: Self.phone / 2) - 0.02) } else { XCTAssertLessThan(o.hook, StoryStage.reach(o.x, 0) - stage.eaves) }
                XCTAssertLessThan(o.hook, o.y - o.r)
            }
        }
    }

    /// Where one stretch of garland meets the next, the picture goes on: the columns either
    /// side of the join differ no more than neighbouring columns do anywhere else.
    func testTheGarlandHasNoSeam() async throws {
        let (renderer, book, globe) = try await ready(.hearth)
        // Half way between two pages the join is in the middle of the screen.
        let shot = try draw(renderer, book, globe, at: 9.5), w = shot.width, top = 0, bottom = Int(0.24 * Double(w))
        func step(_ i: Int) -> Double {
            var sum = 0
            for j in top..<bottom { for c in 0..<3 { sum += abs(Int(shot.pixels[(j * w + i) * 4 + c]) - Int(shot.pixels[(j * w + i + 1) * 4 + c])) } }
            return Double(sum) / Double((bottom - top) * 3)
        }
        let all = (w / 4..<3 * w / 4).map(step).sorted(), usual = all[all.count / 2], most = all[all.count * 95 / 100]
        let join = max(step(w / 2 - 2), step(w / 2 - 1), step(w / 2), step(w / 2 + 1))
        XCTAssertGreaterThan(usual, 1, "there's a garland to look at")
        XCTAssertLessThanOrEqual(join, most * 1.3, "the join is no rougher than the roughest of the rest")
    }

    /// The room behind is a camera's view: it passes as the pages turn, and where a lamp is, light is added.
    func testTheRoomPassesBehindTheGlobe() async throws {
        let (renderer, book, globe) = try await ready(.hearth)
        let a = try draw(renderer, book, globe, at: 2), b = try draw(renderer, book, globe, at: 6)
        // Left of the globe, under the garland: nothing hangs there on either page that doesn't on the other... the room does.
        let box = (x: -0.49...(-0.40), y: (-0.42)...(-0.20))
        let one = mean(a, x: box.x, y: box.y), other = mean(b, x: box.x, y: box.y)
        XCTAssertGreaterThan(abs(one.x - other.x) + abs(one.y - other.y) + abs(one.z - other.z), 6, "another part of the room four pages on")
        // The tree's lamps are behind the second page: the brightest tenth of that strip is well above its middle.
        var lights: [Int] = []
        for j in Int(Double(a.height) / 2 - 0.5 * Double(a.width))..<Int(Double(a.height) / 2 - 0.2 * Double(a.width)) { for i in 0..<a.width / 8 { lights.append(Int(a.pixels[(j * a.width + i) * 4 + 1])) } }
        lights.sort()
        XCTAssertGreaterThan(lights[lights.count * 97 / 100], lights[lights.count / 2] + 25, "discs of light stand out from the room")
    }

    /// Snowflakes hang clear of the photos you can tap, above the globe, and so do the tree's.
    func testSnowflakesKeepClear() {
        let book = StoryBook(months: months(), words: StoryWords())
        for height in [16.0 / 9, Self.phone] {
            let stage = StoryStage(book: book, height: height)
            for t in stride(from: 0.0, to: 20, by: 0.7) {
                for month in 1...2 {
                let ornaments = stage.ornaments(of: book.pages[month - 1])
                XCTAssertEqual(ornaments.count, 4)
                for flake in stage.flakes(page: month, t: t) {
                    XCTAssertLessThan(flake.y + flake.r, -height / 2 + 0.46, "above the globe")
                    if !flake.near { XCTAssertLessThan(abs(flake.x) + flake.r, 0.5) }
                    for o in ornaments { XCTAssertGreaterThan(hypot(flake.x - o.x, flake.y - o.y), flake.r + o.r, "clear of a photo") }
                }
                }
            }
        }
        XCTAssertEqual(StoryStage.treeSpots.count, 12, "a place for every month")
        XCTAssertGreaterThanOrEqual(StoryStage.treeFlakes.count, 2)
        let hooks = StoryStage.treeHooks
        for (i, a) in hooks.enumerated() { for b in hooks.dropFirst(i + 1) { XCTAssertGreaterThan(hypot(a.0 - b.0, a.1 - b.1), 0.125, "room between ornaments on the tree") } }
    }
}
