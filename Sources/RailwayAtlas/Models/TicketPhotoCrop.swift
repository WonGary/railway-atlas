import CoreImage
import Vision
import ImageIO
import UniformTypeIdentifiers

enum TicketPhotoCrop {
    /// Persist only the upright guide, without source metadata, neighbouring tickets or original file.
    static func stage(_ data: Data, guide: CGRect) throws -> Data {
        let upright = try PaperImageReader.upright(data, longestSide: 4096)
        guard let crop = insideGuide(guide, in: upright) else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, crop, [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }
    /// Both rectangles are in the oriented preview layer, including any letterboxing.
    static func normalizedGuide(_ guide: CGRect, in previewImage: CGRect) -> CGRect? {
        guard !previewImage.isEmpty, !previewImage.isInfinite, !guide.isEmpty,
              previewImage.contains(guide) else { return nil }
        return CGRect(x: (guide.minX - previewImage.minX) / previewImage.width,
                      y: (guide.minY - previewImage.minY) / previewImage.height,
                      width: guide.width / previewImage.width, height: guide.height / previewImage.height)
    }

    /// Crop the EXIF-upright image. Round inward so no pixel outside the guide enters a retry.
    static func insideGuide(_ guide: CGRect, in image: CGImage) -> CGImage? {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard !guide.isEmpty, unit.contains(guide) else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let left = ceil(guide.minX * w), top = ceil(guide.minY * h)
        let right = floor(guide.maxX * w), bottom = floor(guide.maxY * h)
        guard right > left, bottom > top else { return nil }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }

    static func corrected(_ image: CGImage) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // Detect at a document scale so that the fine lines printed inside the ticket
        // do not dominate, then apply the normalized corners to the original pixels.
        let scale = min(1, 1200 / max(w, h))
        let small = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let handler = VNImageRequestHandler(ciImage: small)
        let document = VNDetectDocumentSegmentationRequest()
        try? handler.perform([document])
        let outlines = VNDetectRectanglesRequest()
        outlines.maximumObservations = 12
        outlines.minimumAspectRatio = 0.20
        outlines.maximumAspectRatio = 1.0
        outlines.minimumSize = 0.12
        outlines.quadratureTolerance = 32
        outlines.minimumConfidence = 0.60
        try? handler.perform([outlines])
        let documents = (document.results ?? []).filter { $0.confidence >= 0.8 }
        let observations = documents.map { ($0, CGFloat(0.4)) } + (outlines.results ?? []).map { ($0, CGFloat.zero) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot((a.x - b.x) * w, (a.y - b.y) * h) }
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let candidates = observations.compactMap { obs, documentBonus -> (VNRectangleObservation, CGFloat)? in
            let box = obs.boundingBox
            let width = (distance(obs.topLeft, obs.topRight) + distance(obs.bottomLeft, obs.bottomRight)) / 2
            let height = (distance(obs.topLeft, obs.bottomLeft) + distance(obs.topRight, obs.bottomRight)) / 2
            let ratio = width / max(1, height)
            guard area(box) > 0.09, width > 360, (1.26...1.93).contains(ratio) else { return nil }
            let aspectScore = 1 - abs(ratio / 1.58 - 1)
            let score = aspectScore + 0.7 * sqrt(area(box)) + 0.2 * CGFloat(obs.confidence) + documentBonus
            return (obs, score)
        }.sorted { $0.1 > $1.1 }
        guard let (best, score) = candidates.first else { return nil }
        // Ambiguous outlines leave the supplied image as the recognition boundary.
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
        // Restore the stock's physical aspect after rectification. Side lengths measured
        // in a tilted photograph can otherwise leave the lettering stretched.
        let scaleY = rectified.extent.width / (1.58 * rectified.extent.height)
        let face = rectified.transformed(by: CGAffineTransform(scaleX: 1, y: scaleY))
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(face, from: face.extent,
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
