#if os(macOS)
import AppKit
import RailwayCore
import SwiftUI

@MainActor
enum DatedTrainLookupValidation {
    struct Sample: Codable {
        var train: String, day: String, station: String
        var milliseconds: Int, calendar: Int, conditional: Int, reference: Int
        var notes: [String]
    }
    static func run(model: ExperienceStore, directory: URL) async throws {
        let root = Bundle.main.resourceURL!, paths = NationalJourneyPaths.shared
        var receipt = [Sample]()
        func run(_ code: String, _ day: String, _ station: String = "", saved: [RailTimetable] = []) async throws -> DatedTrainResults {
            let start = ProcessInfo.processInfo.systemUptime
            let q = try DatedTrainQuery(train: code, day: day, boardingAt: station)
            let r = try await PassportTimetableSearch.run(q, resources: root, paths: paths,
                archived: model.library.archived, current: model.library.lulu, saved: saved)
            receipt.append(.init(train: code, day: day, station: station,
                milliseconds: Int(1000*(ProcessInfo.processInfo.systemUptime-start)),
                calendar: r.hits.filter { $0.kind == .calendar }.count,
                conditional: r.hits.filter { $0.kind == .conditional }.count,
                reference: r.hits.filter { $0.kind == .reference }.count, notes: r.notes))
            return r
        }
        func check(_ ok: Bool, _ text: String) throws {
            guard ok else { throw DataError.invalid("日期车次查询：\(text)") }
        }
        let historical = try await run("d4959", "2025-10-01")
        let stations = ["北京南","潍坊北","青岛北"]
        try check(historical.hits.contains { $0.kind == .calendar && $0.table.serviceDate == "2025-10-01" &&
            $0.table.stops.map(\.station) == stations && $0.table.stops[1].departure == 279 }, "指定日历和潍坊北开点")
        let reference = try await run("D4959", "2025-10-11")
        try check(reference.hits.count == 1 && reference.hits[0].kind == .reference &&
            reference.hits[0].table.stops.map(\.station) == stations &&
            reference.hits[0].table.stops[1].arrival == 260 && reference.hits[0].table.end == 329, "10 月 11 日版参考")
        let missing = try await run("D4959", "2025-10-18")
        try check(missing.hits.isEmpty && missing.notes.contains { $0.contains("2025-10-18 版未收录") }, "不得跳回旧版")
        let g = try await run("Ｇ３３７", "2025-10-01")
        try check(g.hits.contains { $0.kind == .calendar && $0.table.stops.first?.station == "北京西" &&
            $0.table.stops.last?.station == "珠海" && $0.table.stops.count == 21 }, "全角车次与该年调图后的全程")
        let anchor = try await run("Z114", "2025-10-02", "菏泽")
        try check(anchor.hits.contains { $0.kind == .calendar && $0.table.serviceDate == "2025-10-01" &&
            $0.table.stops.contains { $0.station == "菏泽" && DatedTrainQuery.clock($0.departure) == "次日 04:04" } }, "中途换号和跨夜上车日")
        let early = try await run("G1", "2024-11-25")
        try check(early.hits.contains { $0.kind == .calendar && $0.table.serviceDate == "2024-11-25" }, "2024 年历史日历")
        let gtfs = try await run("D174", "2026-11-24")
        try check(gtfs.hits.contains { $0.kind == .calendar && $0.table.source.title.contains("GTFS") }, "全国 GTFS 后备源")
        func direction(_ h: DatedTrainHit,_ a: String,_ b: String) -> Bool {
            h.table.stops.first?.station==a && h.table.stops.last?.station==b
        }
        for date in ["2026-01-23","2026-01-30","2026-03-28","2026-04-03"] {
            let g = try await run("G303",date)
            let early = date == "2026-01-23" || date == "2026-01-30"
            try check(g.hits.contains { $0.kind == .reference && $0.table.serviceDate == date &&
                direction($0,early ? "北京南" : "北京西",early ? "福州" : "香港西九龙") }, "G303 \(date) 版次")
            try check(g.hits.contains { $0.kind == .calendar &&
                direction($0,date == "2026-01-23" ? "北京南" : "北京西",date == "2026-01-23" ? "福州" : "香港西九龙") }, "G303 \(date) 排图")
            if date == "2026-01-30" { try check(g.notes.contains { $0.contains("起终点与当日排图不同") }, "调图后同号冲突需提示") }
        }
        let empty = try await run("G999999", "2022-01-01")
        try check(empty.hits.isEmpty, "无覆盖日期不套用现在的表")
        try check((try? DatedTrainQuery(train: "G337", day: "2025-02-29")) == nil, "无效日期")
        let aliases = try DatedTrainQuery(train: "Z111/114", day: "2025-10-01")
        try check(aliases.codes == ["Z111","Z114"], "缩写换号")
        let one = RailTimetable(id: "fixture-one", train: "X999999", serviceDate: "2025-10-01",
            source: .init(title: "自建时刻样例", url: "https://example.org/timetable", retrievedOn: "2025-10-01"),
            stops: [.init("甲站", arrival: nil, departure: 620), .init("乙站", arrival: 686, departure: nil)])
        var two = one; two.id = "fixture-two"; two.stops[1].arrival = 710
        let variants = try await run("X999999", "2025-10-01", saved: [one,two])
        try check(variants.hits.count == 2 && variants.hits.allSatisfy { $0.kind == .conditional }, "同号两份不同自建时刻均保留")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(receipt).write(to: directory.appendingPathComponent("dated-lookup.json"))

        // Render the real search sheet, including its on-appear ticket query, with public sample input.
        let seed = TrainSearchSeed(ride: RailJourney(date: "2025-10-01", train: "D4959", from: "潍坊北", to: "青岛北"))
        let view = DatedTrainSearchSheet(seed: seed).environmentObject(model)
            .environmentObject(JourneyStore(directory: directory.appendingPathComponent("empty-passport")))
            .environment(\.locale, Locale(identifier: "zh_CN"))
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 610,height: 574),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(850))
        host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        _ = try RetinaUIValidation.capture(host, name: "dated-lookup-D4959", directory: directory)
    }
}
#endif
