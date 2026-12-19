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

    /// Public GTFS archive: join the service calendar before accepting a date.
    /// A revision timestamp or the existence of the train number is never enough.
    public static func publishedCalendar(_ q:DatedTrainQuery, resources:URL) throws -> [DatedTrainHit] {
        try archiveTables(q,resources:resources,references:false)
    }
    private static func archiveTables(_ q:DatedTrainQuery,resources:URL,references:Bool) throws -> [DatedTrainHit] {
        let file=resources.appendingPathComponent("train-history.sqlite")
        guard FileManager.default.fileExists(atPath:file.path) else{return []}
        var ptr:OpaquePointer?
        guard sqlite3_open_v2(file.path,&ptr,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK,let db=ptr else {
            sqlite3_close(ptr);throw DataError.invalid("公开时刻档案无法打开。")
        }
        defer{sqlite3_close(db)}
        guard try Row.rows(db,"PRAGMA application_id",[])==[["1380010056"]],
              try Row.rows(db,"PRAGMA user_version",[])==[["1"]] else {throw DataError.invalid("公开时刻档案的文件格式不符。")}
        let start=q.station.isEmpty ? q.day : (RailCivilDate.addingDays(-14,to:q.day) ?? q.day)
        let marks=q.codes.map{_ in "?"}.joined(separator:",")
        let calendarSQL="""
            SELECT s.id,s.code,e.id,e.day,e.url,d.day,e.mode,e.provider,e.rights FROM service s
            JOIN edition e ON e.id=s.edition_id JOIN service_day d ON d.edition_id=s.edition_id AND d.calendar_id=s.calendar_id
            WHERE s.code IN (\(marks)) AND e.mode IN ('upstream-feed','dated-workbook') AND d.day BETWEEN ? AND ?
            ORDER BY e.day DESC,e.id,s.id,d.day
            """
        let referenceSQL="""
            SELECT s.id,s.code,e.id,e.day,e.url,COALESCE(s.table_as_of,e.day),e.mode,e.provider,e.rights
            FROM service s JOIN edition e ON e.id=s.edition_id WHERE s.code IN (\(marks)) AND s.calendar_id IS NULL
            AND e.mode IN ('dated-workbook','revision-sample') AND COALESCE(s.table_as_of,e.day) BETWEEN ? AND ?
            ORDER BY e.day DESC,e.id,s.id
            """
        let entries=try Row.rows(db,references ? referenceSQL:calendarSQL,q.codes+[start,q.day])
        var answers=[DatedTrainHit](),cache=[String:[RailTimetable.Stop]]()
        for row in entries {
            let stops:[RailTimetable.Stop]
            if let hit=cache[row[0]]{stops=hit}else{
                let calls=try Row.rows(db,"SELECT station,arrival_min,departure_min FROM stop WHERE service_id=? ORDER BY seq",[row[0]])
                guard (2...250).contains(calls.count) else{continue}
                stops=calls.enumerated().map { i,s in .init(s[0],arrival:i==0 ? nil:Int(s[1]),departure:i==calls.count-1 ? nil:Int(s[2])) }
                cache[row[0]]=stops
            }
            guard q.originDays(for:stops).contains(row[5]),
                  !answers.contains(where:{$0.table.source.url==row[4] && $0.table.train==row[1] && $0.table.serviceDate==row[5] && $0.table.stops==stops}) else{continue}
            let scope:String
            if row[6]=="dated-workbook" {
                scope=references ? "原表的运行日期为 ALL，未列起讫日期；只按采集日对照。" : "原表在运行日期列逐日列出了这个始发日。"
            } else {
                scope=references ? "按原表注明日期或文献修订日对照。" : "开行日已按 GTFS 日历和例外日期核对。"
            }
            let src=RailEvidence(title:"\(row[7]) · \(row[3]) \(references ? "时刻参考":"排图")",url:row[4],retrievedOn:row[3],
                note:"\(row[7])（\(row[8])）。\(scope)未确认实际开行或当日股道。")
            let t=RailTimetable(id:"archive:\(row[2]):\(row[0]):\(row[5])",train:row[1],serviceDate:row[5],source:src,stops:stops)
            if (try? t.validate()) != nil {answers.append(.init(t,references ? .reference:.calendar))}
        }
        return answers
    }

    /// A recorded timetable is a source to read, never a calendar, ticket or physical route.
    public static func publishedReferences(_ q: DatedTrainQuery, resources: URL) throws -> [DatedTrainHit] {
        if FileManager.default.fileExists(atPath:resources.appendingPathComponent("train-history.sqlite").path) {
            return try archiveTables(q,resources:resources,references:true)
        }
        struct Entry: Decodable {
            struct Call: Decodable {
                let stop: RailTimetable.Stop
                init(from decoder: Decoder) throws {
                    var c = try decoder.unkeyedContainer()
                    stop = .init(try c.decode(String.self), arrival: try c.decodeIfPresent(Int.self),
                                 departure: try c.decodeIfPresent(Int.self))
                    guard c.isAtEnd else { throw DataError.invalid("文献站次字段错误") }
                }
            }
            let source, code, day: String
            let tableAsOf: String?
            let stops: [Call]
        }
        let url = resources.appendingPathComponent("reference-calls.json")
        guard FileManager.default.fileExists(atPath:url.path) else {return []}
        guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= 2_000_000
        else {throw DataError.invalid("文献样本过大")}
        let rows = try JSONDecoder().decode([Entry].self, from:Data(contentsOf:url))
        let codes = Set(q.codes)
        return rows.compactMap { r in
            guard codes.contains(r.code), r.source.range(of:#"^zhwiki-[0-9]{1,12}$"#,options:.regularExpression) != nil,
                  RailCivilDate.valid(r.day), (2...250).contains(r.stops.count) else {return nil}
            let date = r.tableAsOf ?? r.day, stops = r.stops.map(\.stop)
            // No longitudinal extrapolation: an article revision is not a service interval.
            guard q.originDays(for:stops).contains(date) else {return nil}
            let id = r.source.dropFirst(7)
            let evidence=RailEvidence(title:"文献时刻样本 · \(date)",url:"https://zh.wikipedia.org/w/index.php?oldid=\(id)",
                retrievedOn:r.day,note:"中文维基百科贡献者（CC BY-SA 4.0），固定修订 \(id)，修订日 \(r.day)。"
                + (r.tableAsOf == nil ? "原表未列生效日，按文献修订日索引。" : "按表中注明的数据日期索引。")
                + "只供比对，不确认当日开行、乘坐或实际经由。")
            let t=RailTimetable(id:"public-history:\(r.source):\(r.code)",train:r.code,serviceDate:date,source:evidence,stops:stops)
            guard (try? t.validate()) != nil else {return nil}
            return .init(t,.reference)
        }
    }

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
