import CoreImage
import Photos
import UIKit
import Vision

/// The pictures the book is made of: photos cropped round their people, the people cut out, the
/// evergreens, and the words. All made on the phone.
enum StoryArt {
    /// Height over width.
    static let textShape = 0.27, garlandShape = 0.22
    private static let context = CIContext(options: [.cacheIntermediates: false])
    static let ink = UIColor(red: 0.13, green: 0.19, blue: 0.36, alpha: 1)

    /// `behind`: the photo without its people, for a card that stands well behind them.
    struct Globe { var photo: CGImage; var people: CGImage?; var behind: CGImage? }

    // MARK: Photos

    /// The photo for a globe, and its people cut out when Vision finds them.
    static func globe(_ id: String, behind: Bool = false) async -> Globe? {
        guard let image = await load(id, side: 1800) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> Globe? in
            let crop = square(around: faces(image), in: CGSize(width: image.width, height: image.height))
            guard let photo = resized(image, crop: crop, side: 1024) else { return nil }
            guard let people = cutout(photo) else { return Globe(photo: photo, people: nil) }
            // Softer behind them, so the cut-out stands in front.
            let soft = CIImage(cgImage: photo).clampedToExtent().applyingGaussianBlur(sigma: 5)
                .cropped(to: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
            return Globe(photo: context.createCGImage(soft, from: soft.extent) ?? photo, people: people, behind: behind ? without(people, photo: photo) : nil)
        }.value
    }

    static func small(_ id: String) async -> CGImage? {
        guard let image = await load(id, side: 700) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            resized(image, crop: square(around: faces(image), in: CGSize(width: image.width, height: image.height)), side: 384)
        }.value
    }

    /// Upright, from iCloud if needed: these are the few that were picked.
    private static func load(_ id: String, side: CGFloat) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let image: UIImage? = await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit,
                                                  options: options) { image, _ in done.resume(returning: image) }
        }
        guard let image else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }.cgImage
    }

    /// In pixels from the top left.
    private static func faces(_ image: CGImage) -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let (w, h) = (CGFloat(image.width), CGFloat(image.height))
        return (request.results ?? []).map(\.boundingBox).filter { $0.height >= StoryVision.smallestFace }.map {
            CGRect(x: $0.minX * w, y: (1 - $0.maxY) * h, width: $0.width * w, height: $0.height * h)
        }
    }

    /// A square with the faces a little above its middle, close enough to see them but with room
    /// for who they belong to. Without faces: the middle of the photo.
    static func square(around faces: [CGRect], in size: CGSize) -> CGRect {
        let most = min(size.width, size.height)
        guard let all = faces.dropFirst().reduce(faces.first, { $0?.union($1) }) else {
            return CGRect(x: (size.width - most) / 2, y: (size.height - most) / 2, width: most, height: most)
        }
        let side = min(most, max(max(all.width * 1.75, all.height * 2.9), most * 0.5))
        return CGRect(x: min(max(all.midX - side / 2, 0), size.width - side),
                      y: min(max(all.midY - side * 0.42, 0), size.height - side), width: side, height: side)
    }

    private static func resized(_ image: CGImage, crop: CGRect, side: Int) -> CGImage? {
        guard let cropped = image.cropping(to: crop.integral), let canvas = canvas(side, side) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        return canvas.makeImage()
    }

    /// The people (or pet, or whatever stands out) with a paper edge; nil when nothing does, or
    /// when it fills the picture or is only a scrap of it.
    private static func cutout(_ photo: CGImage) -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: photo), request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer), source = CIImage(cgImage: photo), extent = source.extent
        var average = [UInt8](repeating: 0, count: 4)
        context.render(mask.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: mask.extent)]),
                       toBitmap: &average, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        guard (0.06...0.80).contains(Double(average[0]) / 255) else { return nil }
        return trimmed(photo, to: mask)
    }

    /// What the mask shows, with a fine paper edge. The mask is found at a lower resolution, so its
    /// outline has steps: blurring it and cutting again a little further in rounds them off, and
    /// loses the sliver of background round people's hair.
    static func trimmed(_ photo: CGImage, to mask: CIImage) -> CGImage? {
        let source = CIImage(cgImage: photo), extent = source.extent
        func cut(_ image: CIImage, blur: Double, at level: Double, sharpness: Double) -> CIImage {
            let gain = CIVector(x: sharpness, y: 0, z: 0, w: 0), bias = 0.5 - level * sharpness
            return image.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: extent).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": gain, "inputGVector": gain, "inputBVector": gain, "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ]).applyingFilter("CIColorClamp")
        }
        let inner = cut(mask, blur: 3.5, at: 0.58, sharpness: 3.5), outer = cut(mask, blur: 3.5, at: 0.27, sharpness: 3.5)
        let clear = CIImage(color: .clear).cropped(to: extent)
        let paper = CIImage(color: CIColor(red: 0.99, green: 0.98, blue: 0.95)).cropped(to: extent)
        let edge = paper.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: outer])
        let people = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: edge, kCIInputMaskImageKey: inner])
        return context.createCGImage(people, from: extent)
    }

    /// The photo with its people painted out by the colours round them, softly: they stand in front
    /// of the card, and shouldn't be seen on it too.
    static func without(_ people: CGImage, photo: CGImage) -> CGImage? {
        let source = CIImage(cgImage: photo), extent = source.extent, clear = CIImage(color: .clear).cropped(to: extent)
        let alpha = CIImage(cgImage: people).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let mask = alpha.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 12]).cropped(to: extent)
        let rest = clear.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: source, kCIInputMaskImageKey: mask])
        func spread(_ sigma: Double) -> CIImage { rest.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent) }
        // Near colours where there are some, further ones in the middle of someone large.
        let near = spread(36), far = spread(170).unpremultiplyingAlpha().settingAlphaOne(in: extent)
        let fill = near.unpremultiplyingAlpha().settingAlphaOne(in: extent).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: far, kCIInputMaskImageKey: near.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 4)])])
        let soft = source.clampedToExtent().applyingGaussianBlur(sigma: 4).cropped(to: extent)
        let image = fill.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: soft, kCIInputMaskImageKey: mask.applyingGaussianBlur(sigma: 8).cropped(to: extent)])
        return context.createCGImage(image, from: extent)
    }

    /// A photo printed on a card with an arched top and a cream edge. Blank without one.
    static func card(_ photo: CGImage?, shape: CGFloat) -> CGImage? {
        let w: CGFloat = 1024, h = (w * shape).rounded(), edge: CGFloat = 13
        guard let c = canvas(Int(w), Int(h)) else { return nil }
        func arch(_ inset: CGFloat) -> CGPath {
            let path = CGMutablePath(), r = w / 2 - inset
            path.move(to: CGPoint(x: inset, y: 0))
            path.addLine(to: CGPoint(x: inset, y: h - inset - r))
            path.addArc(center: CGPoint(x: w / 2, y: h - inset - r), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
            path.addLine(to: CGPoint(x: w - inset, y: 0))
            path.closeSubpath()
            return path
        }
        c.setFillColor(red: 0.965, green: 0.945, blue: 0.90, alpha: 1)
        c.addPath(arch(2))
        c.fillPath()
        guard let photo else { return c.makeImage() }
        c.addPath(arch(edge))
        c.clip()
        c.interpolationQuality = .high
        let side = max(w, h)
        c.draw(photo, in: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side))
        return c.makeImage()
    }

    static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    // MARK: Evergreens

    private static func needle(_ c: CGContext, _ x: Double, _ y: Double, _ angle: Double, _ length: Double, _ width: Double, _ color: UInt32, _ alpha: Double = 1) {
        let rgb = StoryStage.rgb(color)
        c.setStrokeColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: alpha)
        c.setLineWidth(width)
        c.move(to: CGPoint(x: x, y: y))
        c.addLine(to: CGPoint(x: x + cos(angle) * length, y: y + sin(angle) * length))
        c.strokePath()
    }

    private static let greens: [UInt32] = [0x0D2A20, 0x123A2A, 0x1B4F36, 0x2A6745, 0x3F8058]

    /// Top-left origin, y down, like the stage.
    private static func drawing(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = canvas(width, height) else { return nil }
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setLineCap(.round)
        draw(c)
        return c.makeImage()
    }

    /// One page's stretch of garland; its ends meet the next one's.
    static func garland() -> CGImage? {
        let width = 1400, scale = Double(width) / StoryStage.spacing
        return drawing(width, Int(Double(width) * garlandShape)) { c in
            func h(_ n: Double) -> Double { StoryStage.hash(n) }
            for layer in 0..<5 {
                for i in 0..<760 {
                    let n = Double(i + layer * 760), x = h(n) * StoryStage.spacing
                    let y = StoryStage.garlandY(x - StoryStage.spacing / 2, half: 0)
                    let angle = h(n + 0.5) * 2 * .pi, length = (0.030 + 0.034 * h(n + 0.7)) * (1 - 0.09 * Double(layer))
                    // Drawn again one width over, so it carries on across the seam.
                    for shift in [-1.0, 0, 1] {
                        needle(c, (x + shift * StoryStage.spacing) * scale, (y + 0.016 * (h(n + 0.2) - 0.5)) * scale, angle, length * scale,
                               2.6 - 0.2 * Double(layer), greens[layer], 0.95)
                    }
                }
            }
            for i in 0..<170 {
                let n = Double(i) + 9000, x = h(n) * StoryStage.spacing
                let y = StoryStage.garlandY(x - StoryStage.spacing / 2, half: 0)
                needle(c, x * scale, (y - 0.012) * scale, -.pi * h(n + 0.5), 0.022 * scale, 2.4, 0xDCEBF5, 0.75)
            }
        }
    }

    static func tree() -> CGImage? {
        let width = 940, height = 1200
        return drawing(width, height) { c in
            func h(_ n: Double) -> Double { StoryStage.hash(n) }
            let middle = Double(width) / 2, w = Double(width), tall = Double(height)
            c.setFillColor(red: 0.27, green: 0.16, blue: 0.11, alpha: 1)
            c.fill(CGRect(x: middle - 34, y: tall * 0.88, width: 68, height: tall * 0.11))
            let tiers = 11
            for tier in 0..<tiers {
                let up = Double(tier) / Double(tiers - 1), y = tall * (0.90 - 0.80 * up), reach = w * (0.47 - 0.415 * up), depth = tall * (0.17 - 0.07 * up)
                // Dark inside, so nothing shows through.
                c.setFillColor(red: 0.04, green: 0.14, blue: 0.11, alpha: 1)
                c.move(to: CGPoint(x: middle, y: y - depth))
                c.addLine(to: CGPoint(x: middle + reach * 0.86, y: y - 8))
                c.addQuadCurve(to: CGPoint(x: middle - reach * 0.86, y: y - 8), control: CGPoint(x: middle, y: y + 34))
                c.fillPath()
                let boughs = Int(16 + 34 * (1 - up))
                for pass in 0..<3 {
                    for b in 0..<boughs {
                        let n = Double(tier * 997 + b * 13 + pass * 331), side = h(n) * 2 - 1
                        let (ex, ey) = (middle + side * reach, y + 16 * (1 - side * side) + 22 * (h(n + 1) - 0.5) - Double(2 - pass) * depth * 0.22)
                        let (sx, sy) = (middle + side * reach * 0.25, y - depth * 0.85)
                        let along = atan2(ey - sy, ex - sx)
                        for k in 0..<30 {
                            let u = 0.15 + 0.85 * Double(k) / 30, m = n + Double(k) * 0.37
                            let px = sx + (ex - sx) * u, py = sy + (ey - sy) * u + 12 * u * u
                            let green = min(4, pass + (h(m) > 0.6 ? 1 : 0) + (u > 0.75 ? 1 : 0))
                            needle(c, px, py, along + (k % 2 == 0 ? 0.75 : -0.75) + 0.5 * (h(m + 2) - 0.5), 17 + 11 * h(m + 3), 2.6, greens[green])
                        }
                        if pass == 2, h(n + 5) > 0.45 {
                            for k in 0..<7 { needle(c, ex + 12 * (h(n + Double(k)) - 0.5), ey - 2 + 6 * h(n + Double(k) * 2), along + 1.6 * (h(n + Double(k) + 9) - 0.5), 12, 2.8, 0xE4F0F8, 0.85) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Words

    private static func font(_ size: CGFloat, script: Bool) -> UIFont {
        if script, let font = UIFont(name: "SnellRoundhand-Bold", size: size) { return font }
        let base = UIFont.systemFont(ofSize: size, weight: .medium).fontDescriptor
        return UIFont(descriptor: base.withDesign(.serif)?.withSymbolicTraits(.traitItalic) ?? base, size: size)
    }

    private static func words(_ parts: [(text: String, size: CGFloat, script: Bool)], width: Int, height: Int, color: UIColor, lines: CGFloat = 1.12) -> CGImage? {
        let size = CGSize(width: width, height: height), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            // Smaller until it fits.
            var scale: CGFloat = 1, text = NSMutableAttributedString(), box = CGRect.zero
            repeat {
                text = NSMutableAttributedString()
                for (i, part) in parts.enumerated() where !part.text.isEmpty {
                    let style = NSMutableParagraphStyle()
                    style.alignment = .center
                    style.lineHeightMultiple = part.script ? 1 : lines
                    text.append(NSAttributedString(string: part.text + (i < parts.count - 1 ? "\n" : ""),
                                                   attributes: [.font: font(part.size * scale, script: part.script), .foregroundColor: color, .paragraphStyle: style]))
                }
                box = text.boundingRect(with: CGSize(width: size.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                scale *= 0.94
            } while box.height > size.height && scale > 0.2
            // As narrow as it can be without another line, so no word is left alone on the last one.
            var width = size.width
            while width > 200, text.boundingRect(with: CGSize(width: width - 20, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                 context: nil).height <= box.height + 1 { width -= 20 }
            text.draw(with: CGRect(x: (size.width - width) / 2, y: (size.height - box.height) / 2, width: width, height: box.height + 4), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }.cgImage
    }

    private static let wide = 1200, high = Int(1200 * textShape)
    static func line(_ text: String) -> CGImage? { words([(text, 62, false)], width: wide, height: high, color: ink) }
    static func letter(_ text: String) -> CGImage? { words([(text, 50, false)], width: wide, height: high, color: ink) }
    static func cover(_ book: StoryBook) -> CGImage? { words([(book.title, 150, true), (book.dedication, 48, false)], width: wide, height: high, color: ink) }
    static func plate(_ text: String) -> CGImage? { words([(text, 84, true)], width: 620, height: 124, color: UIColor(red: 1, green: 0.87, blue: 0.60, alpha: 1)) }
}
