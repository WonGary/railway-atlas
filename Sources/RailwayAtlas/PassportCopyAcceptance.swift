import Foundation
import RailwayCore

/// Explicit smoke mode only. Uses a database in the supplied sandbox; never opens the user's passport.
@MainActor
enum PassportCopyAcceptance {
    private struct Receipt: Encodable {
        var rows = 0, personal = 0, ownerReview = 0, other = 0, allComplete = 0, personalComplete = 0
        var timetableOnly = 0, personalTimetableOnly = 0, timetableWithoutDistance = 0, noDatedTimetable = 0
        var preHistoryComplete = 0, unchanged = false, seconds = 0.0, sources = [String:Int]()
        var partialReviewed = 0, partialWithTrack = 0, partialIntervals = 0, verifiedIntervals = 0
        var gapIntervals = 0, brokenJoins = 0, partialIssues = 0, partialBoundaryChecks = 0
        var assembled = 0, autoCompleted = 0, autoIntervals = 0, autoManual = 0, autoKilometres = 0
        var wholeRideEstimates = 0, wholeRideManual = 0, missingDated = 0, missingReference = 0, missingTimetable = 0
        var failures = [String:Int](), error: String?
    }
    static func run(_ model: ExperienceStore, at directory: URL) async {
        var report = Receipt()
        let start = Date()
        do {
            // Explicit local QA only. The ordinary receipt contains counts, never personal rows.
            let root = directory.resolvingSymlinksInPath().standardizedFileURL
            let temporary=URL(fileURLWithPath:"/private/tmp",isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
            let detail = CommandLine.arguments.contains("--passport-local-diagnostics") && root.path.hasPrefix(temporary.path+"/") &&
                ((try? FileManager.default.attributesOfItem(atPath:root.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700)
            struct Leg:Encodable {var from:String,to:String,km:Int?,reason:String}
            struct Span:Encodable {var from:String,to:String,count:Int}
            struct Entry:Encodable {var id:UUID,complete:Bool,reason:String?,legs:[Leg];var spans:[Span]=[],joins:[String]=[];var coverageIssue:String?;var auto:[Leg]=[];var included=false;var hasTimetable=false;var referenceOnly=false}
            var entries=[Entry]()
            let url = directory.appendingPathComponent("passport/railway-atlas-passport.railwaydb")
            let before = try Data(contentsOf: url)
            let rows = try RailwayPassportDatabase.readJourneys(at: url)
            guard !rows.isEmpty else { throw DataError.invalid("隔离目录缺少测试护照") }
            report.rows = rows.count
            await model.load()
            var completeIDs = Set<UUID>()
            var timetableOnlyIDs = Set<UUID>()
            var cached = [UUID: RailTrackJourney]()
            for ride in rows {
                try Task.checkCancellation()
                if (try? await model.currentPassengerRoute(ride, allowNetwork: false, retryMissing: false)) != nil { report.preHistoryComplete += 1 }
                do {
                    let track = try await model.passengerRoute(ride, allowNetwork: false)
                    guard track.serviceDate == ride.date, track.stations.first.map(RailStationCall.key) == RailStationCall.key(ride.from),
                          track.stations.last.map(RailStationCall.key) == RailStationCall.key(ride.to),
                          !LuluRouteDatabase.trainNames(track.train).isDisjoint(with: LuluRouteDatabase.trainNames(ride.train)),
                          !track.legs.isEmpty, track.legs.count + 1 == track.stations.count, track.distance > 0 else {
                        throw DataError.invalid("车次、乘车日或所选区间不符")
                    }
                    for (i,leg) in track.legs.enumerated() {
                        guard leg.count >= 2, leg.allSatisfy(\.isValid),
                              zip(leg, leg.dropFirst()).allSatisfy({ RailTrackJourney.metres($0,$1) < 2_000 }),
                              i == 0 || RailTrackJourney.metres(track.legs[i-1].last!,leg[0]) <= 120 else {
                            throw DataError.invalid("复核时发现轨迹不连续")
                        }
                    }
                    completeIDs.insert(ride.id); cached[ride.id] = track
                    if detail {entries.append(.init(id:ride.id,complete:true,reason:nil,legs:[]))}
                    let category = track.source.title.contains("历史排图") ? "archivedLulu" :
                        track.source.title.contains("历史") ? "historicalReconstruction" : "datedOrBundled"
                    report.sources[category,default:0] += 1
                } catch {
                    let s = error.localizedDescription
                    if let ev = try await model.historicalPassengerRoutes.evidence(for:ride) {
                        guard ev.table.serviceDate==ride.date,ev.table.stops.first?.stationKey==RailStationCall.key(ride.from),
                              ev.table.stops.last?.stationKey==RailStationCall.key(ride.to),
                              ev.kilometres.isEmpty || (ev.kilometres.count==ev.table.stops.count && (ev.kilometres.last ?? 0)>0) else {
                            throw DataError.invalid("历史站序与票面不符")
                        }
                        timetableOnlyIDs.insert(ride.id)
                        if ev.kilometres.isEmpty {report.timetableWithoutDistance+=1}
                    } else {report.noDatedTimetable+=1}
                    if detail {entries.append(.init(id:ride.id,complete:false,reason:s,legs:[]))}
                    let category = s.contains("不同轨迹") || s.contains("不止一条") || s.contains("不同的区间") ? "ambiguousTrack" :
                        s.contains("轨迹") || s.contains("衔接") || s.contains("轨道") ? "geometry" :
                        s.contains("日期") || s.contains("经过") ? "datedTimetable" : "other"
                    report.failures[category,default:0] += 1
                }
            }
            let actual = try await PassportFootprint.load(rows,timetableEvidence:{
                try await model.historicalPassengerRoutes.evidence(for:$0)
            },partialRoute:{ ride, history in
                guard ride.isPersonalTravel else { throw DataError.invalid("给别人兑换或归属待核的记录进入本人足迹") }
                return try await model.passportPartialRoute(ride,evidence:history)
            }, riderRoute:{ try await model.passportRiderRoute($0) }) { ride in
                if let r = cached[ride.id] { return r }
                return try await model.passengerRoute(ride, allowNetwork: false)
            }
            let personalIDs=Set(rows.filter(\.isPersonalTravel).map(\.id))
            let personalPartial=Set(actual.missing.filter{$0.timetable != nil}.map(\.id))
            let completeMetres=personalIDs.compactMap {cached[$0]?.distance}.reduce(0,+)
            // 逐段拼成的行程（含自动补全）单独计数，不混入整段核实的里程。
            let whole=actual.sections.filter{!$0.assembled}, joined=actual.sections.filter(\.assembled)
            let joinedIDs=Set(joined.filter { !$0.usesWholeRideChoice }.map(\.id))
            guard Set(whole.map(\.id)) == completeIDs.intersection(personalIDs),
                  abs(completeMetres-whole.reduce(0){$0+$1.metres})<0.01,
                  personalPartial.union(joinedIDs)==timetableOnlyIDs.intersection(personalIDs), personalPartial.isDisjoint(with:joinedIDs),
                  timetableOnlyIDs.isDisjoint(with:completeIDs),
                  actual.sections.count + actual.missing.count == actual.confirmed.count else {
                throw DataError.invalid("足迹计数与逐条验收不符")
            }
            for section in joined {
                guard section.legs.count >= 1, section.metres > 0, section.inferredMetres <= section.metres + 0.01 else {
                    throw DataError.invalid("拼成的足迹缺少区段或里程")
                }
                if !section.inferred.isEmpty {report.autoCompleted+=1}
                if section.usesWholeRideChoice {
                    guard section.inferred.count == 1, !timetableOnlyIDs.contains(section.id) else {
                        throw DataError.invalid("缺当期时刻的整程估算与站序证据不符")
                    }
                    if section.inferred[0].manual { report.wholeRideManual += 1 } else { report.wholeRideEstimates += 1 }
                }
                report.autoIntervals+=section.inferred.count
                report.autoManual+=section.inferred.filter(\.manual).count
                if detail, let index=entries.firstIndex(where:{$0.id==section.id}) {
                    entries[index].auto=section.inferred.map{Leg(from:$0.from,to:$0.to,km:$0.kilometres.map(Int.init),reason:$0.source)}
                }
            }
            report.assembled=joined.count
            report.autoKilometres=Int((joined.reduce(0){$0+$1.inferredMetres}/1000).rounded())
            for item in actual.missing {
                if let ev=item.timetable {
                    if ev.referenceOnly { report.missingReference+=1 } else { report.missingDated+=1 }
                } else { report.missingTimetable+=1 }
                let index = detail ? entries.firstIndex(where:{$0.id==item.id}) : nil
                if let issue=item.coverageIssue {
                    report.partialIssues+=1
                    if let index { entries[index].coverageIssue=issue }
                }
                guard let c=item.coverage else { continue }
                guard let ev=item.timetable, c.total==ev.table.stops.count-1, c.matched+c.gaps.count+c.inferred.count==c.total,
                      c.runs.allSatisfy({ r in r.from==ev.table.stops[r.id].station && r.to==ev.table.stops[r.id+r.count].station }),
                      c.gaps.allSatisfy({ g in g.from==ev.table.stops[g.id].station && g.to==ev.table.stops[g.id+1].station }) else {
                    throw DataError.invalid("分段地图与实际历史停站不一致")
                }
                report.partialReviewed+=1; report.partialIntervals+=c.total; report.verifiedIntervals+=c.matched
                report.gapIntervals+=c.gaps.count; report.brokenJoins+=c.brokenJoins.count
                if c.matched>0 {report.partialWithTrack+=1}
                if let index {
                    entries[index].spans=c.runs.map{Span(from:$0.from,to:$0.to,count:$0.count)}
                    entries[index].joins=c.brokenJoins
                    entries[index].legs=c.gaps.map{Leg(from:$0.from,to:$0.to,km:ev.kilometres.indices.contains($0.id+1) ? ev.kilometres[$0.id+1]-ev.kilometres[$0.id] : nil,reason:$0.reason)}
                }
            }
            if let sample=actual.missing.first(where:{$0.timetable != nil}),let ev=sample.timetable {
                report.partialBoundaryChecks=try await PassportPartialValidation.run(journey:sample.journey,history:ev,model:model)
            }
            report.allComplete = completeIDs.count; report.personal = actual.confirmed.count
            report.timetableOnly=timetableOnlyIDs.count; report.personalTimetableOnly=personalPartial.count
            report.personalComplete = actual.sections.count
            report.ownerReview = rows.filter { $0.passengerOwner == .unknown }.count
            report.other = rows.filter { $0.passengerOwner == .other }.count
            report.unchanged = try Data(contentsOf:url) == before
            guard report.unchanged else { throw DataError.invalid("测试副本被改写") }
            #if os(macOS)
            if detail && CommandLine.arguments.contains("--passport-partial-preview") {
                try PassportPartialValidation.captureSynthetic(at:root)
            }
            #endif
            if detail {
                let byID=Dictionary(uniqueKeysWithValues:actual.missing.map{($0.id,$0)})
                let onMap=Set(actual.sections.map(\.id))
                for i in entries.indices {
                    entries[i].included=onMap.contains(entries[i].id)
                    let row=byID[entries[i].id]
                    entries[i].hasTimetable=row?.timetable != nil
                    entries[i].referenceOnly=row?.timetable?.referenceOnly ?? false
                }
                let file=root.appendingPathComponent("local-route-inspection.json")
                try JSONEncoder().encode(entries).write(to:file,options:.withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            }
        } catch { report.error = error.localizedDescription }
        report.seconds = Date().timeIntervalSince(start)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        do { try encoder.encode(report).write(to:directory.appendingPathComponent("passport-copy-audit.json"),options:.atomic) }
        catch { print("无法保存隔离验收结果：\(error.localizedDescription)") }
    }
}
