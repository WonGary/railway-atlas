import Foundation
import RailwayCore
#if os(macOS)
import AppKit
import SwiftUI
#endif

@MainActor
enum PassportFootprintValidation {
    #if os(macOS)
    /// Explicit test entry. Only constructs public schedule examples in memory, with an isolated library.
    static func publicRoutes(_ input:URL,output:URL) async throws {
        struct Example:Decodable {let date,train,from,to,departure:String}
        let fixtures=try JSONDecoder().decode([Example].self,from:Data(contentsOf:input))
        guard (1...12).contains(fixtures.count) else {throw DataError.invalid("公开样例数量异常")}
        let store=ExperienceStore(directory:output.appendingPathComponent("isolated"))
        if let i = CommandLine.arguments.firstIndex(of:"--passport-local-summary"),
           CommandLine.arguments.indices.contains(i+1) {
            struct Archive: Decodable { let journeys: [RailJourney] }
            let data = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[i+1]))
            let rides = try JSONDecoder().decode(Archive.self,from:data).journeys.filter(\.isPersonalTravel)
            let result = try await store.passportFootprint(rides)
            let missing = result.missing
            let queue=PassportReviewBatch(missing)
            let queued=Set(queue.items.map{$0.missing.id})
            let complete=Set(result.mapRides.filter{!$0.partial}.map(\.id))
            guard queued.isDisjoint(with:complete),queued==Set(result.unresolved.map(\.id)),
                  queued.count+complete.count==result.confirmed.count else{
                throw DataError.invalid("已接通的行程仍在缺口队列，或遗漏了缺段")
            }
            let coverages = missing.compactMap { $0.coverage }
            let openJoins = coverages.reduce(0) { count, c in
                count + (c.brokenJoins.count - c.overviewJoinIndices.count)
            }
            let gaps = coverages.reduce(0) { $0 + $1.gaps.count }
            var counts: [String:Int] = [
                "rides":rides.count,"mapped":result.mapRides.count,
                "reviewRides":queued.count,"complete":complete.count,
                "whole":result.sections.count,"partial":result.mapRides.filter(\.partial).count,
                "noTable":missing.filter{$0.timetable == nil}.count,
                "noCoverage":missing.filter{$0.coverage == nil}.count,
                "error":missing.filter{$0.coverageIssue != nil}.count,
                "gaps":gaps,"openJoins":openJoins,
                "verifiedMetres":Int((result.metres-result.inferredMetres).rounded())
            ]
            let atlas = NationalJourneyPaths.shared
            func countPins(_ a:String,_ b:String) async throws -> Int {
                let first=try await atlas.referencePin(a)
                let last=try await atlas.referencePin(b)
                return [first,last].compactMap{$0}.count
            }
            for row in result.unresolved {
                guard let c=row.coverage, let ev=row.timetable else {
                    let options=try? await PassportLineAtlas.rideOptions(row.journey)
                    let n=try await countPins(row.journey.from,row.journey.to)
                    counts["wholePins/\(n)",default:0]+=1
                    counts["wholeOptions/\(min(options?.options.count ?? 0,3))",default:0]+=1
                    let ids = PassportLineAtlas.sharedLines([row.journey.from,row.journey.to],train:row.journey.train)
                    counts["wholeShared/\(min(ids.count,2))",default:0]+=1
                    continue
                }
                for gap in c.gaps {
                    let pins=try await countPins(gap.from,gap.to)
                    counts["gapPins/\(pins)",default:0]+=1
                    let kind=ev.referenceOnly ? "ref":ev.kilometres.isEmpty ? "timed":"dated"
                    let raw=try await atlas.mapAlternatives(from:gap.from,to:gap.to)
                    let n=c.eligibleChoices[gap.id]?.count
                    let key=n.map{"plan\(min($0,3))"} ?? "raw\(min(raw.count,3))"
                    counts["gap/\(kind)/\(key)",default:0]+=1
                    if gap.reason.contains("不同") { counts["disagreement",default:0]+=1 }
                    let ids=PassportLineAtlas.sharedLines([gap.from,gap.to],train:row.journey.train)
                    let m=ev.corridorDistance ? "corridor":(ev.referenceOnly ? "ref":"fare")
                    counts["blocked/\(m)/\(min(ids.count,2))/\(min(raw.count,2))",default:0]+=1
                }
                for i in c.brokenJoinIndices where !c.overviewJoinIndices.contains(i) {
                    let d=c.overviewJoinMetres(at:i) ?? .infinity
                    let band=d<180 ? "near":d<800 ? "station":"far"
                    let sides=c.inferred.filter{$0.id==i || $0.id==i-1}
                    counts["join/\(band)/\(sides.count)",default:0]+=1
                    let ids=PassportLineAtlas.sharedLines(Array(c.stopNames[i-1...i+1]),train:row.journey.train)
                    let phys=sides.filter{$0.choice.hasPrefix("physical-rail/")}.count
                    counts["endpoints/\(band)/\(phys)/\(min(ids.count,2))",default:0]+=1
                }
            }
            try JSONSerialization.data(withJSONObject:counts,options:.sortedKeys)
                .write(to:output.appendingPathComponent("route-counts.json"),options:.atomic)
        }
        var rows=[[String:Any]]()
        for spec in fixtures {
            var ticket=RailJourney(date:spec.date,train:spec.train,from:spec.from,to:spec.to,departure:spec.departure,status:.travelled,source:"公开排图测试")
            ticket.setPassenger(.mine)
            var row:[String:Any]=["train":spec.train,"date":spec.date,"from":spec.from,"to":spec.to,
                "bundle":Bundle.main.bundleURL.path,"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""]
            row["localTimetableEdition"]=store.library.lulu?.edition ?? ""
            // Use the same whole/partial/manual selection as the passport panel; never
            // inject a precomputed fixture route into the map that we are testing.
            let snapshot=try await store.passportFootprint([ticket])
            let whole=try? await store.passengerRoute(ticket,allowNetwork:false)
            if let whole {row["fullRouteMetres"]=whole.distance}
            if let evidence=try await store.historicalPassengerRoutes.evidence(for:ticket),
               let cov=try await store.passportPartialRoute(ticket,evidence:evidence) {
                row["matched"]=cov.matched;row["total"]=cov.total;row["inferred"]=cov.inferred.count
                row["routeNotes"]=cov.routeNotes
                row["gaps"]=cov.gaps.map(\.id);row["brokenJoins"]=cov.brokenJoins
                row["stationSeams"]=cov.stationSeams.map{["station":$0.station,"metres":$0.metres] as [String:Any]}
                row["stationNotes"]=cov.stationSeams.map{["station":$0.station,"text":cov.stationNotes[$0.stopIndex] ?? ""]}
                row["overviewJoins"]=cov.stationSeams.filter{cov.overviewJoinIndices.contains($0.stopIndex)}.map{["station":$0.station,"gapMetres":cov.overviewJoinMetres(at:$0.stopIndex) ?? -1] as [String:Any]}
                var legs=[[String:Any]]()
                for i in 0..<cov.total {
                    var entry:[String:Any]=["index":i,"from":cov.stopNames[i],"to":cov.stopNames[i+1]]
                    if let g=cov.gaps.first(where:{$0.id==i}) {entry["status"]="gap";entry["reason"]=g.reason}
                    else if let p=cov.inferred.first(where:{$0.id==i}) {entry["status"]="reference";entry["source"]=p.source;entry["vertices"]=p.points.count;entry["metres"]=p.metres}
                    else if let run=cov.runs.first(where:{$0.id<=i && i<$0.id+$0.count}) {entry["status"]="verified";entry["source"]=run.sources.joined(separator:" / ");entry["vertices"]=run.legs[i-run.id].count;entry["metres"]=RailTrackJourney.length(run.legs[i-run.id])}
                    legs.append(entry)
                }
                row["legs"]=legs
                row["stampEligibleMetres"]=max(0,snapshot.metres-snapshot.inferredMetres)
                row["kilometreStamps"]=snapshot.stamps.map(\.id).filter{$0.hasPrefix("km/")}
                row["footprintBucket"]=snapshot.sections.first.map{$0.assembled ? "assembled":"whole"} ?? "partial"
                let map=RailwayMapStore()
                let rides=snapshot.mapRides
                row["overviewJourneys"]=rides.count
                row["overviewPartial"]=rides.first?.partial ?? false
                row["overviewVerified"]=rides.flatMap(\.verifiedLegs).count
                row["overviewReference"]=rides.flatMap(\.referenceLegs).count
                row["countedFootprintMetres"]=snapshot.metres
                map.showFootprint(rides.flatMap(\.verifiedLegs),references:rides.flatMap(\.referenceLegs))
                row["mapLayers"]=map.lineFocus?.inspectionLayers.map {[
                    "ink":$0.ink.rawValue,"legs":$0.parts.count,"dashed":!$0.ink.stroke.dash.isEmpty] as [String:Any]} ?? []
                let view=PassportPartialRouteView(coverage:cov).padding(12).frame(width:620)
                    .background(Color.white).environment(\.colorScheme,.light)
                let render=ImageRenderer(content:view);render.scale=1
                if let image=render.nsImage,let tiff=image.tiffRepresentation,
                   let png=NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]){
                    try png.write(to:output.appendingPathComponent("public-route-\(rows.count).png"),options:.atomic)
                } else {throw DataError.invalid("分段核对视图未生成：\(spec.train)")}
            } else if whole != nil {
                row["footprintBucket"]="whole";row["overviewJourneys"]=snapshot.mapRides.count
                row["overviewVerified"]=snapshot.mapRides.flatMap(\.verifiedLegs).count
                row["overviewReference"]=snapshot.mapRides.flatMap(\.referenceLegs).count
                row["stampEligibleMetres"]=snapshot.metres-snapshot.inferredMetres
            } else {row["unavailable"]=true}
            rows.append(row)
            try JSONSerialization.data(withJSONObject:rows,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("public-routes.json"),options:.atomic)
        }
        guard let resources=Bundle.main.resourceURL else{throw DataError.invalid("缺少包内数据目录")}
        let a=try DatedTrainLookup.publishedReferences(.init(train:"T97",day:"2010-11-29"),resources:resources)
        let b=try DatedTrainLookup.publishedCalendar(.init(train:"G337",day:"2026-11-24"),resources:resources)
        let c=try DatedTrainLookup.publishedCalendar(.init(train:"G337",day:"2010-11-29"),resources:resources)
        let h=try DatedTrainLookup.publishedCalendar(.init(train:"G1",day:"2016-03-10"),resources:resources)
        let inactive=try DatedTrainLookup.publishedCalendar(.init(train:"G1",day:"2016-02-08"),resources:resources)
        let snap=try DatedTrainLookup.publishedReferences(.init(train:"D1",day:"2016-03-10"),resources:resources)
        let next=try DatedTrainLookup.publishedCalendar(.init(train:"D1",day:"2016-03-11"),resources:resources)
        let known=a.contains{$0.kind == .reference && $0.table.stops.first?.station=="北京西" && $0.table.stops.last?.station=="九龙"}
        let current=b.contains{$0.kind == .calendar && $0.table.stops.first?.station=="北京西" && $0.table.stops.last?.station=="南昌西"}
        let workbook=h.contains{$0.kind == .calendar && $0.table.stops.map(\.station)==["北京南","南京南","上海虹桥"] && $0.table.start==540 && $0.table.end==828}
        let ref=snap.contains{$0.kind == .reference && $0.table.stops.map(\.station)==["北京","唐山北","北戴河","沈阳"]}
        let result:[String:Any]=["T97-2010-reference":known,"G337-2026-calendar":current,"G337-2010-no-calendar":c.isEmpty,
                                "G1-2016-dated":workbook,"G1-2016-excluded":inactive.isEmpty,"D1-2016-reference":ref,"D1-no-extrapolation":next.isEmpty]
        try JSONSerialization.data(withJSONObject:result,options:.sortedKeys).write(to:output.appendingPathComponent("public-archive-check.json"),options:.atomic)
        guard known,current,c.isEmpty,workbook,inactive.isEmpty,ref,next.isEmpty else{throw DataError.invalid("时刻档案的固定正反例不符")}
    }
    #endif
    static let flag = "--passport-footprints-check"
    private struct Receipt: Encodable {
        var status = "FAIL"
        let bundle = Bundle.main.bundleURL.path
        var stages: [String] = []
        var origin = "", boarding = "", section = ""
        var metres = 0.0
        var error: String?
    }

    static func run(directory: URL) async {
        var report = Receipt()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await exercise(directory, report: &report)
            report.status = "PASS"
        } catch { report.error = error.localizedDescription }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: directory.appendingPathComponent("passport-footprints.json"), options: .atomic)
        } catch { print("护照验收报告写入失败 \(error.localizedDescription)") }
    }

    private static func require(_ pass: Bool, _ message: String) throws {
        if !pass { throw DataError.invalid(message) }
    }

    private static func exercise(_ directory: URL, report: inout Receipt) async throws {
        let map = RailwayMapStore()
        map.mapMode = .offline
        let historyDir = directory.appendingPathComponent("test-activity")
        map.passportActivity = PassportActivityStore(directory: historyDir)
        let activity = map.passportActivity
        let model = map.journeyWorkspace
        let passport = JourneyStore(directory: directory.appendingPathComponent("test-rides"))
        let resource = Bundle.main.resourceURL?.appendingPathComponent("station-directory/paths/index.json")
        try require(resource.map { FileManager.default.isReadableFile(atPath: $0.path) } == true, "安装包缺少全国径路索引")
        try require(passport.journeys.isEmpty && activity.entries.isEmpty, "请使用新的空测试目录")
        guard let train = try await NationalJourneyPaths.shared.timetable(train: "Z230", date: "2026-11-25",
                from: "海石湾", to: "平安驿", boarding: true),
              let path = try await NationalJourneyPaths.shared.journey(train, from: "海石湾", to: "平安驿") else {
            throw DataError.invalid("随附快照缺少 Z230 验收区间")
        }
        let table = try train.passengerSection(from: "海石湾", to: "平安驿")
        try require(path.legs.count == 2 && table.serviceDate == "2026-11-25" && train.serviceDate < table.serviceDate,
                    "跨夜上车日期或站序不符")
        report.origin = train.serviceDate; report.boarding = table.serviceDate
        let browse = try PassportActivity.segment(train, from: "海石湾", to: "平安驿")
        activity.record(browse, as: .browsed)
        activity.record(browse, as: .browsed)
        let station = RailwaySelection(id: "national:海石湾", name: "海石湾", subtitle: "车站",
            tags: ["railway":"station"], coordinate: path.legs[0][0])
        map.selection = station
        map.selection = station
        try map.journeyPlayer.start(table, route: path)
        map.journeyPlayer.pause(); map.journeyPlayer.seek(Double(table.end * 60)); map.journeyPlayer.stop()
        try map.journeyPlayer.start(table, route: path)
        map.journeyPlayer.stop()
        try require(activity.entries.filter { $0.kind == .browsed }.count == 2 &&
                    activity.entries.filter { $0.kind == .simulated }.count == 1 && passport.journeys.isEmpty,
                    "地图浏览、重复播放或结束播放改变了分类或乘车记录")
        guard let simulation = activity.entries.first(where: { $0.kind == .simulated })?.candidate,
              let request = PassportSectionRequest(simulation) else { throw DataError.invalid("模拟经历不能选择区间") }
        let stopNames = request.limits.map { request.table.stops[$0].station }
        try require(stopNames == ["海石湾", "乐都", "平安驿"], "区间选择超出了模拟路段")
        var narrow = try PassportActivity.segment(request.table, from: "乐都", to: "平安驿")
        narrow.source = request.source
        report.section = "\(narrow.from) → \(narrow.to)"
        try require((try? PassportActivity.segment(table, from: "平安驿", to: "乐都")) == nil &&
                    narrow.date == table.serviceDate && RailCivilDate.minute(narrow.departure) == table.stops[1].departure,
                    "区间顺序、上车日或发车时刻错误")
        report.stages.append("shelves-and-overnight")

        var bait = narrow; bait.status = .travelled; bait.note = "验收私密备注"
        let batch = JourneyImportBatch.section(bait)
        let candidate = batch.journeys[0]
        try require(candidate.status == .needsReview && candidate.note.isEmpty && candidate.id != narrow.id,
                    "从区间复制的候选包含原记录的确认状态、备注或标识")
        let choice = JourneyImportBatch.selection(batch.journeys, existing: passport.journeys)
        try require(choice.selected == [candidate.id] && choice.duplicates.isEmpty, "新候选默认选择错误")
        #if os(macOS)
        try await pressImport(batch, passport: passport)
        #else
        try require(passport.importReviewed(batch.journeys.filter { choice.selected.contains($0.id) }), "核对页保存失败")
        #endif
        let second = JourneyImportBatch.section(narrow)
        let duplicates = JourneyImportBatch.selection(second.journeys, existing: passport.journeys)
        try require(duplicates.selected.isEmpty && duplicates.duplicates == [second.journeys[0].id] &&
                    passport.pendingCount == 1 && passport.travelled.isEmpty && activity.entries.count == 3,
                    "再次导入未跳过相同区间，或导入改写了原经历")
        let pending = try await PassportFootprint.load(passport.journeys) { _ in throw DataError.invalid("待核对记录触发了径路查询") }
        try require(pending.confirmed.isEmpty && pending.stamps.isEmpty && pending.sections.isEmpty, "待核对产生足迹或章")
        report.stages.append("review-and-dedup")

        var confirmed = candidate
        confirmed.status = .travelled
        try require(passport.save(confirmed), "核对后的实乘记录保存失败")
        let unavailable = RailJourney(date: "2000-01-01", train: "QA9999", from: "测试甲", to: "测试乙", status: .travelled)
        var cancelled = unavailable; cancelled.id = UUID(); cancelled.status = .cancelled
        try require(passport.save(unavailable) && passport.save(cancelled), "混合状态写入失败")
        func load(_ records: [RailJourney], reuse: PassportFootprint? = nil) async throws -> PassportFootprint {
            try await PassportFootprint.load(records, reusing: reuse) { try await model.passengerRoute($0, allowNetwork: false) }
        }
        let measured = try await load(passport.journeys)
        let expected = RailTrackJourney.length(path.legs[1])
        try require(measured.sections.count == 1 && measured.missing.map(\.id) == [unavailable.id] &&
                    abs(measured.metres - expected) < 0.01 && measured.metres < path.distance,
                    "缺失径路、未乘坐或上车前的轨道进入了累计里程")
        try require(measured.sections[0].legs.count == 1 &&
                    measured.sections[0].legs[0].first == path.legs[1].first &&
                    measured.sections[0].legs[0].last == path.legs[1].last &&
                    !measured.stations.contains("海石湾"), "足迹地图绘出了所选区间以外的轨道或到访站")
        report.metres = measured.metres
        struct SavedTrack: Encodable { var timetable: RailTimetable; var journey: RailTrackJourney }
        var localTrain = table; localTrain.id = "qa-local-full"; localTrain.train = "QA90"
        var localTrack = path; localTrack.train = localTrain.train
        let archive = model.directory.appendingPathComponent("JourneyRoutes")
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let cacheKey = localTrain.id.utf8.map { String(format: "%02x", $0) }.joined()
        try JSONEncoder().encode(SavedTrack(timetable: localTrain, journey: localTrack))
            .write(to: archive.appendingPathComponent("route-\(cacheKey).json"), options: .atomic)
        let localSection = try PassportActivity.segment(localTrain, from: "乐都", to: "平安驿")
        let fromCache = try await model.passengerRoute(localSection, allowNetwork: false)
        try require(fromCache.legs == [path.legs[1]], "离线缓存只有全程径路时未按实际上下车站截取")
        report.stages.append("geometry-mileage-and-gaps")

        let id = "station/乐都"
        try require(measured.stamps.contains { $0.id == id } && !measured.stamps.contains { $0.id == "km/100" },
                    "车站章或里程章解锁条件错误")
        activity.toggleStamp(id)
        let reopened = PassportActivityStore(directory: historyDir)
        try require(reopened.entries.count == 3, "重开后经历条数与写入时不同")
        try require(reopened.pinned == [id], "重开后车站章收藏与写入时不同")
        try require(RailwayPassportDatabase.sameJourneys(JourneyStore(directory:passport.directory).journeys,passport.journeys),
                    "重开后护照的记录标识或内容与写入时不同")
        for folder in [historyDir, passport.directory] {
            try require(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true,
                        "个人目录未排除系统云备份")
        }
        activity.toggleStamp(id)
        try require(PassportActivityStore(directory: historyDir).pinned.isEmpty, "取消收藏后仍在本机收藏夹")
        report.stages.append("local-persistence-and-stamps")

        var expanded = try PassportActivity.segment(train, from: "海石湾", to: "平安驿")
        expanded.id = confirmed.id; expanded.status = .travelled
        if CommandLine.arguments.contains("--wide-ledger") {
            var paper = PassportTicket()
            paper.paperKind = "报销凭证"; paper.coach = "02"; paper.seat = "08F"
            paper.seatClass = "二等座"; paper.fare = "28.5"; paper.printedNumber = "A000001"
            expanded.ticket = paper
        }
        try require(passport.save(expanded), "编辑上车站失败")
        let edited = try await load(passport.journeys, reuse: measured)
        try require(abs(edited.metres - path.distance) < 0.01 && edited.sections.first?.legs.count == 2, "修改区间后仍显示旧足迹")
        guard let other = try await NationalJourneyPaths.shared.timetable(train: "G879", date: "2026-11-24") else {
            throw DataError.invalid("随附快照缺少 G879")
        }
        var distinct = other.draftJourney; distinct.status = .travelled
        try require(passport.save(distinct), "第二个区间未保存")
        let multiple = try await load(passport.journeys, reuse: edited)
        try require(multiple.sections.count == 2 && multiple.metres > path.distance + 100_000 &&
                    multiple.stamps.contains { $0.id == "km/100" }, "多区间累计或百公里章错误")
        #if os(macOS)
        try await capturePassport(model, passport, directory: directory)
        #endif
        passport.remove(distinct)
        passport.remove(expanded)
        let removed = try await load(passport.journeys, reuse: multiple)
        try require(removed.sections.isEmpty && removed.metres == 0 && !removed.stamps.contains { $0.id == id },
                    "移除实乘后仍计里程或保留失去依据的章")
        passport.undoRemoval()
        let undone = try await load(passport.journeys, reuse: removed)
        try require(abs(undone.metres - path.distance) < 0.01, "撤销后没有恢复实际区间")
        let savedSimulation = activity.entries.first { $0.kind == .simulated }!
        activity.remove(savedSimulation)
        try require(PassportActivityStore(directory: historyDir).entries.count == 2 && passport.travelled.count == 2,
                    "删除模拟经历影响其他类别")
        report.stages.append("edit-delete-undo")
    }

    #if os(macOS)
    private static func pressImport(_ batch: JourneyImportBatch, passport: JourneyStore) async throws {
        let host = NSHostingView(rootView: JourneyImportReviewView(batch: batch).environmentObject(passport))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 650, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func attribute(_ key: String, _ node: NSObject) -> Any? {
            node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil
        }
        var labels = Set<String>()
        for attempt in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            var nodes: [NSObject] = [window, host], seen = Set<ObjectIdentifier>()
            while let node = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                let id = attribute("accessibilityIdentifier", node) as? String
                let title = attribute("accessibilityLabel", node) as? String ?? (node as? NSButton)?.title
                if let title, !title.isEmpty { labels.insert(title) }
                if id == "passport-import-selected" || title == "导入所选" {
                    if let button = node as? NSButton, button.isEnabled { button.performClick(nil); break }
                    if let control = node as? NSAccessibilityProtocol, control.accessibilityPerformPress() { break }
                }
                if let view = node as? NSView { nodes += view.subviews }
                nodes += attribute("accessibilityChildren", node) as? [NSObject] ?? []
            }
            if attempt == 10, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
                if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
            }
            if passport.pendingCount == 1 { return }
        }
        throw DataError.invalid("核对页的导入按钮没有写入候选。页面可见控件 \(labels.sorted().joined(separator: "、"))；\(passport.error ?? "")")
    }

    private static func capturePassport(_ model: ExperienceStore, _ passport: JourneyStore, directory: URL) async throws {
        let host = NSHostingView(rootView: ScrollView { RailwayPassportView().padding(18) }.background(.background)
            .environmentObject(model).environmentObject(passport))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: CommandLine.arguments.contains("--wide-ledger") ? 1026 : 830, height: 940),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DataError.invalid("足迹截图失败") }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw DataError.invalid("足迹截图编码失败") }
        try png.write(to: directory.appendingPathComponent("passport-footprints.png"), options: .atomic)
    }
    #endif
}
