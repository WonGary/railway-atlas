#if os(macOS)
import AppKit
import RailwayCore
import SwiftUI

@MainActor
enum DatedTrainLookupValidation {
    /// Uses the public G6976 timetable and a temporary passport containing only test rides.
    static func repeatedCalls(model: ExperienceStore, directory: URL) async throws {
        func check(_ ok: Bool, _ message: String) throws {
            guard ok else { throw DataError.invalid(message) }
        }
        guard let resources = Bundle.main.resourceURL else { throw DataError.invalid("缺少测试资源") }
        let history = model.historicalPassengerRoutes
        func search(_ station: String, resources root: URL) async throws -> [DatedTrainHit] {
            let query = try DatedTrainQuery(train:"G6976",day:"2026-05-07",boardingAt:station)
            return try await PassportTimetableSearch.run(query,resources:root,paths:.shared,archived:model.library.archived,
                current:model.library.lulu,history:history).hits.filter { $0.kind == .calendar }
        }
        let all = try await search("",resources:resources)
        let cacheOnly = try await search("",resources:directory)
        let airport = try await search("青岛机场",resources:resources), hongdao = try await search("红岛",resources:resources)
        guard all.count == 1, let table=all.first?.table else { throw DataError.invalid("五月排图缺失或重复") }
        let names = ["青岛北","青岛机场","高密北","潍坊北","章丘北","济南东","济南西","曲阜东","蒙山","临沂北","厉家寨","日照西","青岛西","青岛北"]
        try check(table.stops.map(\.stationKey)==names && table.stops.last?.station=="青  岛北" && table.start==870 && table.end==1224,"五月站序或票源拼写有误")
        try check(cacheOnly.count==1 && cacheOnly.first?.table.stops == table.stops && airport.count==1 && hongdao.isEmpty,"本地排图回退或上车站条件错误")
        let full = try PassportActivity.segment(table,indices:0...13)
        let part = try PassportActivity.segment(table,indices:2...7)
        let route = try await model.passengerRoute(full,allowNetwork:false), segment = try await model.passengerRoute(part,allowNetwork:false)
        try route.validate(for: table)
        let pin = await NationalJourneyPaths.shared.stationPin("高密北")
        try check(route.legs.count==13 && route.stations.map(RailStationCall.key)==names && route.source.title.contains("参考轨迹") &&
            route.source.retrievedOn=="2026-11-24" && route.source.note.contains("2026-04-15") &&
            RailTrackJourney.metres(route.legs[0][0],route.legs[12].last!)<=120 &&
            pin.map { RailTrackJourney.metres(route.legs[1].last!,$0)<=220 } == true &&
            segment.legs==Array(route.legs[2..<7]),"五月环线、轨迹标识或区间切分有误")
        guard let map = model.map else { throw DataError.invalid("找不到护照主地图") }
        map.showFootprint(route.legs)
        try check(map.lineFocus?.inspectionLayers.first?.parts == route.legs, "主地图缺少环线路段")
        let preview = JourneyContextMap(legs: route.legs, from: full.from, to: full.to,
            ink: .railwayAccent, paper: .railwayCanvas, stations: route.stations)
            .frame(width: 620, height: 300).background(Color.railwayCanvas)
        let renderer = ImageRenderer(content: preview)
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw DataError.invalid("区间路线图未能绘制")
        }
        try png.write(to: directory.appendingPathComponent("G6976-map.png"), options: .atomic)
        let boardDay = "2026-12-07"
        let qingdao = try await StationTravelCatalog.shared.rows(at: "青  岛北", on: boardDay).filter { $0.train == "G6976" }
        let red = try await StationTravelCatalog.shared.rows(at: "红岛", on: boardDay).filter { $0.train == "G6976" }
        guard qingdao.count == 2, red.count == 1, let board = red.first,
              qingdao.first?.index == 0, qingdao.last?.index == board.stops.count - 1,
              board.stops[board.index].departure == 14 * 60 + 52 else {
            throw DataError.invalid("站表漏收同一车站的两次停靠，或红岛开点不符")
        }
        let rideBounds = board.index...(board.stops.count - 1)
        let (boardSection, boardTrack) = try await board.resolve(rideBounds)
        let boardCard = try PassportActivity.segment(board.evidence, indices: rideBounds)
        try check(boardSection.stops.count == 14 && boardTrack.legs.count == 13 &&
            boardCard.timetable?.selectedSection == rideBounds && boardCard.to == "青岛北", "红岛站表的路线或明信片区间错位")
        var synthetic=table
        synthetic.id="repeat-check"; synthetic.train="X999999"; synthetic.serviceDate="2026-05-07"
        synthetic.stops=[.init("甲站",arrival:nil,departure:1430),.init("乙站",arrival:1434,departure:1435),
            .init("甲　站",arrival:1446,departure:1448),.init("乙  站",arrival:1456,departure:1458),.init("丙站",arrival:1466,departure:nil)]
        let first=try PassportActivity.segment(synthetic,indices:0...1)
        let long=try PassportActivity.segment(synthetic,indices:0...3)
        let night=try PassportActivity.segment(synthetic,indices:2...4)
        try check(first.date=="2026-05-07" && night.date=="2026-05-08" && night.departure=="00:08" &&
            PassportSectionRequest(long)?.limits==0...3 && PassportActivity.pending(long,source:"待核对").timetable?.selectedSection==0...3 &&
            synthetic.stopLabel(at:2,withTime:true).contains("第 2 次") &&
            RailStationCall.key("New York")=="New York" && (try? synthetic.passengerSection(from:"甲站",to:"乙站"))==nil,
            "跨日停站或同名区间错误")
        let archive=RailJourneyArchive(journeys:[full,first,long,night])
        let file=directory.appendingPathComponent("repeat-fixtures.railwaydb")
        _ = try RailwayPassportDatabase.replaceJourneys(archive.journeys,at:file)
        let restored=try RailwayPassportDatabase.readJourneys(at:file), json=try RailJourneyArchive.decode(archive.encode())
        try check(RailwayPassportDatabase.sameJourneys(restored,archive.journeys) && json.journeys==archive.journeys &&
            first.duplicateKey != long.duplicateKey && PassportDuplicates.review([long],existing:[first]).isEmpty &&
            full.validationMessage==nil && RailJourney(date:"2026-05-07",train:"G6976",from:"青岛北",to:"青岛北").validationMessage != nil,
            "环线区间或停次未通过护照往返核对")
        // 合成输入：日期和时分只用于检验夏季外圈的方向，不表示实际乘车。
        let july = RailJourney(date:"2023-07-21",train:"G6976",from:"红岛",to:"青岛北",departure:"14:50")
        let suggested=try await NationalJourneyPaths.shared.passportRideOptions(july)
        try check(suggested.automatic != nil && suggested.referenceStations.first=="红岛" &&
            suggested.referenceStations.contains("曲阜东") && suggested.referenceStations.last=="青岛北","2023 年红岛上车应沿外圈回青岛北")
        let report: [String:Any] = ["train":table.train,"day":table.serviceDate,"calls":names,"sourceTerminal":table.stops.last!.station,
            "start":table.start,"end":table.end,"originHits":all.count,"cacheOnlyHits":cacheOnly.count,"airportHits":airport.count,"hongdaoHits":hongdao.count,
            "legs":route.legs.count,"mapEdition":route.source.retrievedOn,"mapMetres":Int(route.distance.rounded()),
            "mainMapLegs":route.legs.count,"mapPreview":"G6976-map.png",
            "stationBoardDay":boardDay,"qingdaoBoardVisits":qingdao.map(\.index),"hongdaoBoardLegs":boardTrack.legs.count,
            "partialLegs":segment.legs.count,"syntheticNight":night.date+" "+night.departure,"passportRoundTrip":true,
            "july2023OuterReference":suggested.referenceStations]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("repeat-check.json"),options:.atomic)
    }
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
