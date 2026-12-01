import Foundation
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
    private var topologyFiles = [Version]()
    private var topologies = [(String,LuluRouteDatabase)]()
    init(folder: URL) { self.folder = folder }

    private func available() -> [Version] {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isDirectoryKey],
                                                   options:[.skipsHiddenFiles])) ?? []
        return entries.compactMap { entry in
            let day=String(entry.lastPathComponent.prefix(10))
            guard RailCivilDate.valid(day) else { return nil }
            let file = (try? entry.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true
                ? entry.appendingPathComponent("lulutong.json") : entry
            guard file.pathExtension=="json", let values=try? file.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey]),
                  let size=values.fileSize,(1...80_000_000).contains(size) else{return nil}
            return Version(file:file,day:day,bytes:size,modified:values.contentModificationDate)
        }.sorted { $0.day != $1.day ? $0.day > $1.day : $0.file.path < $1.file.path }
    }

    /// Reuse old editions as spatial witnesses only. The dated ticket window has already been
    /// checked against the separate historical timetable source. Two distinct editions must
    /// agree on the entire interval; conflicting witnesses veto the fallback.
    func corroboratedPlan(for evidence: HistoricalPassengerRoutes.Evidence, current: LuluRouteDatabase?,
                          currentEdition: String) throws -> (LuluRoutePlan,[String])? {
        let all=available()
        let days=Set(all.map(\.day)).sorted(by:>).prefix(8)
        let selected=all.filter { days.contains($0.day) }
        guard selected.count<=24 else {return nil}
        if selected != topologyFiles {
            var loaded=[(String,LuluRouteDatabase)]()
            for v in selected {
                try Task.checkCancellation()
                let item=try JSONDecoder().decode(TopologyOnly.self,from:Data(contentsOf:v.file,options:.mappedIfSafe))
                guard item.edition==v.day else{throw DataError.invalid("路路通快照目录与包内版本不符")}
                if let t=item.routing { try t.validate(); loaded.append((v.day,t)) }
            }
            topologies=loaded;topologyFiles=selected
        }
        var first:LuluRoutePlan?, witnesses=Set<String>()
        let allTopologies=topologies + (current.map{[(currentEdition,$0)]} ?? [])
        for (day,topology) in allTopologies {
            try Task.checkCancellation()
            guard let plan=try topology.historicalSection(train:evidence.table.train,stations:evidence.table.stops.map(\.station),
                                                          kilometres:evidence.kilometres,edition:day) else {continue}
            if let first,!first.sameAlignment(as:plan) {throw DataError.invalid("路路通不同版本给出了不同的区间经由，无法确定轨迹")}
            if first==nil {first=plan};witnesses.insert(day)
        }
        guard let first,witnesses.count>=2 else {return nil}
        return (first,witnesses.sorted())
    }

    private func catalog(_ file: URL, edition: String) throws -> Catalog {
        recent.removeAll { $0 == file }
        recent.append(file)
        if let hit = editions[file] { return hit }
        while recent.count > 2 { editions.removeValue(forKey: recent.removeFirst()) }
        let s = try LuluTimetableSnapshot.read(Data(contentsOf: file, options: .mappedIfSafe))
        guard s.edition == edition else { throw DataError.invalid("路路通快照目录与包内版本不符") }
        var index = [String: [Int]]()
        for (i, service) in s.services.enumerated() {
            for alias in LuluRouteDatabase.trainNames(service.train) { index[alias, default: []].append(i) }
        }
        let hit = Catalog(snapshot: s, indices: index); editions[file] = hit
        return hit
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
