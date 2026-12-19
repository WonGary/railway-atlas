import Foundation
import RailwayCore

extension ExperienceStore {
    func prepareRoute(_ input: RailTimetable, allowNetwork: Bool = true, retryMissing: Bool = false) async throws -> RailTrackJourney {
        let online = allowNetwork && map?.mapMode != .offline
        try Task.checkCancellation()
        let timetable = try await routedTimetable(input, allowNetwork: online && retryMissing)
        // Keep a verified offline fallback when the additional routing has no geometry.
        let known = input.routing == nil && input.routingIssue == nil ? trackJourneys.first(where: {
            $0.train == input.train && $0.serviceDate == input.serviceDate && $0.stations == input.stops.map(\.station)
        }) : nil
        if timetable.routing == nil,let known {try known.validate(for:input);return known}
        do {
            if let result = try await NationalJourneyPaths.shared.journey(timetable) { return result }
        } catch {
            try Task.checkCancellation()
            if let saved = await routeRepository.savedRoute(timetable) { return saved }
        }
        if !retryMissing,let known {try known.validate(for:input);return known}
        if !retryMissing {
            if let saved = await routeRepository.savedRoute(timetable) { return saved }
            if let local = try? await routeRepository.route(timetable, allowNetwork:false) { return local }
            try Task.checkCancellation()
            throw DataError.invalid("这份时刻表还没有连续轨迹。可用「重新匹配」从地图补查。")
        }
        let result = try await routeRepository.route(timetable, allowNetwork: online)
        try Task.checkCancellation()
        return result
    }

    func routedTimetable(_ input: RailTimetable, allowNetwork: Bool) async throws -> RailTimetable {
        var timetable = input
        if timetable.routing == nil, timetable.routingIssue == nil, !timetable.id.hasPrefix("national:") {
            if library.lulu?.routing == nil, library.lulu != nil, allowNetwork { await library.synchronizeLulu() }
            if let lulu = library.lulu {
                if let plan=lulu.playbackPlan(for:input) { timetable.routing=plan;return timetable }
                let variants = lulu.services.filter {
                    $0.train == input.train && $0.validFrom <= input.serviceDate && input.serviceDate <= $0.validThrough
                        && $0.stops == input.stops
                }
                if variants.count == 1 {
                    let enriched = try lulu.timetable(variants[0], on: input.serviceDate)
                    timetable.routing = enriched.routing
                    timetable.routingIssue = enriched.routingIssue
                }
            }
        }
        try Task.checkCancellation()
        return timetable
    }

    func timetable(for journey: RailJourney) throws -> RailTimetable {
        guard journey.validationMessage == nil, !journey.train.isEmpty else {
            throw DataError.invalid(journey.validationMessage ?? "请填写车次，才能确定乘车径路")
        }
        func matches(_ train: RailTimetable) -> Bool {
            !LuluRouteDatabase.trainNames(train.train).isDisjoint(with: LuluRouteDatabase.trainNames(journey.train)) &&
                train.passengerRange(for: journey) != nil
        }
        if let saved = journey.timetable, matches(saved) { try saved.validate(); return saved }
        let saved = timetables.filter(matches)
        if saved.count == 1 { return saved[0] }
        guard let lulu = library.lulu else { throw DataError.invalid("请先同步路路通离线库，或选择已有的日期车次") }
        let names = LuluRouteDatabase.trainNames(journey.train)
        var results: [RailTimetable] = []
        let query = try DatedTrainQuery(train: journey.train, day: journey.date, boardingAt: journey.from)
        for service in lulu.services where !LuluRouteDatabase.trainNames(service.train).isDisjoint(with: names) {
            for origin in query.originDays(for: service.stops) where service.validFrom <= origin && origin <= service.validThrough {
            let candidate = try service.timetable(on: origin, edition: lulu.edition, retrievedOn: lulu.retrievedOn)
            if matches(candidate) { results.append(try lulu.timetable(service, on: origin)) }
            }
        }
        guard results.count == 1 else {
            throw DataError.invalid(results.isEmpty ? "该日期车次没有依次经过所填起终点，请核对日期、站名和发车时间"
                                   : "该车次有多个时刻版本，请从离线库明确选择后再绘制")
        }
        return results[0]
    }

    func passengerRoute(_ journey: RailJourney, allowNetwork: Bool = true, retryMissing: Bool = false) async throws -> RailTrackJourney {
        do {return try await currentPassengerRoute(journey,allowNetwork:allowNetwork,retryMissing:retryMissing)}
        catch {
            try Task.checkCancellation()
            let original=error
            let dated=try await library.archived.timetables(for:journey)
            guard dated.count<2 else {throw DataError.invalid("该日期有不同的路路通历史排图，无法确定轨迹")}
            if let train=dated.first, let range=train.passengerRange(for:journey),
               var r=try? await NationalJourneyPaths.shared.journey(train,indices:range) {
                r.source.title = "历史排图 · " + train.source.title
                r.source.note+=" 时刻来自 "+train.source.title+"。按排图重建，非当天实测。"
                return r
            }
            guard let ev=try await historicalPassengerRoutes.evidence(for:journey) else {throw original}
            guard !ev.referenceOnly else { throw DataError.invalid("已找到历史参考版次，缺少能确认乘车当日走向的排图。") }
            guard ev.kilometres.count==ev.table.stops.count else {
                throw DataError.invalid("已查到乘车日停站，缺少独立的区间里程，暂不能核验轨迹")
            }
            let current=library.lulu?.routing, edition=library.lulu?.edition ?? ""
            if ev.corridorDistance {
                guard let (plan,editions)=try await library.archived.corroboratedPlan(for:ev,current:current,currentEdition:edition),
                      ev.confirmsCorridor(plan) else {
                    throw DataError.invalid("历史停站和经由参考里程已核对，仍缺与经由吻合的连续轨迹")
                }
                let atlas=NationalJourneyPaths.shared
                let old=try? await atlas.historicalJourney(ev,plan:plan,requireProviderGeometry:true)
                try Task.checkCancellation()
                let matched:RailTrackJourney?
                if let old {matched=old} else {matched=try await atlas.witnessedHistoricalJourney(ev,plan:plan)}
                guard var track=matched else {throw DataError.invalid("已核对经由参考里程，仍缺少经由一致的连续轨迹")}
                track.source.note+=" 路路通经由另经 \(editions.joined(separator:" / ")) 复核。"
                try track.validate(for:ev.table)
                return track
            }
            do {
                let primary=try current?.historicalSection(train:ev.routingTrain,stations:ev.table.stops.map(\.station),
                                                          kilometres:ev.kilometres,edition:edition)
                if let found=try await NationalJourneyPaths.shared.historicalJourney(ev,plan:primary) {return found}
            } catch {try Task.checkCancellation()}
            do {
                if let (plan,versions)=try await library.archived.corroboratedPlan(for:ev,current:current,currentEdition:edition),
                   var found=try await NationalJourneyPaths.shared.historicalJourney(ev,plan:plan) {
                    found.source.note+=" 同号车的经由、站序和里程另经路路通 \(versions.joined(separator:" / ")) 核对。"
                    return found
                }
            } catch {try Task.checkCancellation()}
            do {return try await segmentedHistoricalRoute(ev,current:current,edition:edition)}
            catch {
                try Task.checkCancellation()
                let previous=error
                if let proof=try await historicalPassengerRoutes.serviceKey(ride:journey,history:ev),
                   let (plan,editions)=try await library.archived.datedPlan(proof,current:current,edition:edition) {
                    var t=proof.timetable;t.routing=plan
                    guard let range=t.passengerRange(for:journey) else {throw previous}
                    let section=try t.passengerSection(indices:range)
                    guard let part=section.routing else{throw previous}
                    let evidence=try HistoricalPassengerRoutes.operatingEvidence(ev,table:section,plan:part)
                    let atlas=NationalJourneyPaths.shared
                    if var drawn=try await atlas.datedKeyJourney(evidence,plan:part,proof:proof) {
                        drawn.source.title="历史服务编号 · "+proof.id
                        drawn.source.note=ev.table.source.note+" 按始发日 "+proof.origin+"、全程停站和到发时刻匹配服务编号 "+proof.id
                            + "。同期 CRTransfer："+proof.witnesses.joined(separator:" / ")+"；完整经由与路路通 "+editions.joined(separator:" / ")
                            + " 一致。地图按轨迹量距；路路通线路里程与客运计价里程分别保留。"
                            + (drawn.source.note.hasPrefix("部分区段采用") ? drawn.source.note : "")
                            + "历史重建不表示当天的具体股道或站台。"
                        try drawn.validate(for:ev.table)
                        return drawn
                    }
                    throw DataError.invalid("已核对完整服务编号和历史经由，仍缺与该线路一致的连续轨迹")
                }
                throw previous
            }
        }
    }

    private func segmentedHistoricalRoute(_ ev:HistoricalPassengerRoutes.Evidence,current:LuluRouteDatabase?,edition:String) async throws -> RailTrackJourney {
        var all=[[Coordinate]](),witnesses=Set<String>(),usedStation=false,cutNotes=Set<String>()
        for i in 0..<(ev.table.stops.count-1) {
            try Task.checkCancellation()
            let result=try await historicalPassengerLeg(ev.adjacentLeg(at:i),current:current,edition:edition)
            // Whole-route successes are counted as verified by the passport. Preserve other-service
            // witnesses in the partial resolver, where each interval has its own evidence class.
            guard !result.common else { throw DataError.invalid("该段只有其他客车的经由，分段显示为参考。") }
            if let prior=all.last,let trimmed=await NationalJourneyPaths.shared.trimmedPassportArrival(prior,departing:result.points,at:ev.table.stops[i].station,origin:ev.originDayForMatching) {
                all[i-1]=trimmed.points;cutNotes.insert(trimmed.note)
            }
            all.append(result.points);witnesses.formUnion(result.sources)
            usedStation = usedStation || result.station
        }
        var route=RailTrackJourney.joinHistoricalLegs(ev,legs:all)
        route.source.note+=" 分段核对历史停站、方向和计价里程，并检查相邻站内轨迹是否衔接。地图按轨迹量距，计价里程另列。"
        if usedStation {route.source.note+=" 已比对站外轨迹；所示接入线不能确定当时的站台。"}
        for note in cutNotes.sorted() {route.source.note+=" "+note}
        if !witnesses.isEmpty {route.source.note+=" 经由版次："+witnesses.sorted().joined(separator:" / ")+"。"}
        try route.validate(for:ev.table)
        return route
    }

    /// The copy audit calls this same resolver. It may inspect later legs after a failure
    /// but never publishes a partial or discontinuous ride as complete.
    func historicalPassengerLeg(_ leg:HistoricalPassengerRoutes.Evidence,current:LuluRouteDatabase?,edition:String) async throws
        -> (points:[Coordinate],sources:Set<String>,common:Bool,station:Bool) {
            let atlas=NationalJourneyPaths.shared,a=leg.table.stops[0].station,b=leg.table.stops[1].station
            var witnesses=Set<String>(),usedCommon=false
            if let r=try await atlas.historicalRailFerry(leg) {
                return (r.legs[0],["2026-03-20 / 03-28 两版排图、路路通经由和开行日历已核对。湛江西至海口含粤海铁路轮渡，海段按 3 月 1 日与 4 月 1 日相同的 OSM 航线绘制（© OpenStreetMap contributors，ODbL；陆段 GTFS：Jeremy Gao，CC BY 4.0）。不是当天船舶的实测轨迹"],false,false)
            }
            if let (p,versions)=try await historicalPassengerRoutes.bracketedPlan(for:leg,rejectConflicts:true) {
                // Both contemporary timetables and their corresponding topologies must agree.
                // Do not use a present-day competing alignment if that earlier route has no geometry.
                if let r=try await atlas.witnessedHistoricalJourney(leg,plan:p) {
                    try r.validate(for:leg.table)
                    return (r.legs[0],Set(versions.map{"CRTransfer "+$0}),false,false)
                }
                if let r=try? await atlas.historicalJourney(leg,plan:p,requireProviderGeometry:true) {
                    try r.validate(for:leg.table)
                    return (r.legs[0],Set(versions.map{"CRTransfer "+$0}),false,r.source.note.contains("已比对站外轨迹"))
                }
                try Task.checkCancellation()
                throw DataError.invalid("已核对前后两版同期经由，缺少该走向的连续轨迹：\(a) → \(b)")
            }
            let numbered:(LuluRoutePlan,[String])?
            do {numbered=try await library.archived.corroboratedPlan(for:leg,current:current,currentEdition:edition)}
            catch {
                try Task.checkCancellation()
                if let (p,days)=try await library.archived.mappedWestPlan(for:leg,current:current,edition:edition),
                   let route=try await atlas.witnessedHistoricalJourney(leg,plan:p) {
                    try route.validate(for:leg.table)
                    return (route.legs[0],Set(days+["西长线：原始 GTFS 轨迹与分期 OSM 正线核对，站内股道未定"]),false,false)
                }
                throw DataError.invalid("\(a) → \(b)："+error.localizedDescription)
            }
            // A numbered source with contradicting versions is never overruled by another train.
            var drawn:RailTrackJourney?, failure:Error?
            do {drawn=try await atlas.historicalJourney(leg,plan:numbered?.0)}
            catch {try Task.checkCancellation();failure=error}
            if drawn == nil {
                if let (p,days)=numbered {
                    drawn=try await atlas.witnessedHistoricalJourney(leg,plan:p)
                    if drawn==nil,let mapped=try await atlas.mappedHistoricalLeg(leg,plan:p,corroboratedBy:days) {
                        drawn=mapped;witnesses.insert(mapped.source.note)
                    }
                    witnesses.formUnion(days)
                } else {
                    let shared:(LuluRoutePlan,[String])?
                    do {shared=try await library.archived.commonPlan(from:a,to:b,km:leg.kilometres[1])}
                    catch {try Task.checkCancellation();throw DataError.invalid("\(a) → \(b)："+error.localizedDescription)}
                    if let (p,days)=shared {
                        do {drawn=try await atlas.historicalJourney(leg,plan:p,requireProviderGeometry:true)}
                        catch {try Task.checkCancellation();failure=error}
                        if drawn==nil {drawn=try await atlas.witnessedHistoricalJourney(leg,plan:p)}
                        if drawn==nil,let mapped=try await atlas.mappedHistoricalLeg(leg,plan:p,corroboratedBy:days) {
                            drawn=mapped;witnesses.insert(mapped.source.note)
                        }
                        witnesses.formUnion(days);usedCommon=true
                    }
                }
            } else if let numbered {witnesses.formUnion(numbered.1)}
            guard let drawn,drawn.legs.count==1 else {throw failure ?? DataError.invalid("缺少连续轨迹：\(a) → \(b)")}
            try drawn.validate(for:leg.table)
            return (drawn.legs[0],witnesses,usedCommon,drawn.source.note.contains("已比对站外轨迹"))
    }

    func currentPassengerRoute(_ journey: RailJourney, allowNetwork: Bool, retryMissing: Bool) async throws -> RailTrackJourney {
        let online = allowNetwork && map?.mapMode != .offline
        let train: RailTimetable
        do { train = try timetable(for: journey) }
        catch {
            guard let found = try await NationalJourneyPaths.shared.timetable(train:journey.train,date:journey.date,
                from:journey.from,to:journey.to,boarding:true,departure:journey.departure) else { throw error }
            train = found
        }
        guard let selection=train.passengerRange(for: journey) else { throw DataError.invalid("请选择具体的上车和下车站次") }
        if train.routing == nil, train.routingIssue == nil, let known = trackJourneys.first(where: {
            $0.train == train.train && $0.serviceDate == train.serviceDate && $0.stations == train.stops.map(\.station)
        }) {
            try known.validate(for: train)
            let section = try train.passengerSection(indices: selection)
            var slice = try known.slice(indices: selection)
            slice.serviceDate = section.serviceDate
            return slice
        }
        let routed = try await routedTimetable(train, allowNetwork: online && retryMissing)
        do {
            var full = routed, range = selection
            // A game can supply an already sliced public timetable. Verify its original trip
            // and stop times before resolving a narrower passenger interval.
            if train.id.hasPrefix("national:"), let cut = train.id.range(of: "/section/"),
               let first = train.stops.first?.station, let last = train.stops.last?.station,
               let parent = try await NationalJourneyPaths.shared.timetable(train: train.train, date: train.serviceDate,
                    from: first, to: last, boarding: true, departure: RailTimetable.clock(Double(train.start * 60), includeSeconds: false)),
               parent.id == String(train.id[..<cut.lowerBound]),
               let original = RailStationCall.ranges(in:parent.stops.map(\.station),from:first,to:last).first(where: {
                   (try? parent.passengerSection(indices:$0)).map { $0.serviceDate == train.serviceDate && $0.stops == train.stops } == true
               }) {
                full = parent
                range = (original.lowerBound+selection.lowerBound)...(original.lowerBound+selection.upperBound)
            }
            if let result = try await NationalJourneyPaths.shared.journey(full,indices:range) { return result }
        } catch {
            try Task.checkCancellation()
            if let section = try? routed.passengerSection(indices:selection),
               let saved = await cachedPassengerRoute(section, full: routed, indices:selection) { return saved }
        }
        let section = try routed.passengerSection(indices:selection)
        if let saved = await cachedPassengerRoute(section, full: routed, indices:selection) { return saved }
        // Opening the map may have populated the shared tile cache. Retry the
        // bounded local matcher before reporting a missing passport route.
        if (!online || !retryMissing), let cached = try? await routeRepository.route(section, allowNetwork: false) {
            return cached
        }
        try Task.checkCancellation()
        if !retryMissing {
            throw DataError.invalid("该乘车区间还没有连续轨迹。可用「重新匹配乘车路线」补查。")
        }
        return try await routeRepository.route(section, allowNetwork: online)
    }

    private func cachedPassengerRoute(_ section: RailTimetable, full: RailTimetable, indices: ClosedRange<Int>) async -> RailTrackJourney? {
        if let saved = await routeRepository.savedRoute(section) { return saved }
        // An earlier simulation may have cached the full run before a passenger chose their stops.
        var original = full
        original.selectedSection = nil
        guard let saved = await routeRepository.savedRoute(original),
              var portion = try? saved.slice(indices: indices) else { return nil }
        portion.serviceDate = section.serviceDate
        return portion
    }
}
