import Foundation
import RailwayCore

extension ExperienceStore {
    /// For an otherwise unresolved *personal* journey. Resolve every interval, including
    /// those after a gap; leave uncertain alignments blank. Never updates passport records.
    func passportPartialRoute(_ journey: RailJourney, evidence ev: HistoricalPassengerRoutes.Evidence) async throws -> PassportRouteCoverage? {
        guard journey.isPersonalTravel, ev.table.serviceDate == journey.date, ev.table.stops.first?.station == journey.from,
              ev.table.stops.last?.station == journey.to,
              !LuluRouteDatabase.trainNames(journey.train).isDisjoint(with: ev.trainNumbers),
              ev.kilometres.count == ev.table.stops.count else { return nil }
        let atlas = NationalJourneyPaths.shared, current = library.lulu?.routing, edition = library.lulu?.edition ?? ""
        var numbered: (DatedServiceKey, HistoricalPassengerRoutes.Evidence, [String])?
        if let proof = try await historicalPassengerRoutes.serviceKey(ride: journey, history: ev),
           let (plan, dates) = try await library.archived.datedPlan(proof, current: current, edition: edition) {
            var timetable = proof.timetable; timetable.routing = plan
            let section = try timetable.passengerSection(from: journey.from, to: journey.to)
            guard let route = section.routing, ev.confirmsCorridor(route) else {
                throw DataError.invalid("同期经由与这段历史站序不符，暂不绘制")
            }
            numbered = (proof, try HistoricalPassengerRoutes.operatingEvidence(ev, table: section, plan: route), dates)
        }
        var intervals = [PassportRouteCoverage.Match]()
        for i in 0..<(ev.table.stops.count-1) {
            try Task.checkCancellation()
            do {
                let part = try ev.adjacentLeg(at:i)
                let points: [Coordinate], source: String
                if let (proof, operating, dates) = numbered {
                    let leg = try operating.adjacentLeg(at:i)
                    guard let plan = leg.table.routing,
                          let track = try await atlas.datedKeyJourney(leg, plan: plan, proof: proof) else {
                        throw DataError.invalid("有同期经由，尚无与该走向相符的连续轨迹")
                    }
                    try track.validate(for:part.table); points = track.legs[0]
                    source = "历史服务编号 \(proof.id) · 经由版次 \(dates.joined(separator:" / "))"
                } else if part.corridorDistance {
                    guard let (plan, dates) = try await library.archived.corroboratedPlan(for:part,current:current,currentEdition:edition),
                          part.confirmsCorridor(plan) else { throw DataError.invalid("历史经由尚未核实") }
                    let direct = try? await atlas.historicalJourney(part,plan:plan,requireProviderGeometry:true)
                    try Task.checkCancellation()
                    let track: RailTrackJourney?
                    if let direct { track = direct }
                    else { track = try await atlas.witnessedHistoricalJourney(part, plan:plan) }
                    guard let track else { throw DataError.invalid("缺少与经由相符的连续轨迹") }
                    try track.validate(for:part.table); points = track.legs[0]
                    source = "历史停站及路路通经由 · " + dates.joined(separator:" / ")
                } else {
                    let result = try await historicalPassengerLeg(part, current:current, edition:edition)
                    let track = RailTrackJourney.joinHistoricalLegs(part, legs:[result.points])
                    try track.validate(for:part.table); points = result.points
                    source = result.sources.isEmpty ? part.table.source.title : result.sources.sorted().joined(separator:" / ")
                }
                if i>0, case let .verified(incoming,previousSource)? = intervals.last,
                   let trimmed = await atlas.trimmedPassportArrival(incoming,departing:points,at:ev.table.stops[i].station,origin:ev.originDayForMatching) {
                    intervals[i-1] = .verified(trimmed.points,source:previousSource+"；"+trimmed.note)
                }
                intervals.append(.verified(points, source:source))
            } catch {
                try Task.checkCancellation()
                intervals.append(.unresolved(error.localizedDescription))
            }
        }
        // 仍未定的区段：用户在“参考径路”里选过的用那一条；否则从现行公开轨迹中按车型和计价里程自动选。
        // 有同期经由时只留经过其中间站所的轨迹。这些区段标为自动补全，不算核实。
        for i in intervals.indices {
            guard case .unresolved = intervals[i] else { continue }
            try Task.checkCancellation()
            let from = ev.table.stops[i].station, to = ev.table.stops[i+1].station
            let km = Double(ev.kilometres[i+1] - ev.kilometres[i])
            guard km > 0 else { continue }
            let plan = numbered.flatMap { (try? $0.1.adjacentLeg(at:i))?.table.routing }
            guard let options = try? await atlas.passportCandidates(from:from, to:to, kilometres:km, plan:plan),
                  !options.isEmpty else { continue }
            let saved = UserDefaults.standard.string(forKey:PassportMapChoices.key(journey.id, from, to)) ?? ""
            // 改选列表不按经由过滤；用户选过的那条即使不在过滤后的候选里也照用。
            let everything = plan == nil || saved.isEmpty ? options
                : (try? await atlas.passportCandidates(from:from, to:to, kilometres:km)) ?? options
            if let pick = everything.first(where:{ $0.id == saved }) {
                intervals[i] = .inferred(pick.points, source:"手动选定 · 现行公开轨迹约 \(Int(pick.kilometres.rounded())) km", manual:true, choice:pick.id, kilometres:km)
            } else if let pick = NationalJourneyPaths.preferredCandidate(options, train:journey.train) {
                let note = pick.fitsPlan == false ? "自动补全（未经过同期经由的中间站，仅示意）" : "自动补全"
                intervals[i] = .inferred(pick.points, source:"\(note) · \(NationalJourneyPaths.familyName(pick.mainFamilies))走廊 · 现行公开轨迹约 \(Int(pick.kilometres.rounded())) km", manual:false, choice:pick.id, kilometres:km)
            }
        }
        return try .init(stops:ev.table.stops.map(\.station), intervals:intervals)
    }
}
