import CoreGraphics
import Foundation
import Vision

/// What Vision can tell about one photo, all on the phone.
enum StoryVision {
    struct Findings {
        var faces = 0
        var faceQuality = 0.0
        var look = 0.0
        var utility = false
        var pet = false
        var print: Data?
    }

    /// Faces smaller than this share of the picture's height are passers-by.
    static let smallestFace = 0.06

    static func look(at image: CGImage) -> Findings {
        let handler = VNImageRequestHandler(cgImage: image)
        var found = Findings()
        // One at a time: a request the device can't run mustn't lose the others.
        func run<R: VNRequest>(_ request: R) -> R? {
            (try? handler.perform([request])) == nil ? nil : request
        }
        if let faces = run(VNDetectFaceCaptureQualityRequest())?.results?.filter({ $0.boundingBox.height >= smallestFace }) {
            found.faces = faces.count
            found.faceQuality = faces.compactMap { $0.faceCaptureQuality.map(Double.init) }.max() ?? 0
        }
        found.pet = run(VNRecognizeAnimalsRequest())?.results?.contains { $0.confidence > 0.7 } ?? false
        if let seen = run(VNGenerateImageFeaturePrintRequest())?.results?.first, seen.elementType == .float {
            found.print = seen.data
        }
        if #available(iOS 18.0, macOS 15.0, *), let scores = run(VNCalculateImageAestheticsScoresRequest())?.results?.first {
            found.look = Double(scores.overallScore)
            found.utility = scores.isUtility
        }
        return found
    }
}
