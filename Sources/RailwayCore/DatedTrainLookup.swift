import Foundation
import CSQLite

/// A civil date is either the originating day, or the day a passenger boarded at a named stop.
/// Neither a user account nor an existing passport is required.
public struct DatedTrainQuery: Sendable {
    public let train: String, day: String, codes: [String], station: String
    public init(train: String, day: String, boardingAt station: String = "") throws {
        let t = train.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping.uppercased()
        let name = station.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RailCivilDate.valid(day) else { throw DataError.invalid("请输入有效日期。") }
        guard t.count <= 40, t.range(of: #"^[A-Z]{0,3}[0-9]{1,6}[A-Z]?(?:/(?:[A-Z]{0,3}[0-9]{1,6}[A-Z]?)){0,5}$"#,
                                      options: .regularExpression) != nil else {
            throw DataError.invalid("请输入完整车次，例如 G337、Z114 或 Z111/114。")
        }
        guard name.count <= 80 else { throw DataError.invalid("上车站名称过长。") }
        self.train = t; self.day = day; self.station = name
        codes = LuluRouteDatabase.trainNames(t).sorted()
    }
    public func originDays(for stops: [RailTimetable.Stop]) -> [String] {
        if station.isEmpty { return [day] }
        let key = RailStationCall.key(station)
        return Set(stops.filter { $0.stationKey == key }.compactMap(\.departure).compactMap {
            (0...14*1440).contains($0) ? RailCivilDate.addingDays(-($0/1440), to: day) : nil
        }).sorted()
    }
    public static func clock(_ value: Int?) -> String {
        guard let value else { return "—" }
        let n = value / 1440
        return (n == 0 ? "" : n == 1 ? "次日 " : "第\(n+1)天 ") + String(format: "%02d:%02d", value % 1440 / 60, value % 60)
    }
}

public struct DatedTrainHit: Identifiable, Sendable {
    public enum Kind: Int, Sendable { case calendar, conditional, reference }
    public var table: RailTimetable
    public let kind: Kind
    public var id: String { table.id }
    public init(_ table: RailTimetable, _ kind: Kind) { self.table = table; self.kind = kind }
}

public struct DatedTrainResults: Sendable {
    public var hits: [DatedTrainHit] = []
    public var notes: [String] = []
    public init() {}
    public mutating func add(_ hit: DatedTrainHit) {
        guard !hits.contains(where: { $0.id == hit.id }) else { return }
        hits.append(hit)
    }
    public mutating func sort() {
        hits.sort { a, b in
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            if a.table.start != b.table.start { return a.table.start < b.table.start }
            return a.id < b.id
        }
    }
}

public enum DatedTrainLookup {
    typealias Row = PublicPassengerCalendar.Query

    private static func stops(_ json: String) throws -> [RailTimetable.Stop] {
        let calls = try JSONDecoder().decode([PublicPassengerCalendar.Call].self, from: Data(json.utf8))
        guard (2...250).contains(calls.count) else { throw DataError.invalid("快照中的停站数无效。") }
        return calls.enumerated().map { i, call in
            .init(call.name, arrival: i == 0 ? nil : call.arrival, departure: i == calls.count-1 ? nil : call.departure)
        }
    }
    private static func openExtra(_ url: URL) throws -> OpaquePointer? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db = handle else { sqlite3_close(handle); throw DataError.invalid("无法打开 CRTransfer 索引。") }
        do {
            sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 200_000)
            guard try Row.rows(db, "PRAGMA application_id", []) == [["1380012881"]],
                  try Row.rows(db, "PRAGMA user_version", []) == [["1"]] else { throw DataError.invalid("CRTransfer 索引版本不符。") }
            return db
        } catch { sqlite3_close(db); throw error }
    }

    /// Each row is an independently scheduled full set of calls. Never select a different
    /// train merely because its digits match, or assume that an inactive date ran.
    public static func historical(_ q: DatedTrainQuery, resources: URL) throws -> DatedTrainResults {
        var out = DatedTrainResults()
        let cal = try PublicPassengerCalendar.Query.open(resources.appendingPathComponent("public-passenger-calendar.sqlite"))
        defer { sqlite3_close(cal) }
        let extra = try openExtra(resources.appendingPathComponent("train-lookup-snapshots.sqlite"))
        defer { sqlite3_close(extra) }
        guard cal != nil || extra != nil else {
            out.notes.append("本机没有安装历史时刻索引。"); return out
        }
        let marks = q.codes.map { _ in "?" }.joined(separator: ",")
        let dayNumber = PublicPassengerCalendar.day(q.day)!
        // Select the snapshot edition by date BEFORE looking up the number. Otherwise
        // a vanished train silently jumps backwards to the last edition which listed it.
        let editions = try extra.map { try Row.rows($0, "SELECT day,commit_id,external FROM edition ORDER BY day,commit_id", []) } ?? []
        let nearby = editions.compactMap { row -> (day: String, index: Int, commit: String, external: Bool)? in
            guard let idx = PublicPassengerCalendar.day(row[0]), abs(idx-dayNumber) <= (q.station.isEmpty ? 14 : 28) else { return nil }
            return (row[0], idx, row[1], row[2] == "1")
        }
        func preferred(_ target: Int) -> String? {
            nearby.filter { abs($0.index-target) <= 14 }.min {
                let a = abs($0.index-target), b = abs($1.index-target)
                return a == b ? $0.day < $1.day : a < b
            }?.day
        }
        var nonDaily: [String:[[RailTimetable.Stop]]] = [:]
        var readDays = Set<String>(), foundDays = Set<String>()
        if let extra {
            for e in nearby {
                // A ticket may board the day after origin. Check only editions that
                // could be nearest for one of its possible originating days.
                let deltas = 0...(q.station.isEmpty ? 0 : 14)
                guard deltas.contains(where: { preferred(dayNumber-$0) == e.day }) else { continue }
                try Task.checkCancellation()
                let rows: [[String]]
                if e.external {
                    guard let cal else { continue }
                    rows = try Row.rows(cal, "SELECT code,calls,nondaily,CAST(rowid AS TEXT) FROM fare WHERE code IN (\(marks)) AND edition=? AND commit_id=? ORDER BY rowid", q.codes+[e.day,e.commit])
                } else {
                    rows = try Row.rows(extra, "SELECT DISTINCT t.full_name,p.calls,t.nondaily,CAST(p.id AS TEXT) FROM train t JOIN profile p ON p.id=t.profile WHERE t.code IN (\(marks)) AND t.day=? ORDER BY t.full_name,p.id", q.codes+[e.day])
                }
                readDays.insert(e.day)
                for r in rows {
                    let calls = try stops(r[1])
                    let origins = q.originDays(for: calls).filter { origin in
                        PublicPassengerCalendar.day(origin).map { preferred($0) == e.day } == true
                    }
                    guard !origins.isEmpty else { continue }
                    foundDays.insert(e.day)
                    if r[2] == "1" { for origin in origins { nonDaily[origin,default:[]].append(calls) } }
                    let source = RailEvidence(title: "CRTransfer · \(e.day) 版", url: "https://github.com/undef-i/CRTransfer/blob/\(e.commit)/data/rdat.json",
                        retrievedOn: e.external ? "2026-12-01" : "2026-12-02",
                        note: "这是该版收录的停站时刻，未据此认定所选日期开行。" + (r[2] == "1" ? "该版标记为非每日开行。" : ""))
                    let table = RailTimetable(id: "cr-ref:\(e.commit):\(r[0]):\(r[3])", train: r[0], serviceDate: e.day, source: source, stops: calls)
                    do { try table.validate() } catch { out.notes.append("\(r[0]) 的 \(e.day) 版时刻不完整，未列为可用结果。"); continue }
                    out.add(.init(table, .reference))
                }
            }
        }
        if let day = preferred(dayNumber), readDays.contains(day), !foundDays.contains(day),
           q.station.isEmpty {
            out.notes.append("CRTransfer \(day) 版未收录 \(q.train)。")
        }
        if let cal {
            let meta = try Row.rows(cal, "SELECT commit_id,retrieved FROM public_meta", [])[0]
            guard let lower = RailCivilDate.addingDays(-214, to: q.day) else { return out }
            let rows = try Row.rows(cal, """
                SELECT s.code,s.base,s.days,s.explicit,s.notice,p.id,p.calls FROM service s
                JOIN patterns p ON p.id=s.pattern WHERE s.code IN (\(marks)) AND s.base BETWEEN ? AND ?
                ORDER BY s.base DESC,p.id,s.explicit DESC,s.code
                """, q.codes+[lower,q.day])
            for row in rows {
                try Task.checkCancellation()
                guard let base = PublicPassengerCalendar.day(row[1]) else { continue }
                let calls = try stops(row[6])
                for origin in q.originDays(for: calls) {
                    guard let d = PublicPassengerCalendar.day(origin) else { continue }
                    let mask = Array(row[2].utf8), n = d-base
                    guard mask.indices.contains(n), mask[n] == 49 else { continue }
                    // A reused number may be a completely different service in this edition.
                    let uncertain = row[3] != "1" && nonDaily[origin]?.contains(calls) == true
                    let src = RailEvidence(title: "历史开行日历 · \(row[1]) 调图",
                        url: "https://github.com/gpx0214/gpx0214.github.io/blob/\(meta[0])/js/cr\(row[1].replacingOccurrences(of: "-", with: "").suffix(6)).min.csv",
                        retrievedOn: meta[1], note: (uncertain ? "日历按每日排图，但同期快照标为非每日开行，具体日期待核。"
                            : row[3] == "1" ? "已核对该车的开行日期规则。" : "该期日历按每日排图。")
                            + (row[4].isEmpty ? "" : " 公告：\(row[4])"))
                    let t = RailTimetable(id: "dated:\(row[0]):\(row[1]):\(row[5]):\(origin)", train: row[0], serviceDate: origin, source: src, stops: calls)
                    try t.validate()
                    out.add(.init(t, uncertain ? .conditional : .calendar))
                }
            }
        }
        let dated = out.hits.filter { $0.kind == .calendar }
        let references = out.hits.filter { $0.kind == .reference }
        for h in references where !dated.isEmpty && !dated.contains(where: {
            $0.table.stops.first?.stationKey == h.table.stops.first?.stationKey &&
            $0.table.stops.last?.stationKey == h.table.stops.last?.stationKey
        }) {
            let first=h.table.stops.first?.station ?? "—", last=h.table.stops.last?.station ?? "—"
            out.notes.append("\(h.table.source.title) 收录的 \(h.table.train) 为\(first)至\(last)，起终点与当日排图不同。这份时刻仅供该版对照。")
        }
        out.sort()
        return out
    }
}
