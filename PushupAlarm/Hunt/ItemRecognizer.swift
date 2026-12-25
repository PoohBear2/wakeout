import CoreGraphics
import CoreML
import Foundation
import ImageIO
import Vision

/// Is this a photo of that? Answered on the phone by the image classifier
/// that comes with iOS (`VNClassifyImageRequest`): nothing to download,
/// nothing to pay, and the photo never leaves the phone or touches its disk.
enum ItemRecognizer {
    struct Verdict: Equatable {
        var found: Bool
        /// How sure it is, against what the item asks for (1 = just enough).
        var strength: Double
    }

    /// Look at the whole photo, and again at the middle of it: the thing
    /// being shown is usually in the centre, but not always filling it.
    /// `wide`: an ultra-wide photo, whose middle half is what the normal
    /// lens would have taken, so that is looked at in the same two ways.
    static func look(at image: CGImage, orientation: CGImagePropertyOrientation = .up,
                     for item: HuntItem, wide: Bool = false) throws -> Verdict {
        var best = 0.0
        for share in wide ? [1, 0.5, 0.32] : [1, 0.64] {
            let region = CGRect(x: (1 - share) / 2, y: (1 - share) / 2, width: share, height: share)
            let seen = try labels(in: image, orientation: orientation, region: region)
            for (label, needed) in item.labels {
                best = max(best, (seen[label] ?? 0) / needed)
            }
            if best >= 1 { break }
        }
        return Verdict(found: best >= 1, strength: best)
    }

    /// Everything the classifier sees, with its confidence.
    static func labels(in image: CGImage, orientation: CGImagePropertyOrientation = .up,
                       region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) throws -> [String: Double] {
        let request = VNClassifyImageRequest()
        request.regionOfInterest = region
        #if targetEnvironment(simulator)
        // The Simulator has no neural engine to run it on.
        if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true }; return false }) {
            request.setComputeDevice(cpu, for: .main)
        }
        #endif
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        var out: [String: Double] = [:]
        for result in request.results ?? [] { out[result.identifier] = Double(result.confidence) }
        return out
    }
}
