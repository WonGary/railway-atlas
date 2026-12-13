import Foundation
import RailwayCore

extension ExperienceStore {
    func passportRiderRoute(_ ride:RailJourney) async throws -> PassportRouteCoverage? {
        guard ride.isPersonalTravel else {return nil}
        let id = UserDefaults.standard.string(forKey: PassportMapChoices.riderKey(ride)) ?? ""
        let result = try await NationalJourneyPaths.shared.passportRideOptions(ride)
        let manual = !id.isEmpty
        guard let pick = manual ? result.options.first(where: { $0.id == id }) : result.automatic else { return nil }
        var source = manual ? "本人按乘车记忆选定的参考径路" : result.reason
        if !manual, result.referenceStations.count > 2 {
            source += "。参考走向：" + result.referenceStations.joined(separator:" → ")
        }
        return try PassportRouteCoverage(stops:[ride.from,ride.to],intervals:[
            .inferred(pick.points,source:source,manual:manual,choice:pick.id,kilometres:nil)])
    }
    /// For an otherwise unresolved *personal* journey. Resolve every interval, including
    /// those after a gap; leave uncertain alignments blank. Never updates passport records.
    func passportPartialRoute(_ journey: RailJourney, evidence ev: HistoricalPassengerRoutes.Evidence) async throws -> PassportRouteCoverage? {
        guard journey.isPersonalTravel, ev.table.serviceDate == journey.date, ev.table.stops.first?.stationKey == RailStationCall.key(journey.from),
              ev.table.stops.last?.stationKey == RailStationCall.key(journey.to),
              !LuluRouteDatabase.trainNames(journey.train).isDisjoint(with: ev.trainNumbers),
              ev.table.stops.count >= 2,
              ev.kilometres.isEmpty || ev.kilometres.count == ev.table.stops.count else { return nil }
        let atlas = NationalJourneyPaths.shared, current = library.lulu?.routing, edition = library.lulu?.edition ?? ""
        var numbered: (DatedServiceKey, HistoricalPassengerRoutes.Evidence, [String])?
        if !ev.kilometres.isEmpty, !ev.referenceOnly, let proof = try await historicalPassengerRoutes.serviceKey(ride: journey, history: ev),
           let (plan, dates) = try await library.archived.datedPlan(proof, current: current, edition: edition) {
            var timetable = proof.timetable; timetable.routing = plan
            guard let range=timetable.passengerRange(for:journey) else {return nil}
            let section = try timetable.passengerSection(indices:range)
            guard let route = section.routing, ev.confirmsCorridor(route) else {
                throw DataError.invalid("同期经由与这段历史站序不符，暂不绘制")
            }
            numbered = (proof, try HistoricalPassengerRoutes.operatingEvidence(ev, table: section, plan: route), dates)
        }
        let serviceLines = ev.kilometres.isEmpty && !ev.referenceOnly ? try await atlas.sameServiceReference(ev) : nil
        var intervals = [PassportRouteCoverage.Match]()
        for i in 0..<(ev.table.stops.count-1) {
            try Task.checkCancellation()
            if ev.kilometres.isEmpty || ev.referenceOnly {
                let key=PassportMapChoices.key(journey.id,ev.table.stops[i].station,ev.table.stops[i+1].station)
                if let serviceLines, (UserDefaults.standard.string(forKey:key) ?? "").isEmpty {
                    intervals.append(.inferred(serviceLines[i],source:"同期停站及到发时刻与同号车地图相符，按参考轨迹估算",
                                               manual:false,choice:"same-service",kilometres:nil))
                    continue
                }
                intervals.append(.unresolved(ev.referenceOnly ? "历史版次间隔较长，可按已知行程核对参考径路。" : "已知停站，缺少同期区间里程。可手动选择参考径路。"))
                continue
            }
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
        var eligibleChoices = [Int:Set<String>]()
        for i in intervals.indices {
            guard case let .unresolved(reason) = intervals[i] else { continue }
            try Task.checkCancellation()
            let from = ev.table.stops[i].station, to = ev.table.stops[i+1].station
            let km = ev.kilometres.isEmpty ? nil : Double(ev.kilometres[i+1] - ev.kilometres[i])
            let saved = UserDefaults.standard.string(forKey:PassportMapChoices.key(journey.id, from, to)) ?? ""
            let plan = numbered.flatMap { (try? $0.1.adjacentLeg(at:i))?.table.routing }
            let options: [NationalJourneyPaths.MapAlternative]
            if let km {
                options = try await atlas.passportCandidates(from:from, to:to, kilometres:km, plan:plan)
            } else {
                options = try await atlas.mapAlternatives(from:from, to:to)
            }
            if plan != nil { eligibleChoices[i] = Set(options.filter { $0.fitsPlan != false }.map(\.id)) }
            let pick = saved.isEmpty ? NationalJourneyPaths.confidentCandidate(options, train:journey.train, hasMileage:km != nil)
                : NationalJourneyPaths.assignedCandidate(options, saved:saved, allowUnique:false)
            if let pick {
                let mode = saved.isEmpty ? (ev.referenceOnly ? "参考版停站及车型推算" : "按停站及车型推算") : "手动选定"
                intervals[i] = .inferred(pick.points, source:"\(mode) · 公开轨迹约 \(Int(pick.kilometres.rounded())) km", manual:!saved.isEmpty, choice:pick.id, kilometres:km)
            } else if options.count > 1 {
                intervals[i] = .unresolved("\(reason) 有 \(options.count) 条参考走向，请核对后选择。")
            }
        }
        var result = try PassportRouteCoverage(stops:ev.table.stops.map(\.station), intervals:intervals)
        result.eligibleChoices = eligibleChoices
        return result
    }
}
