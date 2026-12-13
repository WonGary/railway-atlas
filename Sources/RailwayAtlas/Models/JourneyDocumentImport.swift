import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import RailwayCore
import Vision

enum JourneyDocumentImport {
    // Text-only PDF path. Photographs use the positioned reader and a transient identity review.
    static func paperTicket(_ text: String) -> RailJourney? {
        let s = text.folding(options: .widthInsensitive, locale: nil)
        func captures(_ pattern: String) -> [[String]] {
            guard let r = try? NSRegularExpression(pattern: pattern) else { return [] }
            let n = s as NSString
            return r.matches(in: s, range: NSRange(location: 0, length: n.length)).map { m in
                (1..<m.numberOfRanges).map { m.range(at:$0).location == NSNotFound ? "" : n.substring(with:m.range(at:$0)) }
            }
        }
        let date = captures(#"((?:19|20)\d{2})\s*[年./-]\s*(\d{1,2})\s*[月./-]\s*(\d{1,2})"#).first
        let train = captures(#"(?<![A-Za-z0-9])([GDCZTKYSL]\s*\d{1,4})(?![A-Za-z0-9])"#).first?.first ?? ""
        let stations = captures(#"([\p{Han}]{1,9})站(?!售|码)"#).compactMap(\.first)
        let fare = captures(#"[¥￥]\s*(\d+(?:\.\d{1,2})?)"#).first?.first ?? ""
        guard date != nil, !train.isEmpty || stations.count >= 2, !fare.isEmpty || stations.count >= 2 else { return nil }
        let d = date!
        let time = captures(#"(?<!\d)([012]?\d):([0-5]\d)"#).first
        var ride = RailJourney(date: String(format:"%@-%02d-%02d",d[0],Int(d[1]) ?? 0,Int(d[2]) ?? 0),
            train: train.replacingOccurrences(of:" ",with:""), from: stations.first ?? "", to: stations.dropFirst().first ?? "",
            departure: time.map { String(format:"%02d:%@",Int($0[0]) ?? 0,$0[1]) } ?? "", source:"纸票 OCR · 待核对")
        var t = PassportTicket(); t.fare = fare
        let seatClasses = PaperCatalog.seats.map { $0[1] }.sorted { $0.count > $1.count }
        t.seatClass = seatClasses.first(where: s.contains) ?? ""
        let carriage = #"((?:加[ \t]*)?[0-9]{1,3})[ \t]*车(?:厢)?"#
        t.coach = captures(carriage).first?.first?.filter { !$0.isWhitespace } ?? ""
        let place = #"[ \t]*([0-9]{1,4}(?:[ \t]*号[ \t]*(?:[上中下]铺?|[A-Za-z](?![A-Za-z0-9]))|[ \t]*[A-Za-z][ \t]*号?|[ \t]*[上中下]铺?|[ \t]*号)?)"#
        if let raw = captures(carriage + place).first?.last {
            let parsed = PassportSeat.read(raw, seatClass: t.seatClass)
            t.seat = parsed.code.isEmpty ? raw.trimmingCharacters(in: .whitespaces) : parsed.code
        }
        // Printed numbers, not identity data: the red upper number and the 21-character lower serial.
        t.printedNumber = captures(#"(?<![A-Za-z0-9])([A-Z]\d{6})(?![A-Za-z0-9])"#).first?.first
        t.printedSerial = captures(#"(?<![0-9])((?:\d\s?){14}[A-Z](?:\s?\d){6})(?![0-9A-Z])"#).first?.first
            .flatMap(PassportTicket.readSerial)
        ride.ticket = t.isEmpty ? nil : t
        return ride
    }
    struct Result: Sendable {
        var journeys: [RailJourney] = []
        var notes: [String] = []
        var backupIDs: Set<UUID> = []
        var paperReviews: [UUID:PaperScanReview] = [:]

        mutating func addPhoto(_ data: Data, otherImages: Bool = false, cameraGuide: CGRect? = nil) throws {
            let (ride, review) = try PaperTicketScan.read(data, cameraGuide: cameraGuide)
            if let ride {
                journeys.append(ride)
                paperReviews[ride.id] = review
            } else if cameraGuide == nil && otherImages && review.qrMessage.isEmpty {
                let photo = try PaperImageReader.read(data)
                let text = photo.lines.filter { $0.region == nil }.map(\.text).joined(separator:"\n")
                let ordinary = JourneyImport.text(text, source:"票据图片识别").filter {
                    !$0.date.isEmpty && (!$0.train.isEmpty || !$0.from.isEmpty && !$0.to.isEmpty)
                }
                journeys += ordinary
                if ordinary.isEmpty { notes += review.warnings }
            } else {
                notes += ([review.qrMessage] + review.warnings).filter { !$0.isEmpty }
            }
        }
    }
    static func read(_ urls: [URL], databasesOnly: Bool = false, evidence: PassportEvidenceSource? = nil,
                     personalName: String = "") async -> Result {
        await Task.detached(priority: .userInitiated) {
            var result = Result()
            var skipped = 0
            func addText(_ text: String, ordinarySource: String) {
                if let evidence {
                    let extracted = PassportEvidence.extract(text, source: evidence, personalName: personalName)
                    result.journeys += extracted.rides; skipped += extracted.skipped
                } else if (ordinarySource.contains("图片") || ordinarySource.contains("PDF")), let paper = paperTicket(text) {
                    result.journeys.append(paper)
                } else { result.journeys += JourneyImport.text(text, source: ordinarySource) }
            }
            for url in urls.prefix(30) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 20_000_000 else { throw DataError.invalid("文件超过 20 MB") }
                    let ext = url.pathExtension.lowercased()
                    if databasesOnly || ["db", "sqlite", "sqlite3", "railwaydb"].contains(ext) {
                        guard evidence == nil else { throw DataError.invalid("请在「选择纪念票册」中打开数据库。") }
                        let imported = try RailwayPassportDatabase.importJourneys(at: url)
                        result.journeys += imported
                        result.backupIDs.formUnion(imported.map(\.id))
                        result.notes.append("\(url.lastPathComponent) · \(imported.count) 条护照候选")
                        continue
                    }
                    let data = try Data(contentsOf: url)
                    switch ext {
                    case "json":
                        guard evidence == nil else { throw DataError.invalid("请用截图、PDF 或表格文字提供来源明细。") }
                        let rows = try RailJourneyArchive.decode(data).journeys
                        result.journeys += rows
                        result.backupIDs.formUnion(rows.map(\.id))
                    case "csv", "tsv":
                        let text = try JourneyImport.tableText(data)
                        if evidence != nil { addText(text, ordinarySource: "") }
                        else {
                            let batch = try JourneyImport.csvBatch(text)
                            result.journeys += batch.rides
                            if batch.skipped > 0 { result.notes.append("\(url.lastPathComponent)：\(batch.skipped) 行未列入候选。请在积分助手中核对乘车人、交易类型和核对决定。") }
                        }
                    case "pdf":
                        guard let doc = PDFDocument(data: data), !doc.isLocked, doc.pageCount <= 30 else {
                            throw DataError.invalid("PDF 加密、损坏或超过 30 页")
                        }
                        for i in 0..<doc.pageCount {
                            let text = doc.page(at: i)?.string ?? ""
                            let extracted = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            let content: String
                            if extracted.count > 20 { content = extracted }
                            else { content = try recognizePDF(data, page: i + 1) }
                            addText(content, ordinarySource: "PDF 票据 · 第 \(i + 1) 页")
                        }
                    case "txt", "text":
                        guard let text = String(data: data, encoding: .utf8) else { throw DataError.invalid("请使用 UTF-8 文字") }
                        addText(text, ordinarySource: "文字导入")
                    default:
                        guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                              CGImageSourceGetCount(imageSource) > 0 else {
                            throw DataError.invalid("不支持这个文件，请选车票图片、PDF 或已支持的数据文件。")
                        }
                        if evidence == nil {
                            try result.addPhoto(data, otherImages:true)
                            continue
                        }
                        let request = VNRecognizeTextRequest()
                        configure(request)
                        let props = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
                        let orientation = CGImagePropertyOrientation(rawValue: (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1) ?? .up
                        try VNImageRequestHandler(data: data, orientation: orientation, options: [:]).perform([request])
                        let text = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
                        addText(text, ordinarySource: "票据图片识别")
                    }
                } catch { result.notes.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
            }
            if urls.count > 30 { result.notes.append("每批最多 30 个文件，剩余文件请另行导入") }
            if skipped > 0 { result.notes.append("\(skipped) 段未识别为完整的乘车明细，可换详情截图或粘贴文字。") }
            if result.journeys.isEmpty { result.notes.append("没有提取到记录。可粘贴文字，或手动补记。") }
            return result
        }.value
    }

    static func readBook(_ url: URL) async throws -> [RailJourney] {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 20_000_000 else {
                throw DataError.invalid("文件超过 20 MB")
            }
            return try RailwayPassportDatabase.ticketBookDrafts(at: url)
        }.value
    }

    private static func configure(_ request: VNRecognizeTextRequest) {
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = false
    }
    private static func recognizePDF(_ data: Data, page number: Int) throws -> String {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              let page = doc.page(at: number) else { throw DataError.invalid("无法读取 PDF 页面") }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { throw DataError.invalid("PDF 页面尺寸无效") }
        let scale = min(3, 2400 / max(box.width, box.height))
        let width = max(1, Int(box.width * scale)), height = max(1, Int(box.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw DataError.invalid("无法识别 PDF 页面")
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.concatenate(page.getDrawingTransform(.mediaBox,
                                                      rect: CGRect(x: 0, y: 0, width: width, height: height),
                                                      rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw DataError.invalid("PDF 页面渲染失败") }
        let request = VNRecognizeTextRequest()
        configure(request)
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
    }
}
