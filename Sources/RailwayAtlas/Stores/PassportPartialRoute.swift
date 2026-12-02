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
        return try .init(stops:ev.table.stops.map(\.station), intervals:intervals)
    }
}
