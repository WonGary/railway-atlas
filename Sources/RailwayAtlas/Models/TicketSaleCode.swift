import Foundation

/// Digits 6–10 of the bottom serial: two for the sale method, three for the window.
/// The published sources give code ranges only (Web/station-directory/ticket-sale-codes.json),
/// so generated values stay inside the ranges a ticket office would print. Web/sale-code.js
/// implements the same hash and ranges; Portable/check-sale-codes.mjs compares the two.
enum TicketSaleCode {
    private struct Band { let from: Int; let to: Int; let weight: Int }
    private static let station = [Band(from:0, to:9, weight:6), Band(from:10, to:19, weight:1), Band(from:30, to:39, weight:3)]
    private static let agency = [Band(from:20, to:29, weight:2)]
    private static let windows = 1...200

    /// FNV-1a over UTF-16 code units, then a splitmix-style finaliser.
    static func hash(_ text: String) -> UInt32 {
        var h: UInt32 = 0x811c9dc5
        for unit in text.utf16 { h ^= UInt32(unit); h = h &* 0x01000193 }
        h ^= h >> 16; h = h &* 0x7feb352d
        h ^= h >> 15; h = h &* 0x846ca68b
        h ^= h >> 16
        return h
    }

    private static func pick(_ bands: [Band], _ value: UInt32) -> Int {
        let total = bands.reduce(0) { $0 + $1.weight * ($1.to - $1.from + 1) }
        var slot = Int(value % UInt32(total))
        for band in bands {
            let size = band.weight * (band.to - band.from + 1)
            if slot < size { return band.from + slot / band.weight }
            slot -= size
        }
        return bands[0].from
    }

    /// Five digits that stay the same for the same seed.
    static func generate(seed: String, agency isAgency: Bool = false) -> String {
        let method = pick(isAgency ? agency : station, hash("sale|\(seed)"))
        let window = windows.lowerBound + Int(hash("window|\(seed)") % UInt32(windows.count))
        return String(format: "%02d%03d", method, window)
    }

    static func describe(_ code: String) -> String {
        guard code.count == 5, code.allSatisfy({ $0.isASCII && $0.isNumber }),
              let method = Int(code.prefix(2)), let window = Int(code.suffix(3)) else { return "" }
        let kind = switch method {
        case 0...9: "车站发售"
        case 10...19: "预约预订"
        case 20...29: "代售"
        case 30...39: "自动售票"
        case 40...49: "备用"
        case 90...98: "管理"
        case 99: "技术维护"
        default: "未定义"
        }
        let place = window == 0 ? "窗口 000" : window <= 200 ? "窗口 \(window)" : window <= 255 ? "管理窗口 \(window)" : "编号 \(window)"
        return "\(kind) · \(place)"
    }

    /// The seed ties the code to one ride: the same ride reopens with the same digits.
    static func seed(origin: String, destination: String, date: String, train: String) -> String {
        [origin, destination, date, train].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "|")
    }
}
