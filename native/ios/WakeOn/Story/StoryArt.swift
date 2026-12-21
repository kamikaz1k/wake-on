import CoreImage
import Photos
import UIKit
import Vision

/// The pictures the book is made of: photos cropped round their people, the people cut out, and
/// the words. All made on the phone. (The evergreens and crystal are in `StoryTrim`.)
enum StoryArt {
    /// Height over width.
    static let textShape = 0.27
    private static let context = CIContext(options: [.cacheIntermediates: false])
    static let ink = UIColor(red: 0.13, green: 0.19, blue: 0.36, alpha: 1)

    /// `behind`: the photo without its people, for a card that stands well behind them.
    struct Globe { var photo: CGImage; var people: CGImage?; var behind: CGImage?; var cut: Cut }
    /// Which part of a photo that is (in shares of it, from its top left), whether there are people
    /// in front, and the whole photo, small: what its Live Photo needs to fit it.
    struct Cut { var crop: CGRect, people: Bool, still: CGImage }

    // MARK: Photos

    /// The photo for a globe, and its people cut out when Vision finds them.
    static func globe(_ id: String, behind: Bool = false) async -> Globe? {
        guard let image = await load(id, side: 1800) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> Globe? in
            let size = CGSize(width: image.width, height: image.height), close = square(around: faces(image), in: size)
            guard var photo = resized(image, crop: close, side: 1024) else { return nil }
            // Nobody stands in the globe with their hair or a shoulder sliced off: if the crop did
            // that, see more of the photo. If the photo itself did, it's shown whole instead,
            // filling the glass.
            var crop = close, found = cutout(photo)
            while let people = found, cutOff(people) {
                found = nil
                guard let more = wider(crop, in: size), let again = resized(image, crop: more, side: 1024) else { break }
                (crop, found) = (more, cutout(again))
                if let found, !cutOff(found) { photo = again }
            }
            let tiny = min(320 / max(size.width, size.height), 1)
            guard let still = resized(image, crop: CGRect(origin: .zero, size: size), width: Int(size.width * tiny), height: Int(size.height * tiny)) else { return nil }
            func cut(_ crop: CGRect, people: Bool) -> Cut {
                let crop = crop.integral
                return Cut(crop: CGRect(x: crop.minX / size.width, y: crop.minY / size.height, width: crop.width / size.width, height: crop.height / size.height), people: people, still: still)
            }
            guard let people = found else { return Globe(photo: photo, people: nil, cut: cut(close, people: false)) }
            // Softer behind them, so the cut-out stands in front.
            let soft = CIImage(cgImage: photo).clampedToExtent().applyingGaussianBlur(sigma: 5)
                .cropped(to: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
            return Globe(photo: context.createCGImage(soft, from: soft.extent) ?? photo, people: people, behind: behind ? without(people, photo: photo) : nil, cut: cut(crop, people: true))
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

    /// The next crop out from this one, about the same middle; nil when there's no more to see.
    static func wider(_ crop: CGRect, in size: CGSize) -> CGRect? {
        let most = min(size.width, size.height), side = min(crop.width * 1.35, most)
        guard side > crop.width + 1 else { return nil }
        return CGRect(x: min(max(crop.midX - side / 2, 0), size.width - side), y: min(max(crop.midY - side / 2, 0), size.height - side), width: side, height: side)
    }

    /// Whether a cut-out runs into the top or a side of its picture, which leaves a straight edge.
    /// The bottom doesn't count: it's under the snow.
    static func cutOff(_ people: CGImage) -> Bool {
        let n = 128
        guard let canvas = canvas(n, n) else { return false }
        canvas.draw(people, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        func solid(_ x: Int, _ y: Int) -> Bool { data[(y * n + x) * 4 + 3] > 128 }
        // The lowest part of the sides is behind the snow and the stand.
        let sides = 0..<(n * 4 / 5)
        return [(0..<n).filter { solid($0, 1) }.count, sides.filter { solid(1, $0) }.count, sides.filter { solid(n - 2, $0) }.count].contains { $0 > 4 }
    }

    private static func resized(_ image: CGImage, crop: CGRect, side: Int) -> CGImage? { resized(image, crop: crop, width: side, height: side) }
    private static func resized(_ image: CGImage, crop: CGRect, width: Int, height: Int) -> CGImage? {
        guard let cropped = image.cropping(to: crop.integral), let canvas = canvas(width, height) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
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
        let source = CIImage(cgImage: photo), extent = source.extent, fine = Double(photo.width) / 1024
        func cut(_ image: CIImage, blur: Double, at level: Double, sharpness: Double) -> CIImage {
            let gain = CIVector(x: sharpness, y: 0, z: 0, w: 0), bias = 0.5 - level * sharpness
            return image.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: extent).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": gain, "inputGVector": gain, "inputBVector": gain, "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ]).applyingFilter("CIColorClamp")
        }
        let inner = cut(mask, blur: 3.5 * fine, at: 0.58, sharpness: max(3.5 * fine, 1.9)), outer = cut(mask, blur: 3.5 * fine, at: 0.27, sharpness: max(3.5 * fine, 1.9))
        let clear = CIImage(color: .clear).cropped(to: extent)
        let paper = CIImage(color: CIColor(red: 0.99, green: 0.98, blue: 0.95)).cropped(to: extent)
        let edge = paper.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: outer])
        let people = source.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: edge, kCIInputMaskImageKey: inner])
        return context.createCGImage(people, from: extent)
    }

    /// The photo with its people painted out by the colours round them, softly: they stand in front
    /// of the card, and shouldn't be seen on it too.
    static func without(_ people: CGImage, photo: CGImage) -> CGImage? {
        let source = CIImage(cgImage: photo), extent = source.extent, clear = CIImage(color: .clear).cropped(to: extent), fine = Double(photo.width) / 1024
        let alpha = CIImage(cgImage: people).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let mask = alpha.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 12 * fine]).cropped(to: extent)
        let rest = clear.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: source, kCIInputMaskImageKey: mask])
        func spread(_ sigma: Double) -> CIImage { rest.clampedToExtent().applyingGaussianBlur(sigma: sigma * fine).cropped(to: extent) }
        // Near colours where there are some, further ones in the middle of someone large.
        let near = spread(36), far = spread(170).unpremultiplyingAlpha().settingAlphaOne(in: extent)
        let fill = near.unpremultiplyingAlpha().settingAlphaOne(in: extent).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: far, kCIInputMaskImageKey: near.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 4)])])
        let soft = source.clampedToExtent().applyingGaussianBlur(sigma: 4 * fine).cropped(to: extent)
        let image = fill.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: soft, kCIInputMaskImageKey: mask.applyingGaussianBlur(sigma: 8 * fine).cropped(to: extent)])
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

    // MARK: Words

    static func font(_ size: CGFloat, script: Bool) -> UIFont {
        if script, let font = UIFont(name: "SnellRoundhand-Bold", size: size) { return font }
        let base = UIFont.systemFont(ofSize: size, weight: .medium).fontDescriptor
        return UIFont(descriptor: base.withDesign(.serif)?.withSymbolicTraits(.traitItalic) ?? base, size: size)
    }

    typealias Part = (text: String, size: CGFloat, script: Bool)
    /// How parts of text fit in a box: how much smaller, and as narrow as they can be without
    /// another line, so no word is left alone on the last one.
    static func fit(_ parts: [Part], in size: CGSize, color: UIColor = ink, lines: CGFloat = 1.12) -> (text: NSAttributedString, scale: CGFloat, width: CGFloat, height: CGFloat) {
        var scale: CGFloat = 1, text = NSMutableAttributedString(), box = CGRect.zero
        func height(_ width: CGFloat) -> CGRect { text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil) }
        while true {
            text = NSMutableAttributedString()
            for (i, part) in parts.enumerated() where !part.text.isEmpty {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineHeightMultiple = part.script ? 1 : lines
                text.append(NSAttributedString(string: part.text + (i < parts.count - 1 ? "\n" : ""),
                                               attributes: [.font: font(part.size * scale, script: part.script), .foregroundColor: color, .paragraphStyle: style]))
            }
            box = height(size.width)
            guard box.height > size.height, scale > 0.2 else { break }
            scale *= 0.94
        }
        var width = size.width
        while width > 200, height(width - 20).height <= box.height + 1 { width -= 20 }
        return (text, scale, width, box.height)
    }

    private static func words(_ parts: [Part], width: Int, height: Int, color: UIColor) -> CGImage? {
        let size = CGSize(width: width, height: height), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let fit = fit(parts, in: size, color: color)
            fit.text.draw(with: CGRect(x: (size.width - fit.width) / 2, y: (size.height - fit.height) / 2, width: fit.width, height: fit.height + 4), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }.cgImage
    }

    /// What a page's words are made of, on a card `wide` by `high`.
    static func parts(_ book: StoryBook, page: Int) -> [Part] {
        page == 0 ? [(book.title, 150, true), (book.dedication, 48, false)] : page == book.count - 1 ? [(book.letter, 50, false)] : [(book.pages[page - 1].line, 62, false)]
    }

    static let wide = 1200, high = Int(1200 * textShape)
    static func line(_ text: String) -> CGImage? { words([(text, 62, false)], width: wide, height: high, color: ink) }
    static func letter(_ text: String) -> CGImage? { words([(text, 50, false)], width: wide, height: high, color: ink) }
    static func cover(_ book: StoryBook) -> CGImage? { words([(book.title, 150, true), (book.dedication, 48, false)], width: wide, height: high, color: ink) }
    static func plate(_ text: String) -> CGImage? { words([(text, 84, true)], width: 620, height: 124, color: UIColor(red: 1, green: 0.87, blue: 0.60, alpha: 1)) }
}
