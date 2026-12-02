import Foundation
import CryptoKit
import RailwayCore

/// Read immutable, local editions off the UI thread. Keep at most two decoded catalogues.
actor LuluEditionIndex {
    private let folder: URL
    private struct Catalog {
        let snapshot: LuluTimetableSnapshot
        let indices: [String: [Int]]
    }
    private var editions = [URL: Catalog]()
    private var recent = [URL]()
    private struct Version: Hashable {
        let file: URL, day: String, bytes: Int, modified: Date?
    }
    private struct TopologyOnly: Decodable { let edition: String, routing: LuluRouteDatabase? }
    private struct RoutingArchive:Decodable {let schema:Int,kind:String,edition:String,routing:LuluRouteDatabase}
    private var topologyFiles = [Version]()
    private var topologies = [(String,LuluRouteDatabase)]()
    private var commonIndices = [(String,LuluRouteDatabase.CorridorLookup)]()
    private struct PairKey:Hashable {let from:String,to:String,km:Int}
    private enum Witness {case absent, ambiguous, match(LuluRoutePlan,[String])}
    private var commonCache=[PairKey:Witness]()
    // Local r6 opt-in only. Older app revisions must not discover a new edition
    // in their shared archive and silently change the user's existing results.
    private var privateEdition:URL?
    private static let archiveName="路路通归档-20251219-c778bfc87751"
    init(folder: URL) {
        self.folder=folder
        if let edition=Bundle.main.object(forInfoDictionaryKey:"RailwayPassportLocalEdition") as? String,
           ["r6-20251219","r7-service-keys","r8-dated-map","r9-passenger-card","r10-rail-ferry","r11-partial-route","r12-shide","r13-station-overlap","r14-owner-review","r15-dated-lookup"].contains(edition),
           folder.standardizedFileURL.path.hasPrefix(
            (FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?.path ?? "/invalid")+"/RailwayAtlas/"),
           let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first,
           !CommandLine.arguments.contains("--ui-smoke") {
            privateEdition=support.appendingPathComponent("Railway Atlas Development",isDirectory:true)
                .appendingPathComponent(Self.archiveName,isDirectory:true).appendingPathComponent("lulutong.json")
        }
    }
    private func readVersion(_ file:URL) throws -> Data {
        let data=try Data(contentsOf:file,options:.mappedIfSafe)
        if file==privateEdition {
            let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
            guard digest=="8d03a81ad62548e5133a0e2cc0c7a9e5711ab3344c711db3cb21aa016cc285ff" else{throw DataError.invalid("本机 2025-12-19 经由快照与验签归档不一致")}
        }
        return data
    }

    private func available() -> [Version] {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isDirectoryKey],
                                                   options:[.skipsHiddenFiles])) ?? []
        var result=entries.compactMap { entry -> Version? in
            let day=String(entry.lastPathComponent.prefix(10))
            guard RailCivilDate.valid(day) else { return nil }
            let file = (try? entry.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true
                ? entry.appendingPathComponent("lulutong.json") : entry
            guard file.pathExtension=="json", let values=try? file.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey]),
                  let size=values.fileSize,(1...80_000_000).contains(size) else{return nil}
            return Version(file:file,day:day,bytes:size,modified:values.contentModificationDate)
        }
        if let file=privateEdition,let v=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),
           v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,(1...80_000_000).contains(n) {
            result.append(Version(file:file,day:"2025-12-19",bytes:n,modified:v.contentModificationDate))
        }
        return result.sorted { $0.day != $1.day ? $0.day > $1.day : $0.file.path < $1.file.path }
    }

    private func loadTopologies() throws {
        let all=available()
        let days=Set(all.map(\.day)).sorted(by:>).prefix(8)
        let directory=folder.deletingLastPathComponent().appendingPathComponent("LuluRoutingEditions")
        let files=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey],options:[.skipsHiddenFiles])) ?? []
        let extra=files.compactMap{ file -> Version? in
            let day=file.deletingPathExtension().lastPathComponent
            guard RailCivilDate.valid(day),file.pathExtension=="json",
                  let values=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]),
                  values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,(1...16_000_000).contains(size) else{return nil}
            return Version(file:file,day:day,bytes:size,modified:values.contentModificationDate)
        }.sorted{$0.day>$1.day}
        let selected=all.filter {days.contains($0.day)}+Array(extra.prefix(8))
        guard selected.count<=32 else {throw DataError.invalid("本地经由库的同版修订过多")}
        if selected != topologyFiles {
            var loaded=[(String,LuluRouteDatabase)]()
            for v in selected {
                try Task.checkCancellation()
                let bytes=try readVersion(v.file)
                if v.file.deletingLastPathComponent().path==directory.path {
                    let item=try JSONDecoder().decode(RoutingArchive.self,from:bytes)
                    guard item.kind=="routing-only",item.schema==1,item.edition==v.day else{throw DataError.invalid("路路通经由快照类型或版本不符")}
                    try item.routing.validate();loaded.append((v.day,item.routing));continue
                }
                let item=try JSONDecoder().decode(TopologyOnly.self,from:bytes)
                guard item.edition==v.day else{throw DataError.invalid("路路通快照目录与包内版本不符")}
                if let t=item.routing { try t.validate(); loaded.append((v.day,t)) }
            }
            topologies=loaded;topologyFiles=selected;commonIndices=[];commonCache.removeAll()
        }
    }
    func datedPlan(_ proof:DatedServiceKey,current:LuluRouteDatabase?,edition:String)throws -> (LuluRoutePlan,[String])? {
        try loadTopologies()
        guard let low=RailCivilDate.addingDays(-45,to:proof.origin),let high=RailCivilDate.addingDays(45,to:proof.origin) else{return nil}
        var result:LuluRoutePlan?,days=Set<String>()
        for (day,db) in topologies+(current.map{[(edition,$0)]} ?? []) where low<=day && day<=high {
            try Task.checkCancellation()
            if let p=try db.datedPlan(proof,edition:day) {
                if let result,!result.sameAlignment(as:p) {throw DataError.invalid("同期的完整服务编号有不同经由")}
                result=result ?? p;days.insert(day)
            }
        }
        return result.map {($0,days.sorted())}
    }

    /// Distinct editions must agree on the directed alignment. A conflicting witness vetoes the fallback.
    func corroboratedPlan(for evidence: HistoricalPassengerRoutes.Evidence, current: LuluRouteDatabase?,
                          currentEdition: String) throws -> (LuluRoutePlan,[String])? {
        try loadTopologies()
        var first:LuluRoutePlan?, witnesses=Set<String>()
        let allTopologies=topologies + (current.map{[(currentEdition,$0)]} ?? [])
        for (day,topology) in allTopologies {
            try Task.checkCancellation()
            guard let plan=try topology.historicalSection(train:evidence.routingTrain,stations:evidence.table.stops.map(\.station),
                                                          kilometres:evidence.kilometres,edition:day) else {continue}
            if let first,!first.sameAlignment(as:plan) {throw DataError.invalid("路路通不同版本给出了不同的区间经由，无法确定轨迹")}
            if first==nil {first=plan};witnesses.insert(day)
        }
        guard let first,witnesses.count>=2 else {return nil}
        return (first,witnesses.sorted())
    }

    /// Only the fingerprinted track bank may draw this cross-era reconciliation.
    func mappedWestPlan(for ev:HistoricalPassengerRoutes.Evidence,current:LuluRouteDatabase?,edition:String) throws -> (LuluRoutePlan,[String])? {
        guard !ev.corridorDistance,ev.table.stops.count==2,
              Set(ev.table.stops.map(\.station))==["北京西","保定"] else{return nil}
        try loadTopologies()
        var plans=[LuluRoutePlan]()
        for (day,db) in topologies+(current.map{[(edition,$0)]} ?? []) {
            try Task.checkCancellation()
            if let p=try db.historicalSection(train:ev.routingTrain,stations:ev.table.stops.map(\.station),kilometres:ev.kilometres,edition:day) {plans.append(p)}
        }
        guard let p=LuluRoutePlan.mappedWestAlignment(plans,date:ev.table.serviceDate) else{return nil}
        return (p,Array(Set(plans.map(\.edition))).sorted())
    }

    /// Used after the same-number sources cannot draw a dated historical leg.
    /// Compare every known directed routing containing the stops and matching the fare distance.
    /// No pathfinding or choice based on train class, travel speed, or shortest distance.
    func commonPlan(from:String,to:String,km:Int)throws -> (LuluRoutePlan,[String])? {
        try loadTopologies()
        let k=PairKey(from:from,to:to,km:km)
        if commonCache[k]==nil {
            if commonCache.count>2048 {commonCache.removeAll()}
            if commonIndices.isEmpty {
                var ready=[(String,LuluRouteDatabase.CorridorLookup)]()
                for (day,db) in topologies {try Task.checkCancellation();ready.append((day,db.corridorLookup()))}
                commonIndices=ready
            }
            var first:LuluRoutePlan?, days=Set<String>()
            do {
                for (day,lookup) in commonIndices {
                    guard let p=try lookup.plan(from:from,to:to,kilometres:km,edition:day) else{continue}
                    if let first,!first.sameAlignment(as:p) {throw DataError.invalid("跨版经由冲突")}
                    first=first ?? p;days.insert(day)
                }
                if let first,days.count>=2 {commonCache[k] = .match(first,days.sorted())}
                else {commonCache[k] = .absent}
            } catch {try Task.checkCancellation();commonCache[k] = .ambiguous}
        }
        switch commonCache[k] {
        case let .match(plan,days):return (plan,days)
        case .ambiguous:throw DataError.invalid("同站对有不同轨迹：既有经由资料不能确定线路")
        default:return nil
        }
    }

    private func catalog(_ file: URL, edition: String) throws -> Catalog {
        recent.removeAll { $0 == file }
        recent.append(file)
        if let hit = editions[file] { return hit }
        while recent.count > 2 { editions.removeValue(forKey: recent.removeFirst()) }
        let s = try LuluTimetableSnapshot.read(readVersion(file))
        guard s.edition == edition else { throw DataError.invalid("路路通快照目录与包内版本不符") }
        var index = [String: [Int]]()
        for (i, service) in s.services.enumerated() {
            for alias in LuluRouteDatabase.trainNames(service.train) { index[alias, default: []].append(i) }
        }
        let hit = Catalog(snapshot: s, indices: index); editions[file] = hit
        return hit
    }

    /// A publication may span a long interval, especially on older converted editions.
    /// Use local editions close to the requested day, not a current catalogue projected years back.
    func lookup(_ q: DatedTrainQuery, current: LuluTimetableSnapshot?) throws -> [DatedTrainHit] {
        guard let before = RailCivilDate.addingDays(-35, to: q.day), let after = RailCivilDate.addingDays(35, to: q.day) else { return [] }
        let files = available().filter { before <= $0.day && $0.day <= after }
        var days = Set(files.map(\.day))
        if let current, before <= current.edition && current.edition <= after { days.insert(current.edition) }
        guard let edition = days.filter({ $0 <= q.day }).max() ?? days.min() else { return [] }
        func hits(_ items: [LuluTimetableSnapshot.Service], _ s: LuluTimetableSnapshot) throws -> [DatedTrainHit] {
            var result = [DatedTrainHit]()
            for svc in items {
                for day in q.originDays(for: svc.stops) where svc.validFrom <= day && day <= svc.validThrough {
                    let t = try svc.timetable(on: day, edition: s.edition, retrievedOn: s.retrievedOn)
                    result.append(.init(t, .conditional)) // a validity window is not a day calendar
                }
            }
            return result
        }
        var found = [DatedTrainHit]()
        if let current, current.edition == edition {
            let names = Set(q.codes)
            found += try hits(current.services.filter { !LuluRouteDatabase.trainNames($0.train).isDisjoint(with: names) }, current)
        }
        for version in files where version.day == edition {
            try Task.checkCancellation()
            let c = try catalog(version.file, edition: edition)
            let indices = Set(q.codes.flatMap { c.indices[$0] ?? [] }).sorted()
            for var h in try hits(indices.map { c.snapshot.services[$0] }, c.snapshot) {
                if found.contains(where: { $0.table.train == h.table.train && $0.table.serviceDate == h.table.serviceDate &&
                    $0.table.stops == h.table.stops && $0.table.source.note == h.table.source.note }) { continue }
                if found.contains(where: { $0.id == h.id }) { h.table.id += ":\(found.count)" }
                found.append(h)
            }
        }
        return found
    }

    func timetables(for ride: RailJourney) throws -> [RailTimetable] {
        guard let lower = RailCivilDate.addingDays(-35, to: ride.date),
              let upper = RailCivilDate.addingDays(35, to: ride.date) else { return [] }
        var files = [String: [URL]]()
        for v in available() where lower<=v.day && v.day<=upper {files[v.day,default:[]].append(v.file)}
        let aliases = LuluRouteDatabase.trainNames(ride.train)
        // Prefer the latest preceding publication, then the earliest following one. All
        // revisions of the same edition are evaluated together. Never pick the first conflicting run.
        let days = files.keys.filter { $0 <= ride.date }.sorted(by: >) + files.keys.filter { $0 > ride.date }.sorted()
        for day in days {
            var options = [RailTimetable]()
            for file in (files[day] ?? []).sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                let c = try catalog(file, edition: day)
                for i in Set(aliases.flatMap { c.indices[$0] ?? [] }).sorted() {
                    let svc = c.snapshot.services[i]
                    let pairs = svc.stops.indices.filter { svc.stops[$0].station == ride.from }.flatMap { a in
                        svc.stops.indices.filter { $0 > a && svc.stops[$0].station == ride.to }.map { (a, $0) }
                    }
                    guard pairs.count == 1, let (a, _) = pairs.first, let d = svc.stops[a].departure,
                          let origin = RailCivilDate.addingDays(-(d / 1440), to: ride.date),
                          svc.validFrom <= origin, origin <= svc.validThrough,
                          ride.departure.isEmpty || RailCivilDate.minute(ride.departure) == d % 1440 else { continue }
                    let t = try c.snapshot.timetable(svc, on: origin)
                    if !options.contains(where: { $0.stops == t.stops && $0.routing?.nodes == t.routing?.nodes &&
                        $0.routing?.edges == t.routing?.edges && $0.routingIssue == t.routingIssue }) { options.append(t) }
                }
            }
            if !options.isEmpty { return options }
        }
        return []
    }
}
