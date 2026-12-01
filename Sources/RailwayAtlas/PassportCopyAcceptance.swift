import Foundation
import RailwayCore

/// Explicit smoke mode only. Uses a database in the supplied sandbox; never opens the user's passport.
@MainActor
enum PassportCopyAcceptance {
    private struct Receipt: Encodable {
        var rows = 0, personal = 0, ownerReview = 0, other = 0, allComplete = 0, personalComplete = 0
        var timetableOnly = 0, personalTimetableOnly = 0
        var preHistoryComplete = 0, unchanged = false, seconds = 0.0, sources = [String:Int]()
        var failures = [String:Int](), error: String?
    }
    static func run(_ model: ExperienceStore, at directory: URL) async {
        var report = Receipt()
        let start = Date()
        do {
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
                    guard track.serviceDate == ride.date, track.stations.first == ride.from, track.stations.last == ride.to,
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
                    let category = track.source.title.contains("历史排图") ? "archivedLulu" :
                        track.source.title.contains("历史") ? "historicalReconstruction" : "datedOrBundled"
                    report.sources[category,default:0] += 1
                } catch {
                    let s = error.localizedDescription
                    if let ev = try await model.historicalPassengerRoutes.evidence(for:ride) {
                        guard ev.table.serviceDate==ride.date,ev.table.stops.first?.station==ride.from,
                              ev.table.stops.last?.station==ride.to,(ev.kilometres.last ?? 0)>0 else {
                            throw DataError.invalid("历史站序与票面不符")
                        }
                        timetableOnlyIDs.insert(ride.id)
                    }
                    let category = s.contains("不同轨迹") || s.contains("不止一条") || s.contains("不同的区间") ? "ambiguousTrack" :
                        s.contains("轨迹") || s.contains("衔接") || s.contains("轨道") ? "geometry" :
                        s.contains("日期") || s.contains("经过") ? "datedTimetable" : "other"
                    report.failures[category,default:0] += 1
                }
            }
            let actual = try await PassportFootprint.load(rows,timetableEvidence:{
                try await model.historicalPassengerRoutes.evidence(for:$0)
            }) { ride in
                if let r = cached[ride.id] { return r }
                return try await model.passengerRoute(ride, allowNetwork: false)
            }
            let personalIDs=Set(rows.filter(\.isPersonalTravel).map(\.id))
            let personalPartial=Set(actual.missing.filter{$0.timetable != nil}.map(\.id))
            guard Set(actual.sections.map(\.id)) == completeIDs.intersection(personalIDs),
                  personalPartial==timetableOnlyIDs.intersection(personalIDs), timetableOnlyIDs.isDisjoint(with:completeIDs),
                  actual.sections.count + actual.missing.count == actual.confirmed.count else {
                throw DataError.invalid("足迹计数与逐条验收不符")
            }
            report.allComplete = completeIDs.count; report.personal = actual.confirmed.count
            report.timetableOnly=timetableOnlyIDs.count; report.personalTimetableOnly=personalPartial.count
            report.personalComplete = actual.sections.count
            report.ownerReview = rows.filter { $0.passengerOwner == .unknown }.count
            report.other = rows.filter { $0.passengerOwner == .other }.count
            report.unchanged = try Data(contentsOf:url) == before
            guard report.unchanged else { throw DataError.invalid("测试副本被改写") }
        } catch { report.error = error.localizedDescription }
        report.seconds = Date().timeIntervalSince(start)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        do { try encoder.encode(report).write(to:directory.appendingPathComponent("passport-copy-audit.json"),options:.atomic) }
        catch { print("无法保存隔离验收结果：\(error.localizedDescription)") }
    }
}
