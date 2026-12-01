import Foundation
import RailwayCore

// Uses installed geometry and validated release models; never writes to the live passport.
struct AtlasIndex: Decodable { let edition: String; let groups: [String:String]; let calendars: [[String]] }
struct AtlasGroup: Decodable {
    struct Row: Decodable { let id: String; let c: Int; let s: [[Int?]] }
    let trains: [String:[Row]]
}
func dashed(_ s: String) -> String { "\(s.prefix(4))-\(s.dropFirst(4).prefix(2))-\(s.suffix(2))" }
func category(_ s: String) -> String {
    if s.contains("缺少连续轨迹") { return "missing_geometry" }
    if s.contains("衔接") { return "discontinuous" }
    if s.contains("多个") { return "ambiguous" }
    if s.contains("所填起终点") { return "no_dated_timetable" }
    if s.contains("轨迹") || s.contains("径路") { return "unresolved_route" }
    return s
}
func writeResult(_ obj: Any,_ url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys])
    try data.write(to:url,options:[.atomic])
}
@main struct RouteAudit {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 6 else { throw DataError.invalid("mode paths-directory lulu.json passport.railwaydb output.json") }
        let directory = URL(fileURLWithPath: args[2]), atlas = NationalJourneyPaths(directory: directory)
        let out = URL(fileURLWithPath: args[5]), start = Date()
        let ix = try JSONDecoder().decode(AtlasIndex.self,from:Data(contentsOf:directory.appendingPathComponent("index.json")))
        var totals:[String:Int]=[:], examples:[[String:Any]]=[]
        if args[1] == "national" {
            var numbers=Set<String>(), variants=Set<String>(), enumerated=0, plannedLegs=0, verifiedLegs=0
            for (group,file) in ix.groups.sorted(by:{$0.key<$1.key}) {
                let batch=try JSONDecoder().decode(AtlasGroup.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
                for (train,rows) in batch.trains {
                    numbers.insert(train)
                    for row in rows {
                        enumerated += 1; plannedLegs += row.s.count-1
                        variants.insert(row.id)
                        guard ix.calendars.indices.contains(row.c),let day=ix.calendars[row.c].first else {
                            totals["no_calendar",default:0]+=1; continue
                        }
                        do {
                            let (tt,r)=try await atlas.relaySection(train:train,origin:dashed(day),trip:row.id,
                                                                    indices:0...(row.s.count-1))
                            try r.validate(for:tt)
                            guard r.legs.count == row.s.count-1 else { throw DataError.invalid("leg count mismatch") }
                            verifiedLegs += r.legs.count
                            totals["complete",default:0]+=1
                        } catch {
                            let reason=category(error.localizedDescription)
                            totals[reason,default:0]+=1
                            examples.append(["train":train,"trip":row.id,"date":dashed(day),"bucket":group,"reason":error.localizedDescription])
                        }
                    }
                }
            }
            try writeResult(["mode":"national","edition":ix.edition,"buckets":ix.groups.count,"primaryNumbers":numbers.count,
                "rows":enumerated,"distinctTrips":variants.count,"plannedLegs":plannedLegs,"completeTripLegs":verifiedLegs,
                "counts":totals,"failures":examples,"seconds":Date().timeIntervalSince(start)],out)
        } else if args[1]=="convert" {
            let input=URL(fileURLWithPath:args[3])
            let files=try FileManager.default.contentsOfDirectory(at:input,includingPropertiesForKeys:nil)
            var data=[String:Data]()
            for f in files {data[f.lastPathComponent]=try Data(contentsOf:f)}
            let snap=try LuluTimetableSnapshot.decodeResources(data,retrievedOn:"2026-12-01")
            try JSONEncoder().encode(snap).write(to:out,options:.atomic)
            print(snap.edition,snap.services.count,snap.routing?.routes.count ?? 0)
        } else if args[1]=="lulu-all" {
            let lulu=try LuluTimetableSnapshot.read(Data(contentsOf:URL(fileURLWithPath:args[3])))
            var counter=0
            for s in lulu.services {
                let date=min(max(ix.edition,s.validFrom),s.validThrough)
                do {
                    let t=try lulu.timetable(s,on:date)
                    guard let r=try await atlas.journey(t) else{throw DataError.invalid(t.routingIssue ?? "无连续径路")}
                    try r.validate(for:t);totals["complete",default:0]+=1
                } catch {
                    totals[category(error.localizedDescription),default:0]+=1
                    examples.append(["train":s.train,"id":s.id,"date":date,"error":error.localizedDescription])
                }
                counter+=1
                if counter%2000==0 {FileHandle.standardError.write(Data("checked \(counter)/\(lulu.services.count)\n".utf8))}
            }
            try writeResult(["mode":"lulu-all","edition":lulu.edition,"services":lulu.services.count,"counts":totals,
                             "distinctTrainLabels":Set(lulu.services.map(\.train)).count,"failures":examples,
                             "seconds":Date().timeIntervalSince(start)],out)
        } else {
            let lulu=try LuluTimetableSnapshot.read(Data(contentsOf:URL(fileURLWithPath:args[3])))
            let archive=try RailwayPassportDatabase.readJourneys(at: URL(fileURLWithPath:args[4]))
            let bundled=(try? RailExperienceCatalog.timetables()) ?? []
            let tracks=(try? RailTrackJourney.bundled()) ?? []
            let byNumber=Dictionary(grouping:lulu.services.flatMap { s in LuluRouteDatabase.trainNames(s.train).map{($0,s.id)} },by:{$0.0})
            let byID=Dictionary(uniqueKeysWithValues:lulu.services.map {($0.id,$0)})
            let hist=HistoricalPassengerRoutes(directory:URL(fileURLWithPath:ProcessInfo.processInfo.environment["RA_HISTORY"] ?? "/dev/null"))
            for j in archive where j.status == .travelled {
                let names=LuluRouteDatabase.trainNames(j.train)
                func matches(_ t:RailTimetable) -> Bool {
                    guard !names.isDisjoint(with:LuluRouteDatabase.trainNames(t.train)),
                          let a=t.stops.firstIndex(where:{$0.station==j.from}),let b=t.stops.lastIndex(where:{$0.station==j.to}),a<b,
                          let d=t.stops[a].departure,RailCivilDate.addingDays(d/1440,to:t.serviceDate)==j.date else { return false }
                    return j.departure.isEmpty || RailCivilDate.minute(j.departure)==d%1440
                }
                var source="", reason="", ok=false
                do {
                    var t:RailTimetable?
                    if let own=j.timetable,matches(own) {t=own;source="passport"}
                    let known=bundled.filter(matches)
                    if t == nil && known.count==1 {t=known[0];source="bundled"}
                    if t == nil {
                        var options:[RailTimetable]=[]
                        for id in Set(names.flatMap {byNumber[$0]?.map(\.1) ?? []}) {
                            guard let s=byID[id],let a=s.stops.firstIndex(where:{$0.station==j.from}),let d=s.stops[a].departure,
                                  let origin=RailCivilDate.addingDays(-d/1440,to:j.date),s.validFrom<=origin,origin<=s.validThrough,
                                  let raw=try? s.timetable(on:origin,edition:lulu.edition),matches(raw) else {continue}
                            options.append(try lulu.timetable(s,on:origin))
                        }
                        if options.count==1 {t=options[0];source="lulu"}
                    }
                    if t == nil {t=try await atlas.timetable(train:j.train,date:j.date,from:j.from,to:j.to,boarding:true,departure:j.departure);source="national"}
                    guard let t else {throw DataError.invalid("该日期车次没有依次经过所填起终点")}
                    let part=try t.passengerSection(from:j.from,to:j.to)
                    let r:RailTrackJourney
                    if t.routing == nil,t.routingIssue == nil,let prior=tracks.first(where:{$0.train==t.train && $0.serviceDate==t.serviceDate && $0.stations==t.stops.map(\.station)}) {
                        var cut=try prior.slice(from:j.from,to:j.to);cut.serviceDate=part.serviceDate;r=cut
                    } else if let route=try await atlas.journey(t,from:j.from,to:j.to) { r=route }
                    else {throw DataError.invalid(t.routingIssue ?? "缺少连续轨迹")}
                    try r.validate(for:part);ok=true
                } catch {
                    reason=error.localizedDescription
                    if args[1]=="repair" {
                        do {
                            if let e=try await hist.evidence(for:j) {
                                source="history"
                                if let r=try await atlas.historicalJourney(e,topology:lulu.routing,edition:lulu.edition) {
                                    try r.validate(for:e.table)
                                    guard r.stations.first==j.from,r.stations.last==j.to,r.serviceDate==j.date else {throw DataError.invalid("票面区间不一致")}
                                    source=r.source.note.contains("逐段里程") ? "historical-plan":"historical-shape";ok=true;reason=""
                                } else {reason="历史站序里程已匹配，但缺少连续轨迹"}
                            }
                        } catch {reason=error.localizedDescription}
                    }
                }
                totals[ok ? "complete":category(reason),default:0]+=1
                // Private sidecar only; excludes ticket fields, notes, seat, fare, passenger, and date in stdout.
                examples.append(["id":j.id.uuidString,"source":source,"ok":ok,"reason":reason])
            }
            try writeResult(["mode":"passport","records":archive.count,"counts":totals,"rows":examples,"seconds":Date().timeIntervalSince(start)],out)
        }
        print(args[1],totals.sorted(by:{$0.key<$1.key}),String(format:"%.2f s",Date().timeIntervalSince(start)))
    }
}
