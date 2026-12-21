// Cuts each globe off its table for the pictures in Assets.xcassets/Globes.
//   swift scripts/globes/cutout.swift <folder of globe-<style>.png> <Assets.xcassets/Globes>
// The pictures come from StoryTrimTests.testGlobePictures (TRIM_OUT), 1320 pixels wide. All are cut
// to the same frame (`StoryKeepsake.frame`), so the app can put its own drawing in their outline.
import AppKit
import CoreImage
import Vision

let from = URL(fileURLWithPath: CommandLine.arguments[1]), to = URL(fileURLWithPath: CommandLine.arguments[2]), context = CIContext()
/// The frame, in screen widths from the middle: StoryKeepsake.frame.
let frame = (x: -0.42, y: -0.53, w: 0.84, h: 1.22)
/// The glass, measured: its middle's height and radius, how far down it the stand begins, and where
/// the stand ends and what it's mirrored in begins.
let balls: [(style: String, y: CGFloat, r: CGFloat, neck: CGFloat, foot: CGFloat)] = [
    ("classic", 1631, 459, 0.93, 2868), ("ormolu", 1359, 481, 0.70, 2310), ("hearth", 1406, 481, 0.70, 2289), ("palace", 1233, 482, 0.78, 2868), ("delft", 1300.5, 481, 0.70, 2868),
]
try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
try #"{"info":{"author":"xcode","version":1}}"#.write(to: to.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
for ball in balls {
    let image = CIImage(contentsOf: from.appendingPathComponent("globe-\(ball.style).png"))!, w = image.extent.width, h = image.extent.height
    let handler = VNImageRequestHandler(ciImage: image), request = VNGenerateForegroundInstanceMaskRequest()
    try handler.perform([request])
    guard let found = request.results?.first else { print("\(ball.style): nothing found"); continue }
    let cut = context.createCGImage(CIImage(cvPixelBuffer: try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false)), from: image.extent)!
    let whole = context.createCGImage(image, from: image.extent)!
    let scale = 420 / (frame.w * w), canvas = CGContext(data: nil, width: 420, height: Int((420 * frame.h / frame.w).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    canvas.interpolationQuality = .high
    // Pixels of the picture, counted from its top left.
    canvas.scaleBy(x: scale, y: scale)
    canvas.translateBy(x: -(0.5 + frame.x) * w, y: CGFloat(canvas.height) / scale + h / 2 + frame.y * w)
    canvas.scaleBy(x: 1, y: -1)
    func draw(_ picture: CGImage, in clip: CGPath) {
        canvas.saveGState()
        canvas.addPath(clip)
        canvas.clip()
        canvas.translateBy(x: 0, y: h)
        canvas.scaleBy(x: 1, y: -1)
        canvas.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
        canvas.restoreGState()
    }
    // The stand as Vision found it; the glass is a circle.
    let neck = ball.y + ball.neck * ball.r
    draw(cut, in: CGPath(rect: CGRect(x: 0, y: neck, width: w, height: ball.foot - neck), transform: nil))
    draw(whole, in: CGPath(ellipseIn: CGRect(x: w / 2 - ball.r, y: ball.y - ball.r, width: 2 * ball.r, height: 2 * ball.r), transform: nil))
    let set = to.appendingPathComponent("Globe-\(ball.style).imageset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    try NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("globe.png"))
    try #"{"images":[{"filename":"globe.png","idiom":"universal","scale":"3x"}],"info":{"author":"xcode","version":1}}"#
        .write(to: set.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    print(ball.style, canvas.width, canvas.height)
}
