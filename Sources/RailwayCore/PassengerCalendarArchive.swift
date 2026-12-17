import CryptoKit
import Foundation
import JavaScriptCore

/// Accessed only by HistoricalPassengerRoutes. Calendar URLs contain public edition names.
final class PassengerCalendarArchive {
    struct Pin: Decodable { let bytes: Int, blob: String, sha256: String }
    struct Manifest: Decodable {
        let repository: String, commit: String, boundaries: [String], files: [String:Pin]
    }
    private struct Result: Decodable {
        let base: String, origin: String, codes: [String], calls: [PublicPassengerCalendar.Call]
        let explicit: Bool?
    }
    func lookup(_ q: DatedTrainQuery) throws -> [DatedTrainHit] {
        var hits = [DatedTrainHit]()
        for base in editions(q.day) {
            try Task.checkCancellation()
            guard let lookup = try index(base) else { continue }
            let js = lookup.call(withArguments: [q.day, q.codes, q.station, "", "", true])
            guard lookup.context.exception == nil, let rows = js?.toArray() else { throw DataError.invalid("本机调图查询失败") }
            let results = try JSONDecoder().decode([Result].self, from: JSONSerialization.data(withJSONObject: rows))
            for row in results where !Set(row.codes).isDisjoint(with: q.codes) {
                let file = name(base), stamp = try directory.appendingPathComponent(file).resourceValues(forKeys: [.contentModificationDateKey])
                let note = row.explicit == true ? "已核对该车的开行日期规则。" : "该期日历按每日排图。"
                let source = RailEvidence(title: "历史开行日历 · \(base) 调图", url: "https://github.com/\(manifest.repository)/blob/\(manifest.commit)/js/\(file)",
                    retrievedOn: String(ISO8601DateFormatter().string(from: stamp.contentModificationDate ?? Date()).prefix(10)), note: note)
                let table = RailTimetable(id: "edition:\(base):\(q.train):\(row.origin):\(hits.count)", train: q.train, serviceDate: row.origin,
                    source: source, stops: row.calls.map { .init($0.name, arrival: $0.arrival, departure: $0.departure) })
                try table.validate()
                hits.append(.init(table, .calendar))
            }
        }
        return hits
    }
    private let directory: URL, manifest: Manifest, script: String, metadata: String
    private var indices = [String:JSValue]()
    private var verifiedStations: String?
    private var accessed = [String]()

    init?(directory: URL, resources: URL?) {
        guard let resources,
              let json = try? Data(contentsOf: resources.appendingPathComponent("dated-calendar.json")),
              let meta = try? JSONDecoder().decode(Manifest.self, from: json),
              meta.repository == "gpx0214/gpx0214.github.io", meta.commit == "d06894b12261b07c75e54274d0731b5f4bf0dd77",
              meta.boundaries.count >= 2, meta.boundaries.allSatisfy(RailCivilDate.valid),
              zip(meta.boundaries, meta.boundaries.dropFirst()).allSatisfy({ $0 < $1 }),
              let metadata = String(data: json, encoding: .utf8),
              let script = try? String(contentsOf: resources.appendingPathComponent("dated-calendar.js"), encoding: .utf8) else { return nil }
        self.directory = directory
        self.manifest = meta
        self.metadata = metadata
        self.script = script
    }
    private func name(_ base: String) -> String {
        "cr" + base.suffix(8).replacingOccurrences(of: "-", with: "") + ".min.csv"
    }
    private func editions(_ date: String) -> [String] {
        guard let earliest = RailCivilDate.addingDays(-14, to: date) else { return [] }
        return zip(manifest.boundaries, manifest.boundaries.dropFirst()).compactMap { base, end in
            base <= date && earliest < end ? base : nil
        }
    }
    private func valid(_ data: Data, _ file: String) -> Bool {
        guard let pin = manifest.files[file], data.count == pin.bytes else { return false }
        return SHA256.hash(data: data).map { String(format:"%02x", $0) }.joined() == pin.sha256
    }
    private func cached(_ file: String) -> Data? {
        let url = directory.appendingPathComponent(file)
        guard let pin = manifest.files[file],
              (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == pin.bytes,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), valid(data, file) else { return nil }
        return data
    }
    private func download(_ file: String, using session: URLSession, isolation: isolated (any Actor)? = #isolation) async throws {
        if cached(file) != nil { return }
        guard let pin = manifest.files[file], (1...6_000_000).contains(pin.bytes) else { throw DataError.invalid("未知排图版次") }
        let base = "\(manifest.repository)/\(manifest.commit)/js/\(file)"
        let urls = ["https://raw.githubusercontent.com/\(base)?blob=\(pin.blob)",
                    "https://cdn.jsdelivr.net/gh/\(manifest.repository)@\(manifest.commit)/js/\(file)"]
        for string in urls {
            try Task.checkCancellation()
            guard let url = URL(string:string) else { continue }
            do {
                let (temp, response) = try await session.download(from: url)
                defer { try? FileManager.default.removeItem(at: temp) }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.url?.scheme == "https", http.url?.host == url.host,
                      try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize == pin.bytes else { continue }
                let data = try Data(contentsOf:temp, options:.mappedIfSafe)
                if valid(data, file) {
                    try data.write(to:directory.appendingPathComponent(file),options:.atomic)
                    return
                }
            } catch { try Task.checkCancellation() }
        }
        throw DataError.invalid("未能取得校验通过的 \(file)")
    }
    func prepare(_ dates: Set<String>, isolation: isolated (any Actor)? = #isolation) async throws -> (ready:Int, failed:Int) {
        let periods = Set(dates.flatMap(editions)).sorted()
        guard !periods.isEmpty else { return (0,0) }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 24
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        try await download("station.min.csv",using:session)
        var ready = 0
        for period in periods {
            do { try await download(name(period),using:session); ready += 1 }
            catch { try Task.checkCancellation() }
        }
        return (ready,periods.count-ready)
    }
    private func index(_ base: String) throws -> JSValue? {
        if let index = indices[base] { return index }
        guard let data = cached(name(base)), let csv = String(data:data,encoding:.utf8),
              let boundary = manifest.boundaries.firstIndex(of: base), boundary+1 < manifest.boundaries.count else { return nil }
        if verifiedStations == nil, let bytes = cached("station.min.csv") { verifiedStations = String(data:bytes,encoding:.utf8) }
        guard let stations = verifiedStations, let context = JSContext() else { return nil }
        context.evaluateScript(script)
        guard let factory = context.evaluateScript("(csv,stations,json,base,end)=>DatedCalendar.indexEdition(csv,stations,JSON.parse(json),base,end)"),
              let lookup = factory.call(withArguments:[csv,stations,metadata,base,manifest.boundaries[boundary+1]]),
              context.exception == nil, !lookup.isUndefined else { throw DataError.invalid("本机无法读取历史调图") }
        if accessed.count >= 2 { indices.removeValue(forKey:accessed.removeFirst()) }
        accessed.append(base)
        indices[base] = lookup
        return lookup
    }
    func evidence(for ride: RailJourney) throws -> HistoricalPassengerRoutes.Evidence? {
        guard ride.validationMessage == nil else { return nil }
        let codes = LuluRouteDatabase.trainNames(ride.train).sorted()
        var matches = [Result]()
        for base in editions(ride.date) {
            guard let lookup = try index(base) else { continue }
            guard let js = lookup.call(withArguments:[ride.date,codes,ride.from,ride.to,ride.departure]),
                  lookup.context.exception == nil, let rows = js.toArray() else { throw DataError.invalid("历史停站查询失败") }
            matches += try JSONDecoder().decode([Result].self,from:JSONSerialization.data(withJSONObject:rows))
        }
        guard matches.count == 1, let hit = matches.first, !Set(hit.codes).isDisjoint(with:codes),
              hit.calls.count >= 2, hit.calls.first.map({ RailStationCall.key($0.name) }) == RailStationCall.key(ride.from),
              hit.calls.last.map({ RailStationCall.key($0.name) }) == RailStationCall.key(ride.to) else { return nil }
        let url = directory.appendingPathComponent(name(hit.base))
        let retrieved = (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date()
        let source = RailEvidence(title:"历史车次日历 · \(hit.base) 调图",
            url:"https://github.com/\(manifest.repository)/blob/\(manifest.commit)/js/\(name(hit.base))",
            retrievedOn:String(ISO8601DateFormatter().string(from:retrieved).prefix(10)),
            note:"列车始发日 \(hit.origin)。已核对开行日、上下车站、方向及已填的发时。此表提供区间停站和到发时刻。")
        let table = RailTimetable(id:"calendar:\(ride.id.uuidString):\(hit.base)",train:ride.train,serviceDate:ride.date,
            source:source,stops:hit.calls.map { .init($0.name,arrival:$0.arrival,departure:$0.departure) })
        try table.validate()
        return .init(table:table,kilometres:[],editions:[hit.base],trainNumbers:Set(hit.codes),originDay:hit.origin)
    }
}
