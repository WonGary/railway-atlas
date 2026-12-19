import Foundation

/// Advisory only. Keep different passengers, seats, and journey segments editable as separate tickets.
public struct PassportDuplicates {
    public struct Hit: Equatable, Sendable {
        public let id: UUID
        public let reason: String
        public let detail: String
    }
    private struct Key {
        let id: UUID
        let date, train, from, to, time, number, serial: String
        let coach, seat: String
        let owner: PassportPassenger?
        let datedTable: String?, selected: ClosedRange<Int>?
        init(_ r: RailJourney) {
            id = r.id; date = Self.clean(r.date); train = Self.clean(r.train)
            datedTable = r.timetable?.id; selected = r.timetable?.selectedSection
            from = Self.station(r.from); to = Self.station(r.to); time = Self.clean(r.departure)
            serial = PassportTicket.readSerial(r.ticket?.printedSerial ?? "") ?? ""
            number = (PassportTicket.readNumber(r.ticket?.printedNumber ?? "") ?? "").suffix(7).description
            let c = Self.clean(r.ticket?.coach ?? "")
            coach = Int(c).map(String.init) ?? c
            // Uppercase seats and lowercase sleeper-as-seat suffixes have different meanings.
            seat = r.ticket?.place.code ?? ""; owner = r.passengerOwner
        }
        static func clean(_ s: String) -> String {
            s.folding(options: .widthInsensitive, locale: nil).filter { !$0.isWhitespace }.uppercased()
        }
        static func station(_ s: String) -> String {
            let name = clean(s)
            return name.count > 1 && name.hasSuffix("站") ? String(name.dropLast()) : name
        }
        var buckets: [String] {
            var result = ["id:" + id.uuidString]
            if !serial.isEmpty { result.append("serial:" + serial) }
            if !date.isEmpty {
                if !number.isEmpty { result.append("number:" + date + "|" + number) }
                if !train.isEmpty { result.append("train:" + date + "|" + train) }
                if !from.isEmpty && !to.isEmpty { result.append("route:" + date + "|" + from + "|" + to) }
            }
            return result
        }
        func reason(_ b: Key) -> String? {
            if id == b.id { return "记录标识相同" }
            if !serial.isEmpty, serial == b.serial { return "下票号相同" }
            guard !date.isEmpty, date == b.date else { return nil }
            if !number.isEmpty, number == b.number { return "乘车日期和上票号相同" }
            if let selected, let other=b.selected, datedTable == b.datedTable, selected != other { return nil }
            func disagree(_ a: String, _ b: String) -> Bool { !a.isEmpty && !b.isEmpty && a != b }
            if let a = owner, let o = b.owner, a != .unknown, o != .unknown, a != o { return nil }
            guard !disagree(coach,b.coach), !disagree(seat,b.seat),
                  !disagree(train,b.train), !disagree(from,b.from), !disagree(to,b.to),
                  !disagree(time,b.time), !disagree(serial,b.serial), !disagree(number,b.number) else { return nil }
            let endpoints = (!from.isEmpty && from == b.from ? 1 : 0) + (!to.isEmpty && to == b.to ? 1 : 0)
            if !train.isEmpty, train == b.train, endpoints > 0 {
                return endpoints == 2 ? "同日、同车次、同区间" : "同日同车次，已知车站相同"
            }
            if endpoints == 2, !time.isEmpty, time == b.time { return "同日同区间，发车时间相同" }
            return nil
        }
    }
    private struct Indexed { let key: Key; let detail: String }
    private var buckets: [String: [Int]] = [:]
    private var items: [Indexed] = []
    public init() {}
    public mutating func add(_ ride: RailJourney, label: String) {
        let k = Key(ride)
        for b in k.buckets { buckets[b, default: []].append(items.count) }
        items.append(.init(key: k, detail: label))
    }
    public func matches(_ ride: RailJourney, ignoreOwnID: Bool = false, limit: Int = 3) -> [Hit] {
        guard limit > 0 else { return [] }
        let k = Key(ride)
        var visited = Set<Int>(), hits: [Hit] = []
        for b in k.buckets {
            for i in buckets[b] ?? [] where visited.insert(i).inserted {
                let candidate = items[i]
                if ignoreOwnID && candidate.key.id == ride.id { continue }
                if let reason = k.reason(candidate.key) {
                    hits.append(.init(id: candidate.key.id, reason: reason, detail: candidate.detail))
                    if hits.count == limit { return hits }
                }
            }
        }
        return hits
    }
    public static func label(_ r: RailJourney) -> String {
        [r.date, r.train, [r.from, r.to].filter { !$0.isEmpty }.joined(separator: " → "), r.departure]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
    public static func review(_ drafts: [RailJourney], existing: [RailJourney]) -> [UUID: [Hit]] {
        var saved = Self(), pending = Self(), output: [UUID: [Hit]] = [:]
        for r in existing { saved.add(r, label: "护照 · " + label(r)) }
        for (i,r) in drafts.enumerated() {
            let hits = saved.matches(r) + pending.matches(r)
            if !hits.isEmpty { output[r.id] = hits }
            pending.add(r, label: "本批第 \(i + 1) 条 · " + label(r))
        }
        return output
    }
}
