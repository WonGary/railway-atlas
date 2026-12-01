import Foundation

public enum PassportEvidenceSource: String, CaseIterable, Sendable {
    case points = "12306 积分明细"
    case umetrip = "航旅纵横铁路行程"
}

/// Reads only the fields visible in a passenger's own document. No account, network or timetable lookup.
public enum PassportEvidence {
    public struct Extraction: Sendable {
        public var rides: [RailJourney] = []
        public var skipped = 0
    }

    public struct Match: Sendable {
        public var drafts: [RailJourney]
        public var options: [UUID: [String]] = [:]
        public var filled = 0
        public var ticketFilled = 0
        public var unmatched = 0
    }

    private static var dateRE: Regex<(Substring, Substring, Substring, Substring)> { #/([12][0-9]{3})[-年/.]([0-9]{1,2})[-月/.]([0-9]{1,2})日?(?![0-9])/# }
    private static var trainRE: Regex<(Substring, Substring)> { #/(?i)(?:^|[^A-Z0-9])([GDCZTKYSLNVX][ ]?[0-9]{1,5}(?:/[0-9]{1,5})?)(?![A-Z0-9])/# }
    private static var trainOnly: Regex<Substring> { #/^[GDCZTKYSLNVX]?[0-9]{1,5}(?:/[0-9]{1,5})?$/# }
    private static var stationOnly: Regex<Substring> { #/^[\p{Han}A-Za-z·・（）()]{1,32}$/# }
    private static var clockRE: Regex<(Substring, Substring, Substring)> { #/([0-2]?[0-9])[:：]([0-5][0-9])(?![0-9])/# }
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func normalizedDate(_ s: String) -> String? {
        guard let d = s.firstMatch(of: dateRE), let m = Int(d.2), let day = Int(d.3) else { return nil }
        let date = String(format: "%@-%02d-%02d", String(d.1), m, day)
        return RailCivilDate.valid(date) ? date : nil
    }
    static func serviceDate(_ s: String) -> String? {
        guard s.wholeMatch(of: dateRE) != nil else { return nil }
        return normalizedDate(s)
    }
    private static func station(_ s: String) -> String {
        let name = trim(s)
        guard name.wholeMatch(of: stationOnly) != nil,
              !["车次", "发站", "到站", "出发站", "到达站", "乘车人", "未提供", "未知"].contains(name),
              !name.contains("积分"), !name.contains("机场航站楼") else { return "" }
        return name.hasSuffix("站") && name.count > 1 ? String(name.dropLast()) : name
    }
    private static func route(_ s: String) -> (String, String)? {
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "→至—–－-"))
        guard parts.count == 2 else { return nil }
        let a = station(parts[0]), b = station(parts[1])
        return a.isEmpty || b.isEmpty || a == b ? nil : (a, b)
    }
    private static func train(_ value: String) -> String {
        let normalized = trim(value).uppercased().replacingOccurrences(of: " ", with: "")
        let token = normalized.hasSuffix("次") ? String(normalized.dropLast()) : normalized
        return token.wholeMatch(of: trainOnly) != nil ? token : ""
    }
    private static func clock(_ value: String) -> String {
        guard let t = value.firstMatch(of: clockRE), let h = Int(t.1), h < 24 else { return "" }
        return String(format: "%02d:%@", h, String(t.2))
    }
    private static let dateLabels = ["乘车日期", "开车日期", "出发日期", "乘车时间"]
    private static let originLabels = ["出发车站", "出发站", "出发地", "发车站", "始发站", "上车站", "发站"]
    private static let destLabels = ["到达车站", "到达站", "到达地", "下车站", "终到站", "到站"]
    private static let accountDates = ["入账", "到账", "交易日期", "交易时间", "有效期", "到期", "积分日期", "积分时间", "记账"]
    private static func containsAny(_ line: String, _ items: [String]) -> Bool { items.contains(where: line.contains) }
    private static func excluded(_ s: String) -> Bool {
        let remainder = s.replacingOccurrences(of: "积分兑换车票", with: "兑换车票")
        return containsAny(remainder, ["非乘车积分", "积分过期", "过期作废", "积分作废", "积分兑换", "活动赠送", "积分转赠", "航班号", "登机口", "起飞机场"])
    }

    /// Tabular clipboard data uses header names, not column positions. Extra columns (e.g. ID and ticket number) are discarded.
    private static func table(_ text: String, source: PassportEvidenceSource) -> Extraction? {
        let first = text.prefix(while: { !$0.isNewline })
        let ledger = first.contains("积分项目") || first.contains("乘车人归属") || first.contains("归属标记")
        guard ledger || first.contains("车次") || first.contains("train") else { return nil }
        let sep: Character = first.contains("\t") ? "\t" : ","
        guard first.contains(sep) else { return nil }
        guard let rows = try? JourneyImport.csvRows(text,delimiter:sep), let firstRow = rows.first else { return Extraction(skipped:1) }
        let header = firstRow.map(trim)
        guard header.contains(where: { ["车次", "列车车次", "train"].contains($0) }),
              header.contains(where: { (dateLabels + ["日期","date"]).contains($0) }),
              header.contains(where: { (originLabels + ["区间","乘车区间","from"]).contains($0) }) else { return ledger ? Extraction(skipped:max(1,rows.count-1)) : nil }
        guard !header.contains(""), Set(header).count == header.count,
              rows.dropFirst().allSatisfy({ $0.count == header.count }) else { return Extraction(skipped:max(1,rows.count - 1)) }
        var result = Extraction()
        func column(_ row: [String], _ names: [String]) -> String {
            for name in names {
                if let i = header.firstIndex(of: name), row.indices.contains(i) { return row[i] }
            }
            return ""
        }
        for values in rows.dropFirst() {
            let row = values.map(trim)
            let project = column(row,["积分项目"])
            guard JourneyImport.eligible(Dictionary(uniqueKeysWithValues:zip(header,row))),
                  ["兑换车票","车票兑换","积分兑换车票"].contains(project) || !excluded(project),
                  !header.contains("航班号") else { result.skipped += 1; continue }
            let day = column(row, dateLabels + ["date"] + (header.contains(where: { containsAny($0, accountDates) }) ? [] : ["日期"]))
            let number = train(column(row, ["车次", "列车车次", "train"]))
            let pair = route(column(row, ["乘车区间", "区间"]))
            let a = station(column(row, originLabels + ["from"])), b = station(column(row, destLabels + ["to"]))
            guard let date = normalizedDate(day), !number.isEmpty else { result.skipped += 1; continue }
            var ride = RailJourney(date: date, train: number, from: a.isEmpty ? pair?.0 ?? "" : a,
                to: b.isEmpty ? pair?.1 ?? "" : b, departure: clock(column(row, ["开车时间", "发车时间", "开点", "departure"])),
                source: source.rawValue)
            ride.ticket = PassportTicket.fromColumns(points: source == .points || header.contains("乘车人归属") || header.contains("乘车人")) { column(row,$0) }
            ride.note = [column(row,["核对说明"]),column(row,["人工备注","备注","note"])].filter { !$0.isEmpty }.joined(separator:"；")
            if ride.validationMessage == nil { result.rides.append(ride) } else { result.skipped += 1 }
        }
        return result
    }

    public static func extract(_ raw: String, source: PassportEvidenceSource) -> Extraction {
        guard raw.utf8.count <= 2_000_000 else { return Extraction(skipped: 1) }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of:"\u{feff}",with:"")
        if let result = table(text, source: source) { return result }
        let lines = text.components(separatedBy: .newlines)
            .map(trim).filter { !$0.isEmpty }
        var result = Extraction(), block: [String] = []
        let labelledDate = #/(?:乘车日期|开车日期|出发日期|乘车时间)\s*[:：]?\s*([12][0-9]{3}[-年/.][0-9]{1,2}[-月/.][0-9]{1,2}日?)/#
        let labelledTrain = #/(?i)(?:列车车次|车次)\s*[:：]?\s*([GDCZTKYSLNVX]?\s?[0-9]{1,5}(?:/[0-9]{1,5})?)(?![A-Z0-9])/#
        let labelledStart = #/(?:出发车站|出发站|出发地|发车站|始发站|上车站|发站)\s*[:：]?\s*([\p{Han}A-Za-z·・]{1,32}?)(?=\s|[,，;；]|到达站|到站|$)/#
        let labelledEnd = #/(?:到达车站|到达站|到达地|下车站|终到站|到站)\s*[:：]?\s*([\p{Han}A-Za-z·・]{1,32})(?=\s|[,，;；]|$)/#
        let pairRE = #/([\p{Han}A-Za-z·・]{1,32})\s*(?:→|->|—|–|－|-|\s至\s|至)\s*([\p{Han}A-Za-z·・]{1,32})/#
        let depRE = #/(?:发车时间|开车时间|出发时间|开点)\s*[:：]?\s*([0-2]?[0-9][:：][0-5][0-9])/#
        func emit() {
            guard !block.isEmpty else { return }
            defer { block.removeAll(keepingCapacity: true) }
            let s = block.joined(separator: " ")
            let tripDay = s.firstMatch(of: labelledDate).flatMap { normalizedDate(String($0.1)) }
            let bareDates = s.matches(of: dateRE)
            let day = tripDay ?? (bareDates.count == 1 && !containsAny(s, accountDates) ? normalizedDate(s) : nil)
            let numbers = Set(s.matches(of: trainRE).map { train(String($0.1)) })
            let number = s.firstMatch(of: labelledTrain).map { train(String($0.1)) } ?? numbers.first ?? ""
            let pairs = Set(s.matches(of: pairRE).map { "\(station(String($0.1)))→\(station(String($0.2)))" })
            guard !excluded(s), let day, !number.isEmpty, numbers.count <= 1, pairs.count <= 1 else { result.skipped += 1; return }
            let pair = pairs.first.flatMap(route)
            let a = s.firstMatch(of: labelledStart).map { station(String($0.1)) } ?? pair?.0 ?? ""
            let b = s.firstMatch(of: labelledEnd).map { station(String($0.1)) } ?? pair?.1 ?? ""
            let dep = s.firstMatch(of: depRE).map { clock(String($0.1)) } ?? ""
            var ride = RailJourney(date: day, train: number, from: a, to: b, departure: dep, source: source.rawValue)
            if source == .points {
                ride.setPassenger(.unknown)
                if let project = ["积分兑换车票","兑换车票","车票兑换"].first(where: s.contains) { ride.ticket?.pointsProject = project }
            }
            if ride.validationMessage == nil { result.rides.append(ride) } else { result.skipped += 1 }
        }
        // Bound every record at its next service date. A ledger timestamp is never a service-date boundary.
        var hasDay = false, expectsDay = false, expectsAccountDate = false, rejectBlock = false
        for line in lines {
            let label = containsAny(line, dateLabels)
            let hasDate = line.firstMatch(of: dateRE) != nil
            let isAccount = containsAny(line, accountDates)
            let accountContinuation = expectsAccountDate && hasDate && !label
            let begins = !expectsDay && (label || (hasDate && !isAccount && !accountContinuation))
            if begins && hasDay {
                if rejectBlock { block.removeAll(); result.skipped += 1 } else { emit() }
                hasDay = false; rejectBlock = false
            }
            if excluded(line) { rejectBlock = true }
            if begins || (expectsDay && hasDate) { hasDay = true }
            expectsDay = label && !hasDate
            expectsAccountDate = isAccount && !hasDate
            if block.count >= 100 { block.removeAll(); rejectBlock = true }
            block.append(line)
            if result.rides.count >= 10_000 { break }
        }
        if rejectBlock { result.skipped += 1 } else { emit() }
        return result
    }

    private struct Key: Hashable {
        let date, train, origin: String
        init(_ r: RailJourney) {
            date = r.date; train = r.train.uppercased().replacingOccurrences(of: " ", with: "")
            origin = station(r.from)
        }
    }
    private struct RouteKey: Hashable {
        let service: Key, destination: String
        init(_ row: RailJourney) { service = Key(row); destination = station(row.to) }
    }
    /// Reconcile ownership separately from seats, status, and mileage. Requires a
    /// single row on both sides; no name, seat or fare is written into another trip.
    public static func ownershipUpdates(book: [RailJourney], evidence: [RailJourney]) -> [RailJourney] {
        let prior = Dictionary(grouping: book, by: RouteKey.init)
        let incoming = Dictionary(grouping: evidence, by: RouteKey.init)
        return book.compactMap { existing in
            let k = RouteKey(existing)
            guard !k.destination.isEmpty, !k.service.train.isEmpty, prior[k]?.count == 1,
                  let rows = incoming[k], rows.count == 1, let row = rows.first,
                  let owner = row.ticket?.passengerOwner, owner != .unknown,
                  existing.passengerOwner == .unknown || (existing.passengerOwner == nil && existing.source == PassportEvidenceSource.points.rawValue),
                  existing.departure.isEmpty || row.departure.isEmpty || existing.departure == row.departure else { return nil }
            let a = existing.ticket, b = row.ticket
            if existing.isPointsRedemption && !row.isPointsRedemption { return nil }
            if let a, let b {
                if !a.coach.isEmpty && !b.coach.isEmpty && a.coach != b.coach && (Int(a.coach) == nil || Int(a.coach) != Int(b.coach)) { return nil }
                if !a.seat.isEmpty && !b.seat.isEmpty && (a.place.label != b.place.label || a.place.kind != b.place.kind) { return nil }
            }
            var r = existing; r.setPassenger(owner); return r
        }
    }
    /// Existing passport rows are updated by stable ID only. Multiple entries with
    /// the same route, even if some seats look alike, require manual review.
    public static func ticketUpdates(book: [RailJourney], evidence: [RailJourney]) -> [RailJourney] {
        let old = Dictionary(grouping:book,by:RouteKey.init)
        let new = Dictionary(grouping:unique(evidence.filter(\.allowsPersonalFootprint)),by:RouteKey.init)
        return book.compactMap { original in
            let k = RouteKey(original)
            guard original.allowsPersonalFootprint, !k.destination.isEmpty, !k.service.train.isEmpty, old[k]?.count == 1,
                  let rows = new[k], rows.count == 1, let row = rows.first, let incoming = row.ticket,
                  original.departure.isEmpty || row.departure.isEmpty || original.departure == row.departure else { return nil }
            var t = original.ticket ?? PassportTicket()
            guard t.fillBlanks(from:incoming) else { return nil }
            var updated = original; updated.ticket = t
            return updated
        }
    }
    public static func unique(_ items: [RailJourney]) -> [RailJourney] {
        struct Identity: Hashable { let route, source, note: String; let ticket: PassportTicket? }
        var seen = Set<Identity>()
        return items.filter { seen.insert(Identity(route:$0.duplicateKey,source:$0.source,note:$0.note,ticket:$0.ticket)).inserted }
    }

    /// A suggestion needs an exact service date, train and boarding station in both sources.
    /// Multiple ticket owners, conflicting destinations or inconsistent times require a human choice.
    public static func reconcile(book: [RailJourney], evidence: [RailJourney]) -> Match {
        var result = Match(drafts: book)
        let byKey = Dictionary(grouping: book, by: Key.init)
        var candidates: [UUID: [String: Set<String>]] = [:], shared = Set<UUID>()
        var details: [UUID:[RailJourney]] = [:]
        for row in unique(evidence) where row.validationMessage == nil && !row.train.isEmpty {
            guard row.allowsPersonalFootprint else { result.unmatched += 1; continue }
            let dest = station(row.to)
            guard !dest.isEmpty else { result.unmatched += 1; continue }
            let compatible = (byKey[Key(row)] ?? []).filter {
                $0.allowsPersonalFootprint && ($0.departure.isEmpty || row.departure.isEmpty || $0.departure == row.departure)
                && ($0.to.isEmpty || station($0.to) == dest)
            }
            if compatible.isEmpty { result.unmatched += 1 }
            for ticket in compatible {
                details[ticket.id,default:[]].append(row)
                if ticket.to.isEmpty { candidates[ticket.id, default: [:]][dest, default: []].insert(row.source) }
                if compatible.count != 1 { shared.insert(ticket.id) }
            }
        }
        for i in result.drafts.indices {
            let id = result.drafts[i].id
            if let rows = details[id], rows.count == 1, !shared.contains(id), let t = rows[0].ticket {
                var copy = result.drafts[i].ticket ?? PassportTicket()
                if copy.fillBlanks(from:t) { result.drafts[i].ticket = copy; result.ticketFilled += 1 }
            }
            guard let choices = candidates[id], !choices.isEmpty else { continue }
            if choices.count == 1, !shared.contains(id), let (dest, sources) = choices.first {
                result.drafts[i].to = dest
                result.drafts[i].note += "；到站依据：" + sources.sorted().joined(separator: "、")
                result.filled += 1
            } else { result.options[id] = choices.keys.sorted() }
        }
        return result
    }
}
