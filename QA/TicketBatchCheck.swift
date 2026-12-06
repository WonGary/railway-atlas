import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import RailwayCore

// Standalone harness: the app uses the same bundled parser. No real tickets or user database.
enum MapContextFiles {
    static let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Web/station-directory")
}
@main enum TicketBatchCheck {
    struct Failed: Error { let message: String }
    static func assertThat(_ ok: Bool, _ message: String) throws { if !ok { throw Failed(message: message) } }
    static func artificialPhoto() throws -> Data {
        guard let ctx = CGContext(data: nil, width: 1000, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failed(message:"canvas") }
        ctx.setFillColor(CGColor(red:1,green:0,blue:0,alpha:1)); ctx.fill(CGRect(x:0,y:0,width:1000,height:800))
        ctx.setFillColor(CGColor(gray:1,alpha:1)); ctx.fill(CGRect(x:250,y:200,width:500,height:400))
        let out = NSMutableData()
        guard let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { throw Failed(message:"image") }
        CGImageDestinationAddImage(dest, image, nil)
        try assertThat(CGImageDestinationFinalize(dest), "encode"); return out as Data
    }
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ticket-batch-qa-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var r = RailJourney(date:"2016-12-06",train:"G101",from:"甲",to:"乙",departure:"08:45")
        var o = r; o.id = UUID(); o.train = "Ｇ１０１"; o.from = "甲站"; o.departure = ""
        func hit(_ a: RailJourney, _ b: RailJourney) -> Bool { PassportDuplicates.review([a],existing:[b])[a.id] != nil }
        try assertThat(hit(r,o), "station suffix, width and missing time")
        let batch = PassportDuplicates.review([r,o],existing:[])
        try assertThat(batch[r.id] == nil && batch[o.id]?.first?.detail.contains("本批第 1") == true, "within batch only later candidate")
        var alt = o; alt.to = "丙"; try assertThat(!hit(r,alt),"different segments")
        alt = o; alt.date = "2016-12-07"; try assertThat(!hit(r,alt),"different dates")
        alt = o; alt.from = ""; try assertThat(hit(r,alt),"one endpoint missing")
        alt = o; alt.from = ""; alt.to = ""; try assertThat(!hit(r,alt),"date+train alone insufficient")
        alt = o; alt.departure = "09:45"; try assertThat(!hit(r,alt),"incompatible times")
        var t = PassportTicket(); t.coach="02"; t.seat="017A"; t.seatClass="二等座"; r.ticket=t
        t.coach="2"; t.seat="017B"; o.ticket=t; try assertThat(!hit(r,o),"different passengers' seats")
        t.seat="017a"; o.ticket=t; try assertThat(!hit(r,o),"case-sensitive seat")
        t.seat="017A"; o.ticket=t; try assertThat(hit(r,o),"same seat different coach padding")
        o.setPassenger(.other); r.setPassenger(.mine); try assertThat(!hit(r,o),"different known owners")
        t.printedNumber="A123456"; r.ticket=t; o.ticket=t; o.from="丙"; o.to="丁"
        try assertThat(hit(r,o),"same number on same day")
        o.date="2010-01-01"; try assertThat(!hit(r,o),"upper number alone is insufficient")
        t.printedSerial="12345678901234A123456"; r.ticket=t; o.ticket=t
        try assertThat(hit(r,o),"full serial despite mismatched OCR date")

        let data = try artificialPhoto(), guide = CGRect(x:0.25,y:0.25,width:0.5,height:0.5)
        let cropped = try TicketPhotoCrop.stage(data, guide: guide)
        let frame = try PaperImageReader.upright(cropped,longestSide:4096)
        try assertThat(frame.width == 500 && frame.height == 400,"cropped pixels")
        var pixel = [UInt8](repeating:0,count:4)
        try pixel.withUnsafeMutableBytes { p in
            let ctx = CGContext(data:p.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.interpolationQuality = .high; ctx.draw(frame,in:CGRect(x:0,y:0,width:1,height:1))
            try assertThat(p[0]>245 && p[1]>245 && p[2]>245,"outer red ticket not persisted")
        }
        do { _ = try TicketPhotoCrop.stage(data, guide: CGRect(x:0.9,y:0,width:1,height:1)); throw Failed(message:"out-of-bounds accepted") }
        catch is CocoaError {}
        let disk = TicketCaptureDisk(folder:root)
        let first = try await disk.append(cropped); let a = first.rows[0].id
        let two = try await disk.append(cropped); let b = two.rows[1].id
        try assertThat(two.rows.map(\.id) == [a,b] && a != b && !two.rows.contains(where:\.isProcessed),"two presses, ordered and staged")
        let review = PaperScanReview(identity:"PRIVATE_TEST_ONLY",warnings:["测试警告"],qrMessage:"已核对",numberCheck:"match")
        _ = try await disk.finish(a, journey:r, review:review, error:nil)
        let resumed = TicketCaptureDisk(folder:root)
        let m = try await resumed.snapshot()
        try assertThat(m.id == first.id && m.rows[0].journey?.id == a && m.rows[1].isProcessed == false,"restart mid batch")
        let persisted = try String(contentsOf: root.appendingPathComponent("batch.json"),encoding:.utf8)
        try assertThat(!persisted.contains("PRIVATE_TEST_ONLY"),"identity not serialized")
        _ = try await resumed.finish(b, journey:nil, review:nil, error:"待重拍")
        var manual = r; manual.id = b; manual.note = "手动核对"
        try await resumed.edit(manual,batchID:first.id)
        _ = try await resumed.remove(batchID:UUID(),ids:[b])
        try assertThat(try await resumed.snapshot().rows.count == 2,"unrelated batch not removed")
        let keep = try await resumed.remove(batchID:first.id,ids:[a])
        try assertThat(keep.rows.count == 1 && keep.rows[0].journey?.note == "手动核对","only registered ticket removed")
        try assertThat(try await resumed.image(b) == cropped,"retained input for manual review")
        let last = try await resumed.remove(batchID:first.id,ids:[b])
        try assertThat(last.rows.isEmpty && last.id != first.id,"finished batch gets fresh id")
        try assertThat(!FileManager.default.fileExists(atPath:root.appendingPathComponent(a.uuidString + ".jpg").path),"staged image removed")
        // Drive the real staging and serial OCR worker. A blank in-frame photo must still surface for manual review.
        let worker = TicketCaptureInbox(folder: root.appendingPathComponent("worker"))
        await worker.restore()
        try await worker.stage(data, guide:guide); try await worker.stage(data, guide:guide)
        for _ in 0..<300 where worker.processed < 2 { try await Task.sleep(for:.milliseconds(100)) }
        try assertThat(worker.rows.count == 2 && worker.processed == 2 && worker.issue == nil && worker.rows.allSatisfy { $0.warning != nil }, "two blank shots return as reviewable failures")
        print("PASS: duplicate candidates, strict crop, two shutters, recovery, privacy, manual edit, selective cleanup and serial on-device OCR paths")
    }
}
