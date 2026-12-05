import CoreImage
import Vision

enum TicketPhotoCrop {
    /// `image` has already been rotated according to EXIF. The optional guide is in the
    /// same upright coordinate space, with its origin at the top left.
    static func corrected(_ image: CGImage, guide: CGRect?) -> CGImage? {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 12
        request.minimumAspectRatio = 0.40
        request.maximumAspectRatio = 0.86
        request.minimumSize = 0.16
        request.quadratureTolerance = 26
        request.minimumConfidence = 0.60
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let hint = guide.map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * w, (a.y - b.y) * h) }
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let candidates = (request.results ?? []).compactMap { obs -> (VNRectangleObservation, CGFloat)? in
            let box = obs.boundingBox
            let width = (distance(obs.topLeft, obs.topRight) + distance(obs.bottomLeft, obs.bottomRight)) / 2
            let height = (distance(obs.topLeft, obs.bottomLeft) + distance(obs.topRight, obs.bottomRight)) / 2
            let ratio = width / max(1, height)
            guard area(box) > 0.09, width > 360, (1.26...1.93).contains(ratio) else { return nil }
            let aspectScore = 1 - abs(ratio / 1.58 - 1)
            var score = aspectScore + 0.7 * sqrt(area(box)) + 0.2 * CGFloat(obs.confidence)
            if let hint {
                let intersection = area(box.intersection(hint))
                let overlap = intersection / max(0.001, area(box) + area(hint) - intersection)
                guard overlap > 0.24, intersection / area(box) > 0.43 else { return nil }
                score += 1.8 * overlap
            }
            return (obs, score)
        }.sorted { $0.1 > $1.1 }
        guard let (best, score) = candidates.first else { return nil }
        // Two similarly plausible tickets in different locations need the original frame.
        if candidates.dropFirst().contains(where: { other, otherScore in
            score - otherScore < 0.14 && area(best.boundingBox.intersection(other.boundingBox)) <
                0.55 * min(area(best.boundingBox), area(other.boundingBox))
        }) { return nil }
        let box = best.boundingBox
        func padded(_ p: CGPoint) -> CIVector {
            // Extend outward a little to keep text printed right up to either edge.
            let x = max(0, min(1, box.midX + (p.x - box.midX) * 1.035))
            let y = max(0, min(1, box.midY + (p.y - box.midY) * 1.035))
            return CIVector(x: x * w, y: y * h)
        }
        let tl = padded(best.topLeft), tr = padded(best.topRight)
        let bl = padded(best.bottomLeft), br = padded(best.bottomRight)
        // An axis-aligned crop preserves the thin strokes on already straight tickets.
        if max(abs(tl.y - tr.y), abs(bl.y - br.y)) < box.width * w * 0.012,
           max(abs(tl.x - bl.x), abs(tr.x - br.x)) < box.height * h * 0.012 {
            let x = min(tl.x, bl.x), y = min(bl.y, br.y)
            let right = max(tr.x, br.x), top = max(tl.y, tr.y)
            return image.cropping(to: CGRect(x: x, y: h - top, width: right - x, height: top - y).integral)
        }
        let rectified = CIImage(cgImage: image).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": tl, "inputTopRight": tr, "inputBottomLeft": bl, "inputBottomRight": br
        ])
        guard !rectified.extent.isEmpty, rectified.extent.width.isFinite, rectified.extent.height.isFinite,
              max(rectified.extent.width, rectified.extent.height) <= 6500 else { return nil }
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(rectified, from: rectified.extent)
    }
}
