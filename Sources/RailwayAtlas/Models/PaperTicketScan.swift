import CoreGraphics
import Foundation
import JavaScriptCore
import RailwayCore

/// Review-only fields. In particular, a photographed identity is never part of a RailJourney.
struct PaperScanReview: Decodable, Sendable {
    var identity = "", warnings: [String] = [], qrMessage = "", numberCheck = ""
}

enum PaperTicketScan {
    typealias Parsed = (RailJourney?, PaperScanReview)
    static func readFramed(_ data: Data) throws -> Parsed {
        let framed = try PaperImageReader.upright(data, longestSide: 4096)
        return try recognize(framed, correctFirst: true) { try PaperImageReader.read(framed) }
    }
    private struct Fields: Decodable {
        var from: String?, to: String?, train: String?, date: String?, departure: String?
        var ticket: PassportTicket?
    }
    static func read(_ data: Data, cameraGuide: CGRect? = nil) throws -> Parsed {
        let upright = try PaperImageReader.upright(data, longestSide: 4096)
        if let cameraGuide {
            guard let framed = TicketPhotoCrop.insideGuide(cameraGuide, in: upright) else {
                throw DataError.invalid("无法确定白框范围，请重新拍摄。")
            }
            return try recognize(framed, correctFirst: true) { try PaperImageReader.read(framed) }
        }
        return try recognize(upright, correctFirst: upright.height > upright.width) { try PaperImageReader.read(data) }
    }

    private static func recognize(_ image: CGImage, correctFirst: Bool,
                                  readUncorrected: () throws -> PaperImageReader.Reading) throws -> Parsed {
        var original: Parsed?
        var corrected: Parsed?
        if !correctFirst {
            original = try? parse(readUncorrected())
            if let original, complete(original) { return original }
        }
        if let face = TicketPhotoCrop.corrected(image) {
            corrected = try? parse(PaperImageReader.read(face))
            if let corrected, complete(corrected) { return corrected }
        }
        if original == nil {
            do { original = try parse(readUncorrected()) }
            catch { if let corrected, corrected.0 != nil { return corrected }; throw error }
        }
        guard let original else { throw CocoaError(.fileReadCorruptFile) }
        guard let corrected, fieldScore(corrected) > fieldScore(original) else { return original }
        return corrected
    }
    private static func fieldScore(_ result: Parsed) -> Int {
        guard let ride = result.0, let ticket = ride.ticket else { return 0 }
        let fields = [ride.from, ride.to, ride.date, ride.train, ride.departure,
                      ticket.printedNumber ?? "", ticket.coach, ticket.seat, ticket.seatClass, ticket.fare,
                      ticket.attribute, ticket.paperKind ?? "", ticket.paperUsage ?? "", result.1.identity]
        let stationPenalty = !ride.from.isEmpty && ride.from == ride.to ? 8 : 0
        let numberPenalty = result.1.numberCheck == "conflict" ? 4 : 0
        return fields.filter { !$0.isEmpty }.count * 4 - min(3, result.1.warnings.count) - stationPenalty - numberPenalty
    }
    private static func complete(_ result: Parsed) -> Bool {
        fieldScore(result) == 56 && result.1.warnings.isEmpty
    }
    static func parse(_ photo: PaperImageReader.Reading) throws -> (RailJourney?, PaperScanReview) {
        let encoded = try JSONEncoder().encode(photo)
        guard let js = JSContext() else { throw DataError.invalid("无法打开票面识别组件") }
        let directory = MapContextFiles.directory
        let bundled = Bundle.main.url(forResource: "station-transliterations", withExtension: "js")
        let latin = bundled ?? directory.deletingLastPathComponent().appendingPathComponent("data/station-transliterations.js")
        if let table = try? String(contentsOf: latin, encoding: .utf8) { js.evaluateScript(table) }
        if photo.lines.contains(where:{ $0.text.range(of:#"^\s*2[0-9]{2,3}\s*$"#,options:.regularExpression) != nil }),
           let index = try? String(contentsOf:directory.appendingPathComponent("national.js"),encoding:.utf8) {
            js.evaluateScript(index)
        }
        js.evaluateScript(try String(contentsOf: directory.appendingPathComponent("paper-scan.js"), encoding: .utf8))
        let input = try JSONSerialization.jsonObject(with: encoded)
        guard let result = js.objectForKeyedSubscript("RailwayPaperScan")?.invokeMethod("read", withArguments: [input]),
              js.exception == nil, let dict = result.toDictionary() else { throw DataError.invalid("无法读取票面字段") }
        let parsed = try JSONSerialization.data(withJSONObject: dict)
        let fields = try JSONDecoder().decode(Fields.self, from: parsed)
        let review = PaperScanReview(identity: dict["identity"] as? String ?? "", warnings: dict["warnings"] as? [String] ?? [],
                                     qrMessage: dict["qrMessage"] as? String ?? "", numberCheck: dict["numberCheck"] as? String ?? "")
        guard var ticket = fields.ticket else { return (nil, review) }
        let seat = PassportSeat.read(ticket.seat, seatClass: ticket.seatClass)
        if !seat.code.isEmpty { ticket.seat = seat.code }
        var ride = RailJourney(date: fields.date ?? "", train: fields.train ?? "", from: fields.from ?? "", to: fields.to ?? "",
                               departure: fields.departure ?? "", source: "纸票识别 · 待核对")
        ride.ticket = ticket
        return (ride, review)
    }
}
