import Foundation
import CryptoKit
import RailwayCore

/// Raw files stay separate from dated timetables and from the passenger's records.
actor CRTransferLibrary {
    struct Edition: Codable, Sendable {
        let day: String, commit: String, bytes: Int, sha256: String
        var url: URL { URL(string: "https://cdn.jsdelivr.net/gh/undef-i/CRTransfer@\(commit)/data/rdat.json?atlas=complete")! }
    }
    struct Call: Decodable { let n: String; let a, d: Int? }
    struct Train: Decodable { let tn: String; let s: [Call] }
    struct Document: Decodable { let t: [Train] }
    nonisolated let editions: [Edition]
    private let folder: URL
    private var hot: (day: String, trains: [Train], index: [String:[Int]])?

    init(folder: URL, catalog: URL? = Bundle.main.url(forResource: "timetable-editions", withExtension: "json")) {
        self.folder = folder
        editions = catalog.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Edition].self, from: $0) } ?? []
    }
    private func path(_ e: Edition) -> URL { folder.appendingPathComponent(e.sha256 + ".json") }
    private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined() }
    func install(_ data: Data, from url: URL? = nil) throws -> Edition? {
        let matches = editions.filter { $0.bytes == data.count }
        let requested = url.flatMap { u in editions.first { u.pathComponents.contains($0.commit) || u.pathComponents.contains("CRTransfer@" + $0.commit) } }
        let hash = matches.isEmpty ? "" : digest(data)
        guard let e = matches.first(where: { $0.sha256 == hash }), requested == nil || requested?.commit == e.commit else {
            if requested != nil || url?.lastPathComponent == "rdat.json" {
                throw DataError.invalid("快照不完整或版次未登记；请使用网页列出的原始 rdat.json。")
            }
            return nil
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: path(e), options: .atomic)
        return e
    }
    private func nearest(_ day: String) -> Edition? {
        // Include the entire catalogue (not just installed editions); earlier date wins a tie.
        for gap in 0...14 {
            for delta in gap == 0 ? [0] : [-gap, gap] {
                if let d = RailCivilDate.addingDays(delta, to: day), let e = editions.first(where: { $0.day == d }) { return e }
            }
        }
        return nil
    }
    func references(_ q: DatedTrainQuery) throws -> [DatedTrainHit] {
        var seen = Set<String>(), hits = [DatedTrainHit]()
        for offset in 0...(q.station.isEmpty ? 0 : 14) {
            guard let origin = RailCivilDate.addingDays(-offset, to: q.day), let e = nearest(origin),
                  seen.insert(e.day).inserted, FileManager.default.fileExists(atPath: path(e).path) else { continue }
            if hot?.day != e.day {
                let data = try Data(contentsOf: path(e), options: .mappedIfSafe)
                guard data.count == e.bytes, digest(data) == e.sha256 else { throw DataError.invalid("本机 CRTransfer 快照校验失败，请重新同步。") }
                let trains = try JSONDecoder().decode(Document.self, from: data).t
                var index: [String:[Int]] = [:]
                for (i,t) in trains.enumerated() {
                    for alias in LuluRouteDatabase.trainNames(t.tn) { index[alias,default:[]].append(i) }
                }
                hot = (e.day, trains, index)
            }
            guard let hot else { continue }
            for i in Set(q.codes.flatMap { hot.index[$0] ?? [] }).sorted() {
                let t = hot.trains[i]
                let calls = t.s.enumerated().map { j, s in RailTimetable.Stop(s.n,
                    arrival: j == 0 ? nil : s.a, departure: j == t.s.count-1 ? nil : s.d) }
                guard q.originDays(for: calls).contains(where: { nearest($0)?.day == e.day }) else { continue }
                let src = RailEvidence(title: "CRTransfer · \(e.day) 版", url: "https://github.com/undef-i/CRTransfer/blob/\(e.commit)/data/rdat.json",
                    retrievedOn: ISO8601DateFormatter().string(from: (try? path(e).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).prefix(10).description,
                    note: "这份快照只供核对停站和时刻，不证明所选日期实际开行。")
                let table = RailTimetable(id: "cr-file:\(e.commit):\(i)", train: t.tn, serviceDate: e.day, source: src, stops: calls)
                guard (try? table.validate()) != nil else { continue }
                hits.append(.init(table, .reference))
            }
        }
        return hits
    }
}
