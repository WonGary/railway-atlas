import Foundation
import CryptoKit

/// Dates in archives are civil dates, never dates in the device's time zone.
public enum RailCivilDate {
    public static func addingDays(_ days: Int, to value: String) -> String? {
        guard valid(value) else { return nil }
        let formatter = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value),
              let next = calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        return formatter.string(from: next)
    }
    public static func valid(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1800...2200).contains(parts[0]) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: c) else { return false }
        let roundtrip = calendar.dateComponents([.year, .month, .day], from: date)
        return roundtrip.year == parts[0] && roundtrip.month == parts[1] && roundtrip.day == parts[2]
    }

    public static func minute(_ value: String) -> Int? {
        guard value.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let p = value.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0...23).contains(p[0]), (0...59).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }

    public static func validHistorical(_ value: String) -> Bool {
        if valid(value) { return true }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard (1800...2200).contains(parts.first ?? 0) else { return false }
        if parts.count == 1 { return value.count == 4 }
        guard parts.count == 2, value.count == 7, (1...12).contains(parts[1]) else { return false }
        return true
    }
}

public struct RailEvidence: Codable, Equatable, Sendable {
    public var title: String
    public var url: String
    public var retrievedOn: String
    public var note: String

    public init(title: String, url: String, retrievedOn: String, note: String = "") {
        self.title = title; self.url = url; self.retrievedOn = retrievedOn; self.note = note
    }

    private enum CodingKeys: String, CodingKey { case title, url, retrievedOn, note }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey:.title)
        url = try c.decodeIfPresent(String.self, forKey:.url) ?? ""
        retrievedOn = try c.decodeIfPresent(String.self, forKey:.retrievedOn) ?? ""
        note = try c.decodeIfPresent(String.self, forKey:.note) ?? ""
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey:.title); try c.encode(note, forKey:.note)
        if !url.isEmpty { try c.encode(url, forKey:.url) }
        if !retrievedOn.isEmpty { try c.encode(retrievedOn, forKey:.retrievedOn) }
    }
    public func validate(allowMissingCitation: Bool = false) throws {
        let u = URL(string:url)
        guard !title.isEmpty, title.count <= 300, note.count <= 4000,
              (allowMissingCitation && url.isEmpty) || (["https","http"].contains(u?.scheme ?? "") && u?.host?.isEmpty == false && url.count <= 2048),
              (allowMissingCitation && retrievedOn.isEmpty) || RailCivilDate.valid(retrievedOn) else {
            throw DataError.invalid("来源的名称、网址或查阅日期无效")
        }
    }
}

public enum RailStationCall {
    /// National railway timetables can pad a later visit between two Chinese characters.
    /// Keep the source spelling on the call. Only geographic comparisons use this key.
    public static func key(_ name: String) -> String {
        guard name.unicodeScalars.contains(where: CharacterSet.whitespaces.contains) else { return name }
        return name.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"(?<=\p{Han})[\p{Zs}\t]+(?=\p{Han})"#, with: "", options: .regularExpression)
    }

    public static func ranges(in names: [String], from: String, to: String) -> [ClosedRange<Int>] {
        let keys = names.map(key)
        func visits(_ name: String) -> [Int] {
            let k = key(name)
            let all = keys.indices.filter { keys[$0] == k }
            // A caller can also supply the source's explicit marker for a later visit.
            if k != name {
                let marked = all.filter { names[$0] == name }
                if !marked.isEmpty { return marked }
            }
            return all
        }
        let ends = visits(to)
        return visits(from).flatMap { a in ends.filter { $0 > a }.map { a...$0 } }
    }

    /// The subsequence has exactly one embedding when its earliest and latest matches coincide.
    static func alignment(_ calls: [String], in route: [String]) -> [Int]? {
        let keys = route.map(key), wanted = calls.map(key)
        var left = [Int](), i = 0
        for name in wanted {
            while i < keys.count && keys[i] != name { i += 1 }
            guard i < keys.count else { return nil }
            left.append(i); i += 1
        }
        i = keys.count
        for j in wanted.indices.reversed() {
            repeat { i -= 1 } while i >= 0 && keys[i] != wanted[j]
            guard i == left[j] else { return nil }
        }
        return left
    }
}

public struct RailTimetable: Codable, Equatable, Identifiable, Sendable {
    public struct Stop: Codable, Equatable, Sendable {
        public var station: String
        /// Minutes since 00:00 on serviceDate. Day two 01:20 is 1520.
        public var arrival: Int?
        public var departure: Int?
        /// WGS84 station coordinate when supplied by a dated feed.
        public var coordinate: Coordinate?
        public init(_ station: String, arrival: Int?, departure: Int?, coordinate: Coordinate? = nil) {
            self.station = station; self.arrival = arrival; self.departure = departure; self.coordinate = coordinate
        }
        public var stationKey: String { RailStationCall.key(station) }
        public func sameCall(as other: Self) -> Bool {
            stationKey == other.stationKey && arrival == other.arrival && departure == other.departure
        }
    }

    public var id: String
    public var train: String
    public var serviceDate: String
    public var timeZone: String
    public var source: RailEvidence
    public var stops: [Stop]
    public var routing: LuluRoutePlan? = nil
    public var routingIssue: String? = nil
    /// On a passport entry this is the passenger's selection in the original, full timetable.
    public var selectedSection: ClosedRange<Int>? = nil

    public init(id: String, train: String, serviceDate: String, timeZone: String = "Asia/Shanghai",
                source: RailEvidence, stops: [Stop]) {
        self.id = id; self.train = train; self.serviceDate = serviceDate
        self.timeZone = timeZone; self.source = source; self.stops = stops
    }
    private enum CodingKeys: String, CodingKey { case id, train, serviceDate, timeZone, source, stops, routing, routingIssue, selectedSection }
    private enum WebLibraryKeys: String, CodingKey { case validFrom, validThrough }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        id = try c.decode(String.self,forKey:.id); train = try c.decode(String.self,forKey:.train)
        serviceDate = try c.decode(String.self,forKey:.serviceDate); source = try c.decode(RailEvidence.self,forKey:.source)
        if c.contains(.timeZone) { timeZone = try c.decode(String.self,forKey:.timeZone) }
        else {
            // r23 Web/library.js spread the Chinese Lulu service and omitted its implicit zone.
            let fields = try decoder.container(keyedBy:WebLibraryKeys.self)
            let ids = id.split(separator:":")
            guard ids.count == 3, ids[0] == "library", Int(ids[1]) != nil, ids[2] == serviceDate,
                  source.title.hasPrefix("本机时刻库 · "), let a = try fields.decodeIfPresent(String.self,forKey:.validFrom),
                  let b = try fields.decodeIfPresent(String.self,forKey:.validThrough),
                  RailCivilDate.valid(a), RailCivilDate.valid(b), a <= serviceDate, serviceDate <= b else {
                throw DataError.invalid("时刻表缺少时区，无法确定这些时刻属于哪个时区")
            }
            timeZone = "Asia/Shanghai"
        }
        stops = try c.decode([Stop].self,forKey:.stops); routing = try c.decodeIfPresent(LuluRoutePlan.self,forKey:.routing)
        routingIssue = try c.decodeIfPresent(String.self,forKey:.routingIssue)
        selectedSection = try c.decodeIfPresent(ClosedRange<Int>.self,forKey:.selectedSection)
    }

    public var start: Int { stops.first?.departure ?? 0 }
    public var end: Int { stops.last?.arrival ?? start }
    public func stopLabel(at i: Int, withTime: Bool = false) -> String {
        let stop = stops[i], name = stop.stationKey
        let visits = stops.indices.filter { stops[$0].stationKey == name }
        guard visits.count > 1, let n = visits.firstIndex(of: i) else { return name }
        let label = "\(name)（第 \(n + 1) 次）"
        guard withTime else { return label }
        let times = [(stop.arrival, "到"), (stop.departure, "开")].compactMap { minute, role in
            minute.map { DatedTrainQuery.clock($0) + role }
        }
        return label + " " + times.joined(separator: " / ")
    }

    public func passengerRange(for ride: RailJourney) -> ClosedRange<Int>? {
        let from = RailStationCall.key(ride.from), to = RailStationCall.key(ride.to)
        func matches(_ r: ClosedRange<Int>) -> Bool {
            guard stops.indices.contains(r.lowerBound), stops.indices.contains(r.upperBound), r.lowerBound < r.upperBound,
                  stops[r.lowerBound].stationKey == from, stops[r.upperBound].stationKey == to,
                  let d = stops[r.lowerBound].departure, stops[r.upperBound].arrival != nil,
                  ride.departure.isEmpty || RailCivilDate.minute(ride.departure) == d % 1440 else { return false }
            return RailCivilDate.addingDays(d / 1440, to: serviceDate) == ride.date
        }
        if let selectedSection, matches(selectedSection) { return selectedSection }
        let ranges = RailStationCall.ranges(in: stops.map(\.station), from: ride.from, to: ride.to).filter(matches)
        return ranges.count == 1 ? ranges[0] : nil
    }
    public var hasCompleteDwellTimes: Bool {
        stops.dropFirst().dropLast().allSatisfy { $0.arrival != nil && $0.departure != nil }
    }

    public func validate(allowMissingCitation: Bool = false) throws {
        try source.validate(allowMissingCitation:allowMissingCitation)
        try routing?.validate(for: self)
        if let r = selectedSection, !(r.lowerBound >= 0 && r.lowerBound < r.upperBound && r.upperBound < stops.count) {
            throw DataError.invalid("所选区间的站序超出时刻表")
        }
        guard !id.isEmpty, id.count <= 200, !train.isEmpty, train.count <= 40,
              RailCivilDate.valid(serviceDate), TimeZone(identifier: timeZone) != nil,
              (2...250).contains(stops.count), stops.first?.departure != nil,
              stops.last?.arrival != nil, (0..<1440).contains(start), end > start else {
            throw DataError.invalid("车次、始发日期、时区或首末站时刻无效")
        }
        var previous = -1
        for (i, stop) in stops.enumerated() {
            guard !stop.station.isEmpty, stop.station.count <= 80,
                  stop.arrival != nil || stop.departure != nil else {
                throw DataError.invalid("第 \(i + 1) 站缺少站名或时刻")
            }
            for time in [stop.arrival, stop.departure].compactMap({ $0 }) {
                guard time >= previous, (0...14 * 1440).contains(time) else {
                    throw DataError.invalid("时刻倒退或超限；跨日请使用从始发日零点累计的分钟数")
                }
                previous = time
            }
            if i > 0, let depart = stops[i - 1].departure, let arrive = stop.arrival, arrive <= depart {
                throw DataError.invalid("相邻车站的运行时间必须大于零")
            }
        }
    }

    public struct Position: Equatable, Sendable {
        public enum Phase: String, Sendable { case waiting, dwelling, running, arrived, unknown }
        public let phase: Phase
        public let from: Int
        public let to: Int
        public let fraction: Double
        /// This is station-order space, never a geographical or live position.
        public var stationPosition: Double { Double(from) + Double(to - from) * fraction }
    }

    public func playbackPosition(at seconds: Double, waits: [Int:NightRide]) -> Position {
        let value = position(at:seconds)
        guard value.phase == .running, let wait = waits[value.from] else { return value }
        return .init(phase:.running,from:value.from,to:value.to,fraction:wait.progress(seconds))
    }

    public func position(at seconds: Double) -> Position {
        guard stops.count >= 2, seconds.isFinite else { return .init(phase: .unknown, from: 0, to: 0, fraction: 0) }
        if seconds < Double(start * 60) { return .init(phase: .waiting, from: 0, to: 0, fraction: 0) }
        if seconds >= Double(end * 60) {
            return .init(phase: .arrived, from: stops.count - 1, to: stops.count - 1, fraction: 0)
        }
        for i in stops.indices {
            if let arrival = stops[i].arrival, let departure = stops[i].departure,
               seconds >= Double(arrival * 60), seconds < Double(departure * 60) {
                return .init(phase: .dwelling, from: i, to: i, fraction: 0)
            }
            if i + 1 < stops.count, let departure = stops[i].departure, let arrival = stops[i + 1].arrival,
               arrival > departure, seconds >= Double(departure * 60), seconds < Double(arrival * 60) {
                let fraction = (seconds - Double(departure * 60)) / Double((arrival - departure) * 60)
                return .init(phase: .running, from: i, to: i + 1, fraction: fraction)
            }
        }
        // Incomplete published tables must not silently invent dwell times.
        let index = stops.indices.last { Double((stops[$0].arrival ?? stops[$0].departure ?? 0) * 60) <= seconds } ?? 0
        return .init(phase: .unknown, from: index, to: index, fraction: 0)
    }

    public static func clock(_ seconds: Double, includeSeconds: Bool = true) -> String {
        guard seconds.isFinite else { return "—" }
        let t = Int(max(0, min(14 * 86400, seconds)))
        let day = t / 86400
        let time = includeSeconds
            ? String(format: "%02d:%02d:%02d", (t / 3600) % 24, (t / 60) % 60, t % 60)
            : String(format: "%02d:%02d", (t / 3600) % 24, (t / 60) % 60)
        return day == 0 ? time : "D+\(day) \(time)"
    }
}

public struct RailTimetableArchive: Codable, Sendable {
    public var version: Int = 1
    public var timetables: [RailTimetable]
    public init(timetables: [RailTimetable]) { self.timetables = timetables }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 5_000_000 else { throw DataError.invalid("时刻包超过 5 MB") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.version == 1, (1...100).contains(value.timetables.count),
              Set(value.timetables.map(\.id)).count == value.timetables.count else {
            throw DataError.invalid("时刻包版本或车次标识无效")
        }
        try value.timetables.forEach { try $0.validate() }
        return value
    }
}

public struct RailJourney: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, CaseIterable, Sendable {
        case needsReview, travelled, cancelled
        public var title: String {
            switch self { case .needsReview: "待核对"; case .travelled: "已乘坐"; case .cancelled: "未乘坐" }
        }
    }
    public var id: UUID
    // Keep the exact r23 spelling in portable backups. Native route preferences use the stable UUID.
    public internal(set) var legacyWebID: String? = nil
    static func legacyUUID(_ raw: String) -> UUID? {
        guard (15...46).contains(raw.utf8.count),
              raw.range(of:#"^[0-9]{13}-[0-9a-z]{1,32}$"#, options:.regularExpression)?.upperBound == raw.endIndex else { return nil }
        var b = Array(SHA256.hash(data:Data(("railway-atlas:r23:journey:" + raw).utf8)).prefix(16))
        b[6] = (b[6] & 15) | 0x80; b[8] = (b[8] & 63) | 0x80
        return UUID(uuid:(b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }
    var portableID: String {
        if let raw = legacyWebID, Self.legacyUUID(raw) == id { return raw }
        return id.uuidString
    }
    private enum CodingKeys: String, CodingKey { case id,date,train,from,to,departure,status,source,note,ticket,manualRouteChoices,timetable }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        let raw = try c.decode(String.self,forKey:.id)
        if let uuid = UUID(uuidString:raw) { id = uuid }
        else if let uuid = Self.legacyUUID(raw) { id = uuid; legacyWebID = raw }
        else { throw DataError.invalid("行程标识格式无效") }
        date = try c.decode(String.self,forKey:.date); train = try c.decode(String.self,forKey:.train)
        from = try c.decode(String.self,forKey:.from); to = try c.decode(String.self,forKey:.to)
        departure = try c.decode(String.self,forKey:.departure); status = try c.decode(Status.self,forKey:.status)
        source = try c.decode(String.self,forKey:.source); note = try c.decode(String.self,forKey:.note)
        ticket = try c.decodeIfPresent(PassportTicket.self,forKey:.ticket)
        manualRouteChoices = try c.decodeIfPresent([String:String].self,forKey:.manualRouteChoices)
        timetable = try c.decodeIfPresent(RailTimetable.self,forKey:.timetable)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy:CodingKeys.self)
        try c.encode(portableID,forKey:.id); try c.encode(date,forKey:.date); try c.encode(train,forKey:.train)
        try c.encode(from,forKey:.from); try c.encode(to,forKey:.to); try c.encode(departure,forKey:.departure)
        try c.encode(status,forKey:.status); try c.encode(source,forKey:.source); try c.encode(note,forKey:.note)
        try c.encodeIfPresent(ticket,forKey:.ticket); try c.encodeIfPresent(manualRouteChoices,forKey:.manualRouteChoices)
        try c.encodeIfPresent(timetable,forKey:.timetable)
    }
    public var date: String
    public var train: String
    public var from: String
    public var to: String
    public var departure: String
    public var status: Status
    public var source: String
    public var note: String
    public var ticket: PassportTicket? = nil
    /// Relative section keys only; the current journey UUID is attached on restore.
    public var manualRouteChoices: [String: String]? = nil
    /// Preserve the selected dated service and its routing when the library updates.
    public var timetable: RailTimetable? = nil

    public init(id: UUID = UUID(), date: String = "", train: String = "", from: String = "", to: String = "",
                departure: String = "", status: Status = .needsReview, source: String = "手动录入",
                note: String = "", timetable: RailTimetable? = nil) {
        self.id = id; self.date = date; self.train = train; self.from = from; self.to = to
        self.departure = departure; self.status = status; self.source = source; self.note = note
        self.timetable = timetable
    }

    public var validationMessage: String? {
        if let choices = manualRouteChoices,
           choices.count > 256 || !choices.allSatisfy({ Self.validRouteChoice($0.key, $0.value) }) {
            return "手选径路的数量或格式不正确"
        }
        if !RailCivilDate.valid(date) { return "日期须为有效的 YYYY-MM-DD；不知道的年份请先核对" }
        if from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请补全出发站和到达站" }
        if RailStationCall.key(from) == RailStationCall.key(to) {
            guard let t = timetable, !LuluRouteDatabase.trainNames(train).isDisjoint(with: LuluRouteDatabase.trainNames(t.train)),
                  let r = t.passengerRange(for: self), let end = t.stops[r.upperBound].arrival,
                  let start = t.stops[r.lowerBound].departure, end > start else {
                return "首末站相同，请在该次列车的时刻表中选择上车和下车的两次停靠"
            }
        }
        if !departure.isEmpty && RailCivilDate.minute(departure) == nil { return "发车时间须为 24 小时制 HH:mm，或留空" }
        if from.count > 80 || to.count > 80 || train.count > 40 || source.count > 120 || note.count > 2000 || ticket?.valid == false {
            return "记录文字过长"
        }
        return nil
    }

    /// Conservative candidate matching. Unknown times are not merged with known
    /// times; repeated journeys with no identifying time remain reviewable.
    public var duplicateKey: String {
        var parts = [date, train.uppercased(), RailStationCall.key(from), RailStationCall.key(to), departure].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        }
        if let t=timetable, let r=t.selectedSection,
           RailStationCall.ranges(in:t.stops.map(\.station),from:from,to:to).count > 1 {
            parts.append("\(r.lowerBound)-\(r.upperBound)")
        }
        return parts.joined(separator: "\u{1f}")
    }

    public static func validRouteChoice(_ suffix: String, _ value: String) -> Bool {
        let parts = suffix.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count >= 2 && !parts[0].isEmpty && !parts[1].isEmpty &&
            (parts.count == 2 || (parts.count >= 6 && parts[2] == "rider")) &&
            suffix.utf8.count <= 512 && !value.isEmpty && value.utf8.count <= 512 &&
            !suffix.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

public struct RailJourneyArchive: Codable, Sendable {
    public var version: Int = 1
    public var journeys: [RailJourney]
    public init(journeys: [RailJourney]) { self.journeys = journeys }
    private enum CodingKeys: String, CodingKey { case version, journeys }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        version = try c.decode(Int.self,forKey:.version)
        var rows = try c.nestedUnkeyedContainer(forKey:.journeys)
        guard version == 1, (rows.count ?? 0) <= 10_000 else { throw DataError.invalid("护照版本或记录数无效") }
        journeys = []; var ids = Set<UUID>()
        while !rows.isAtEnd {
            let n = rows.currentIndex + 1
            guard n <= 10_000 else { throw DataError.invalid("护照超过 10000 条记录") }
            do {
                let row = try rows.decode(RailJourney.self)
                if let message = row.validationMessage { throw DataError.invalid(message) }
                try row.timetable?.validate(allowMissingCitation:true)
                guard ids.insert(row.id).inserted else { throw DataError.invalid("行程标识重复") }
                journeys.append(row)
            } catch {
                let reason: String
                switch error {
                case DecodingError.keyNotFound(let key,_): reason = "缺少字段 \(key.stringValue)"
                case DecodingError.typeMismatch(_,let ctx), DecodingError.valueNotFound(_,let ctx), DecodingError.dataCorrupted(let ctx):
                    reason = "字段 \(ctx.codingPath.last?.stringValue ?? "行程") 无效"
                default: reason = error.localizedDescription
                }
                throw DataError.invalid("第 \(n) 条：\(reason)。此文件未导入")
            }
        }
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 10_000_000 else { throw DataError.invalid("护照文件超过 10 MB") }
        return try JSONDecoder().decode(Self.self, from: data)
    }
    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

public enum JourneyImport {
    public static func tableText(_ data: Data) throws -> String {
        guard data.count <= 5_000_000 else { throw DataError.invalid("表格超过 5 MB") }
        let encoding: String.Encoding
        let skip: Int
        if data.starts(with: [0xff, 0xfe]) { encoding = .utf16LittleEndian; skip = 2 }
        else if data.starts(with: [0xfe, 0xff]) { encoding = .utf16BigEndian; skip = 2 }
        else { encoding = .utf8; skip = data.starts(with:[0xef,0xbb,0xbf]) ? 3 : 0 }
        guard (skip != 2 || (data.count - skip).isMultiple(of:2)),
              let text = String(data: data.dropFirst(skip), encoding: encoding), !text.contains("\0") else {
            throw DataError.invalid("请将表格另存为 UTF-8 或带字节序标记的 UTF-16。")
        }
        return text
    }

    /// The full points ledger can include other passengers, refunds and unreviewed redemptions.
    /// Its exporter records adjustments in the fare basis, even for explicitly retained rows.
    static func eligible(_ v: [String:String]) -> Bool {
        let decision = v["核对决定"] ?? ""
        guard ["","保留"].contains(decision) else { return false }
        let project = v["积分项目"] ?? ""
        if project.isEmpty { return v["积分项目"] == nil || v["date"] != nil }
        let owner = v["乘车人归属"] ?? v["归属标记"] ?? ""
        let curated = v["date"] != nil && v["status"] == "needsReview" && v["核对决定"] == nil
        let redeem = ["兑换车票","车票兑换","积分兑换车票"].contains(project)
        let basis = v["计价依据"] ?? ""
        guard (redeem || project == "乘车积分"), !basis.contains("调整流水"), !basis.contains("退改"),
              owner != "本人" || curated || decision == "保留" || (!redeem && (v["核对说明"] ?? "").isEmpty) else { return false }
        let stops = (v["from"] ?? v["发站"] ?? v["出发站"] ?? "", v["to"] ?? v["到站"] ?? v["到达站"] ?? "")
        return !stops.0.isEmpty && !stops.1.isEmpty && stops.0 != stops.1 &&
            !(v["train"] ?? v["车次"] ?? "").isEmpty && !(v["date"] ?? v["乘车日期"] ?? "").isEmpty
    }

    /// RFC 4180 subset with UTF-8 BOM, CRLF, quoted newlines and escaped quotes.
    /// A malformed row aborts the parse instead of shifting columns silently.
    static func csvRows(_ text: String, delimiter: Character = ",") throws -> [[String]] {
        guard text.utf8.count <= 5_000_000 else { throw DataError.invalid("CSV 超过 5 MB") }
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closed = false
        let characters = Array(text.replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        var index = 0
        func finishField() { row.append(field); field = ""; closed = false }
        while index < characters.count {
            let c = characters[index]
            if quoted {
                if c == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; closed = true }
                } else { field.append(c) }
            } else if c == "\"" {
                guard field.isEmpty, !closed else { throw DataError.invalid("CSV 引号位置无效") }
                quoted = true
            } else if c == delimiter { finishField() }
            else if c == "\n" {
                finishField()
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
                guard rows.count <= 10_001 else { throw DataError.invalid("CSV 超过 10,000 条") }
            } else {
                guard !closed else { throw DataError.invalid("CSV 引号后应为逗号或换行") }
                field.append(c)
            }
            index += 1
        }
        guard !quoted else { throw DataError.invalid("CSV 的引号未闭合") }
        finishField()
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        guard rows.count <= 10_001 else { throw DataError.invalid("CSV 超过 10,000 条") }
        return rows
    }
    public static func csv(_ text: String) throws -> [RailJourney] { try csvBatch(text).rides }
    public static func csvBatch(_ text: String) throws -> (rides:[RailJourney], skipped:Int) {
        let delim: Character = text.prefix(while: { !$0.isNewline }).contains("\t") ? "\t" : ","
        let rows = try csvRows(text, delimiter:delim)
        guard let header = rows.first, rows.count >= 2 else { throw DataError.invalid("CSV 需要表头和至少一条记录") }
        let aliases = ["日期": "date", "乘车日期": "date", "车次": "train", "出发站": "from",
                       "到达站": "to", "发站":"from","到站":"to","发车时间": "departure", "备注": "note","人工备注":"note"]
        let keys = header.map { let key = $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return aliases[key] ?? key }
        guard !keys.contains(""), Set(keys).count == keys.count, ["date", "from", "to"].allSatisfy(keys.contains) else {
            throw DataError.invalid("CSV 至少需要 date,from,to（或 日期,出发站,到达站），且表头不能重复")
        }
        let rides = try rows.dropFirst().enumerated().compactMap { (number, values) -> RailJourney? in
            guard values.count == keys.count else { throw DataError.invalid("CSV 第 \(number + 2) 行列数不一致") }
            let v = Dictionary(uniqueKeysWithValues: zip(keys, values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
            guard eligible(v) else { return nil }
            let original = v["date"] ?? ""
            let day = PassportEvidence.serviceDate(original) ?? original
            var ride = RailJourney(date: day, train: v["train"] ?? "",
                               from: v["from"] ?? "", to: v["to"] ?? "", departure: v["departure"] ?? "",
                               source: "CSV 导入", note: v["note"] ?? "")
            let points = !(v["积分项目"] ?? "").isEmpty || PassportPointsPassenger.fields.contains(where: keys.contains) ||
                (v["核对决定"] != nil && ["乘车人归属","归属标记","passengerowner"].contains(where: keys.contains))
            ride.ticket = PassportTicket.fromColumns(points: points) { names in names.compactMap { v[$0] }.first ?? "" }
            if let review = v["核对说明"], !review.isEmpty {
                ride.note = [ride.note,review].filter { !$0.isEmpty }.joined(separator:"；")
            }
            return ride
        }
        return (rides,rows.count - 1 - rides.count)
    }

    /// Extraction is deliberately tentative. Neither a ticket nor an email
    /// proves travel, and incomplete OCR is never completed with today's date.
    public static func text(_ input: String, source: String = "文字导入") -> [RailJourney] {
        guard input.utf8.count <= 2_000_000 else { return [] }
        let lines = input.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let datedLines = lines.filter { first(#"(\d{4})[-年/.](\d{1,2})[-月/.](\d{1,2})日?"#, in: $0) != nil }
        let blocks = datedLines.count > 1 ? datedLines : [lines.joined(separator: " ")]
        return blocks.prefix(500).filter { !$0.isEmpty }.map { block in
            let date = first(#"(\d{4})[-年/.](\d{1,2})[-月/.](\d{1,2})日?"#, in: block)
            let normalizedDate: String
            if let date, let y = Int(date[1]), let m = Int(date[2]), let d = Int(date[3]) {
                normalizedDate = String(format: "%04d-%02d-%02d", y, m, d)
            } else { normalizedDate = "" }
            let route = first(#"([\p{Han}A-Za-z·]{1,24})\s*(?:→|至|到|—|－|-)\s*([\p{Han}A-Za-z·]{1,24})"#, in: block)
            let train = first(#"(?i)(?<![A-Z0-9])([GDCZTKYSLNVX]\s?\d{1,5}(?:/\d{1,5})?)(?:次|车|[\s,，]|$)"#, in: block)
            let time = first(#"(?<!\d)([012]?\d)[:：]([0-5]\d)(?!\d)"#, in: block)
            let departure = time.flatMap { t -> String? in
                guard let h = Int(t[1]), let m = Int(t[2]), h < 24 else { return nil }
                return String(format: "%02d:%02d", h, m)
            } ?? ""
            return RailJourney(date: normalizedDate, train: train?[1].replacingOccurrences(of: " ", with: "").uppercased() ?? "",
                               from: cleanStation(route?[1] ?? ""), to: cleanStation(route?[2] ?? ""),
                               departure: departure, source: source)
        }
    }

    private static func cleanStation(_ value: String) -> String {
        var text = value
        for prefix in ["从", "由"] where text.hasPrefix(prefix) { text.removeFirst() }
        if text.hasSuffix("站") { text.removeLast() }
        return text
    }
    private static func first(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}

/// The drawing boundary for the guessing game contains no strings, source IDs,
/// geographic coordinates, route colours or answer metadata.
public struct RailSilhouette: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }
    public let paths: [[Point]]

    public init(coordinates: [[Coordinate]], rotation: Double = 0) {
        let all = coordinates.flatMap { $0 }.filter(\.isValid)
        guard let first = all.first else { paths = []; return }
        let latitude = all.map(\.latitude).reduce(0, +) / Double(all.count)
        let longitudeScale = cos(latitude * .pi / 180)
        let angle = rotation.isFinite ? rotation : 0
        let transformed = coordinates.compactMap { part -> [Point]? in
            guard part.count >= 2, part.allSatisfy(\.isValid) else { return nil }
            return part.map {
                let x = ($0.longitude - first.longitude) * longitudeScale
                let y = -($0.latitude - first.latitude)
                return Point(x: x * cos(angle) - y * sin(angle), y: x * sin(angle) + y * cos(angle))
            }
        }
        let points = transformed.flatMap { $0 }
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 1
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 1
        let scale = max(maxX - minX, maxY - minY, 0.000001)
        paths = transformed.map { part in
            part.map { Point(x: ($0.x - (minX + maxX) / 2) / scale + 0.5,
                             y: ($0.y - (minY + maxY) / 2) / scale + 0.5) }
        }
    }
}

public struct RailHistoryEvent: Codable, Identifiable, Sendable {
    public var id: String
    public var date: String
    public var title: String
    public var detail: String
    /// Editorial city-centre links; explicitly NOT historical track geometry.
    public var places: [Place]
    public var source: RailEvidence
    public struct Place: Codable, Sendable {
        public var name: String
        public var latitude: Double
        public var longitude: Double
    }
}

public struct RailHistoryArchive: Codable, Sendable {
    public var version: Int
    public var events: [RailHistoryEvent]
    public init(events: [RailHistoryEvent]) { version = 1; self.events = events }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count < 2_000_000 else { throw DataError.invalid("历史节点包过大") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.version == 1, !value.events.isEmpty, value.events.count <= 1000,
              Set(value.events.map(\.id)).count == value.events.count else { throw DataError.invalid("历史节点包无效") }
        for event in value.events {
            try event.source.validate()
            guard RailCivilDate.validHistorical(event.date), !event.id.isEmpty, !event.title.isEmpty,
                  (1...50).contains(event.places.count), event.places.allSatisfy({
                      !$0.name.isEmpty && Coordinate($0.latitude, $0.longitude).isValid
                  }) else { throw DataError.invalid("历史节点的日期、名称或位置无效") }
        }
        return value
    }
}

public enum RailExperienceCatalog {
    public static func timetables() throws -> [RailTimetable] {
        try RailTimetableArchive.decode(resource("railway-experience-timetables")).timetables
    }
    public static func history() throws -> [RailHistoryEvent] {
        try RailHistoryArchive.decode(resource("railway-experience-history")).events.sorted { $0.date < $1.date }
    }
    private static func resource(_ name: String) throws -> Data {
        if let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Resources"),
           let data = try? Data(contentsOf: url) { return data }
        if let url = Bundle.module.url(forResource: name, withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        throw DataError.invalid("缺少漫游资源：\(name)")
    }
}
