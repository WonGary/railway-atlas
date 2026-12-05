import CoreImage
import Foundation
import ImageIO
import Vision

enum PaperImageReader {
    /// Fractions of the upright photograph, measured from its upper left.
    struct Line: Codable {
        var text: String, x: Double, y: Double, w: Double, h: Double
        var confidence: Float
        var region: String? = nil
    }
    struct Code: Codable {
        var kind = "none", length = 0
        var ticketText: String?
        var numberPrefix: String?
    }
    struct Reading: Codable { var lines: [Line]; var qr: Code; var markPixels: [UInt8]? = nil }

    private static func code(in image: CGImage) -> Code {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let hits = request.results, let hit = hits.first else { return Code() }
        if hits.count > 1 { return Code(kind: "multiple") }
        let text = hit.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty { return Code(kind: "detected", length: hit.payloadData?.count ?? 0) }
        if text.utf8.allSatisfy({ (48...57).contains($0) }) {
            return Code(kind: "digits", length: text.count,
                        numberPrefix: text.count == 144 ? String(text.prefix(8)) : nil)
        }
        if text.utf8.count <= 4096, let first = text.components(separatedBy: .newlines).first,
           first == "铁路图鉴 · 收藏样张" || first == "铁路纪念票" {
            return Code(kind: "keepsake", length: text.utf8.count, ticketText: text)
        }
        return Code(kind: "opaque", length: text.utf8.count)
    }

    private static func crop(_ rect: CGRect, from image: CGImage) -> CGImage? {
        let pixels = rect.applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
        return image.cropping(to: pixels.integral)
    }
    private static func lines(in image: CGImage, frame: CGRect, region: String? = nil, latin: Bool = false) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = latin ? ["en-US"] : ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.005
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch {
            // Vision may run out of accelerator resources while importing a batch.
            guard let cpu = try request.supportedComputeStageDevices[.main]?.first(where: {
                if case .cpu = $0 { return true }; return false
            }) else { throw error }
            request.setComputeDevice(cpu, for: .main)
            try VNImageRequestHandler(cgImage: image).perform([request])
        }
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return Line(text: text.string, x: frame.minX + box.minX * frame.width,
                        y: frame.minY + (1 - box.maxY) * frame.height, w: box.width * frame.width,
                        h: box.height * frame.height, confidence: text.confidence, region: region)
        }
    }

    static func upright(_ data: Data, longestSide: Int) throws -> CGImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
    static func read(_ data: Data) throws -> Reading {
        try read(upright(data, longestSide: 3000))
    }
    static func read(_ image: CGImage) throws -> Reading {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        var qr = code(in: image)
        if qr.kind == "none" || qr.kind == "detected" {
            for (x,y,w,h) in [(0.48,0.28,0.50,0.62),(0.20,0.30,0.56,0.62),(0.05,0.13,0.55,0.68)] {
                guard let part = crop(CGRect(x: x, y: y, width: w, height: h), from: image) else { continue }
                let next = code(in: part)
                if next.kind != "none" && next.kind != "detected" { qr = next; break }
            }
        }
        let initial: [Line]
        do { initial = try lines(in: image, frame: full) }
        catch {
            if qr.kind != "none" { return Reading(lines: [], qr: qr) }
            throw error
        }
        var all = initial
        guard let date = all.first(where: { $0.text.range(of: #"(19|20)[0-9]{2}.*[月日].*[:：]"#, options: .regularExpression) != nil }),
              date.w > 0.12, date.w < 0.7 else { return Reading(lines: all, qr: qr) }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        // The date/time occupies a consistent fraction of the printed line; scaling the
        // windows with it also works when the picture includes the table around the ticket.
        let width = date.w, unit = width * Double(image.width) / Double(image.height)
        func frame(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
            CGRect(x: date.x + x * width, y: date.y + y * unit, width: w * width, height: h * unit).intersection(full)
        }
        func reread(_ name: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                    latin: Bool = false, red: Bool = false, restoreInk: Bool = false) {
            let rect = frame(x,y,w,h)
            guard !rect.isNull, let part = crop(rect, from: image) else { return }
            autoreleasepool {
                var input = part
                if red || restoreInk {
                    let ci = CIImage(cgImage: part)
                    let v = CIVector(x: -5, y: 2.5, z: 2.5, w: 0)
                    let ink = red ? ci.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector":v,"inputGVector":v,"inputBVector":v,"inputBiasVector":CIVector(x:1,y:1,z:1,w:0)]) :
                        ci.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:0,kCIInputContrastKey:2.5])
                          .applyingFilter("CIMorphologyMinimum",parameters:[kCIInputRadiusKey:max(1,Double(part.width)/310)])
                    if let rendered = context.createCGImage(ink, from: ci.extent) { input = rendered }
                }
                all += (try? lines(in: input, frame: rect, region: name, latin: latin)) ?? []
            }
        }
        reread("header", -0.04, -0.44, 0.77, 0.30, latin: true, red: true)
        reread("service", 0.64, -0.30, 0.56, 0.24, latin: true)
        if let number = all.first(where: { $0.text.trimmingCharacters(in:.whitespaces).range(of:#"^[0-9]{3,4}$"#,options:.regularExpression) != nil &&
            $0.y < date.y && $0.x > date.x + 0.5*width && $0.x < date.x + 1.15*width }) {
            let left = (number.x-date.x)/width-0.02, top = (number.y-date.y)/unit-0.025
            reread("serviceInk",left,top,number.w/width+0.04,number.h/unit+0.05,latin:true,restoreInk:true)
        }
        reread("date", -0.03, -0.03, 1.08, 0.15)
        if date.text.range(of: #"年\s*[0-9]{3}月"#, options: .regularExpression) != nil {
            reread("dateLatin", -0.015, -0.015, 1.04, 0.125, latin: true)
        }
        reread("place", 1.06, -0.045, 0.90, 0.18)
        reread("seatLatin", 1.07, -0.045, 0.86, 0.18, latin: true)
        reread("fare", -0.03, 0.086, 0.57, 0.18)
        reread("marks", 0.62, 0.065, 0.49, 0.21)
        reread("identity", -0.04, 0.33, 1.46, 0.25)
        var markPixels: [UInt8]?
        let rect = frame(0.58, 0.075, 0.56, 0.176)
        if !rect.isNull, let part = crop(rect, from: image) {
            var buffer = [UInt8](repeating: 255, count: 160 * 50)
            let drawn = buffer.withUnsafeMutableBytes { bytes -> Bool in
                guard let ctx = CGContext(data: bytes.baseAddress, width: 160, height: 50, bitsPerComponent: 8,
                    bytesPerRow: 160, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.interpolationQuality = .high
                ctx.draw(part, in: CGRect(x: 0, y: 0, width: 160, height: 50))
                return true
            }
            if drawn { markPixels = buffer }
        }
        return Reading(lines: all, qr: qr, markPixels: markPixels)
    }
}
