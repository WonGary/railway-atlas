import Foundation

// Compare only the explicitly labelled passenger field. Neither name leaves this
// call; callers retain only mine/other/unknown. Never match on account holder.
enum PassportPointsPassenger {
    static let fields = ["乘车人", "乘车人姓名", "乘客姓名", "旅客姓名"]

    private static func key(_ value: String) -> String? {
        let key = value.precomposedStringWithCompatibilityMapping
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard (2...100).contains(key.count),
              key.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 2,
              key.wholeMatch(of: #/^[\p{L}\p{M}]+(?:[ ·.'’-][\p{L}\p{M}]+)*$/#) != nil,
              !["本人","非本人","待核对","受让人","乘车人","旅客","乘客","未填写","无姓名","name","passenger","unknown","null","undefined","none","na"].contains(key),
              !["某","隐藏","脱敏","不详","未显示","未提供","未知","暂无","匿名"].contains(where: key.contains),
              !key.allSatisfy({ $0 == "x" }),
              !(key.contains("x") && key.firstMatch(of: #/\p{Han}/#) != nil)
        else { return nil }
        return key
    }

    static func compare(_ values: [String], with personal: String) -> PassportPassenger {
        guard let own = key(personal), !values.isEmpty else { return .unknown }
        let keys = values.compactMap(key)
        guard keys.count == values.count, let passenger = keys.first, keys.allSatisfy({ $0 == passenger })
        else { return .unknown }
        return passenger == own ? .mine : .other
    }

    // Only bind a name in a single pasted ticket. OCR, a new date, a second
    // passenger, or an unmarked boundary can put the next ticket's name above its date.
    static func singleCard(_ lines: [String], personal: String) -> PassportPassenger {
        guard !personal.isEmpty, lines.count <= 100 else { return .unknown }
        let cells = lines.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: "\t;；|，,")) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let passengerLabel = #/^(?:乘车人(?:姓名)?|乘客姓名|旅客姓名)\s*[:：]\s*(.*)$/#
        let serviceDay = #/(?:乘车日期|开车日期|出发日期|乘车时间)\s*[:：]?\s*[12][0-9]{3}[-年/.][0-9]{1,2}[-月/.][0-9]{1,2}/#
        let serviceTrain = #/(?i)(?:列车车次|车次)\s*[:：]?\s*[GDCZTKYSLN]?\s?[0-9]{1,5}(?:/[0-9]{1,5})?(?![A-Z0-9])/#
        guard cells.reduce(0, { $0 + $1.matches(of: serviceDay).count }) == 1,
              cells.reduce(0, { $0 + $1.matches(of: serviceTrain).count }) == 1 else { return .unknown }
        // Count *all* passenger labels even if one occurs mid-cell and cannot be read.
        let marker = #/(?:乘车人(?:姓名)?|乘客姓名|旅客姓名)\s*[:：]/#
        guard cells.reduce(0, { $0 + $1.matches(of: marker).count }) == 1 else { return .unknown }
        let labelled = cells.compactMap { $0.wholeMatch(of: passengerLabel).map { String($0.1) } }
        return compare(labelled, with: personal)
    }
}
