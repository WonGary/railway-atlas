import Foundation
import RailwayCore

/// Only selects an existing, continuous part of a published railway. Membership
/// order can be arbitrary, so the timetable supplies the direction.
actor PassportLineAtlas {
    static let shared = PassportLineAtlas()
    static func pin(_ name:String)->Coordinate? {
        guard let entries=ChinaRailOffline.atName[RailStationCall.key(name)],let p=entries.first?.stop.point,
              entries.allSatisfy({RailTrackJourney.metres($0.stop.point,p)<500}) else{return nil}
        return p
    }
    private static let switches = Dictionary(grouping:ChinaRailOffline.entries.filter{$0.ids.count>1}.flatMap {
        entry in entry.ids.map{($0,entry)}
    },by:{$0.0})
    /// At most one shared station or junction. Both sides must be actual
    /// contiguous line fragments. A crossing without a common member is excluded.
    func passengerLines(from:String,to:String,train:String,km:Double?,minutes:Int?) throws -> [NationalJourneyPaths.MapAlternative] {
        guard let a=Self.pin(from),let b=Self.pin(to),
              RailStationCall.key(from) != RailStationCall.key(to) else{return []}
        let first=Self.sharedLines([from],train:train),last=Set(Self.sharedLines([to],train:train))
        let direct=RailTrackJourney.metres(a,b)/1000
        let limit=km.map{max($0*1.25,$0+7)} ?? max(direct*1.6,direct+20)
        guard direct>1,limit>0 else{return []}
        func fragments(_ id:String,_ p:Coordinate,_ q:Coordinate)->[[Coordinate]] {
            guard let line=ChinaRailOffline.byID[id] else{return []}
            return parts(line).compactMap{NationalJourneyPaths.passengerSlice($0,from:p,to:q)}
        }
        var picks=[NationalJourneyPaths.MapAlternative]()
        func add(_ route:[Coordinate],_ ids:[String],_ key:String) {
            let length=RailTrackJourney.length(route)/1000
            guard length<=limit,km.map({length >= $0*0.75}) ?? true,
                  minutes.map({NationalJourneyPaths.plausibleReference(length,train:train,minutes:$0,fare:nil)}) ?? true,
                  !picks.contains(where:{$0.id==key}) else{return}
            let fast=ids.contains{ChinaRailOffline.byID[$0]?.kind=="高速铁路"}
            picks.append(.init(id:key,points:route,kilometres:length,families:fast ? 1:4))
        }
        for id in first where last.contains(id) {
            try Task.checkCancellation()
            for p in fragments(id,a,b) {add(p,[id],"line/"+id)}
        }
        if picks.isEmpty {
            var attempts=0
            outer: for id in first {
                for (_,entry) in Self.switches[id] ?? [] {
                    try Task.checkCancellation()
                    let s=entry.stop.point
                    if (RailTrackJourney.metres(a,s)+RailTrackJourney.metres(s,b))/1000>limit {continue}
                    for other in entry.ids where other != id && last.contains(other) {
                        attempts+=1
                        if attempts>48 {break outer}
                        let left=fragments(id,a,s)
                        if left.isEmpty {continue}
                        let right=fragments(other,s,b)
                        for p in left {for q in right {
                            guard let u=p.last,let v=q.first,RailTrackJourney.metres(u,v)<100,
                                  let before=p.reversed().first(where:{RailTrackJourney.metres($0,u)>200}),
                                  let after=q.first(where:{RailTrackJourney.metres($0,v)>200}),
                                  NationalJourneyPaths.forwardTurn(before,u,v,after)
                            else{continue}
                            add(p+q,[id,other],"line/"+id+"/"+entry.stop.name+"/"+other)
                        }}
                    }
                }
            }
        }
        return picks.sorted{($0.kilometres,$0.id)<($1.kilometres,$1.id)}
    }
    static func rideOptions(_ ride:RailJourney) async throws -> NationalJourneyPaths.RideOptions {
        let current=try await NationalJourneyPaths.shared.passportRideOptions(ride)
        guard !current.loopRestricted else{return current}
        let saved=await MainActor.run {UserDefaults.standard.string(forKey:PassportMapChoices.riderKey(ride)) ?? ""}
        var recovered:NationalJourneyPaths.MapAlternative?
        if !saved.isEmpty,!current.options.contains(where:{$0.id==saved}) {
            let atlas=NationalJourneyPaths.shared
            if saved.hasPrefix("network/") {
                recovered=try await atlas.referenceNetwork(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil)
            } else if saved.hasPrefix("via/") {
                recovered=try await atlas.passingReference(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil)
            } else if saved.hasPrefix("line/") {
                recovered=try await shared.passengerLines(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil).first{$0.id==saved}
            } else if saved.hasPrefix("rail/"),let r=try await atlas.illustrativeRail(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil) {
                recovered = .init(id:"rail/"+r.ways.map(String.init).joined(separator:"-"),points:r.points,kilometres:r.km,families:NationalJourneyPaths.family(ride.train))
            }
            if let r=recovered,r.id==saved {
                return .init(options:current.options+[r],automatic:current.automatic,reason:current.reason,referenceStations:current.referenceStations)
            }
        }
        guard current.automatic==nil else{return current}
        let options=try await shared.passengerLines(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil)
        guard let choice=NationalJourneyPaths.recreationalChoice(options,train:ride.train) else{return current}
        return .init(options:current.options+options,automatic:choice,
            reason:"全国线路目录 · "+choice.id.dropFirst(5).replacingOccurrences(of:"/",with:" → ")+" · © OpenStreetMap contributors",
            referenceStations:[])
    }
    private var shapes = [String:[[Coordinate]]]()
    private var buckets = [Int:[String:ChinaRailOffline.Drawing]]()
    private func parts(_ row:ChinaRailOffline.Line)->[[Coordinate]] {
        if let known=shapes[row.id] {return known}
        if buckets[row.bucket]==nil {
            buckets[row.bucket]=try? ChinaRailOffline.read([String:ChinaRailOffline.Drawing].self,String(format:"shape-%02d.json",row.bucket))
        }
        let paths=buckets[row.bucket]?[row.id]?.parts.compactMap{try? NationalJourneyPaths.decode($0)} ?? []
        shapes[row.id]=paths
        return paths
    }
    func stationRail(stops:[String],train:String,left:[Coordinate],right:[Coordinate])->[Coordinate]? {
        guard stops.count==3,let entries=ChinaRailOffline.atName[RailStationCall.key(stops[1])],
              let first=entries.first,entries.allSatisfy({RailTrackJourney.metres($0.stop.point,first.stop.point)<500})
        else{return nil}
        let ids=Set(Self.sharedLines(Array(stops.prefix(2)),train:train)+Self.sharedLines(Array(stops.suffix(2)),train:train))
        var hits=[[Coordinate]]()
        for row in ids.sorted().compactMap({ChinaRailOffline.byID[$0]}) {
            for shape in parts(row) {
                if let p=PassportStationJoin.stationRail(shape,incoming:left,outgoing:right,pin:first.stop.point) {hits.append(p)}
            }
        }
        guard let best=hits.first,hits.allSatisfy({abs(RailTrackJourney.length($0)-RailTrackJourney.length(best))<12}) else{return nil}
        return best
    }

    static func sharedLines(_ stops: [String], train: String) -> [String] {
        var common: Set<String>?
        for name in stops {
            guard let entries = ChinaRailOffline.atName[RailStationCall.key(name)],
                  let first=entries.first,
                  entries.allSatisfy({RailTrackJourney.metres(first.stop.point,$0.stop.point)<500}) else{return []}
            let ids=Set(entries.flatMap(\.ids))
            common=common?.intersection(ids) ?? ids
        }
        return (common ?? []).filter { id in
            guard let row=ChinaRailOffline.byID[id],
                  row.kind != "货运及工业铁路" && row.kind != "联络线" && !row.name.contains("(原)") else{return false}
            return NationalJourneyPaths.family(train) != 4 || (row.kind != "高速铁路" && !row.name.contains("高铁") && !row.name.contains("客专"))
        }.sorted()
    }

    func reference(from:String,to:String,train:String,minutes:Int?,km:Double?,plan:LuluRoutePlan?) -> (String,[Coordinate])? {
        let ids=Self.sharedLines([from,to],train:train)
        guard let a=ChinaRailOffline.atName[RailStationCall.key(from)]?.first?.stop.point,
              let b=ChinaRailOffline.atName[RailStationCall.key(to)]?.first?.stop.point else{return nil}
        var matches=[(String,[Coordinate])]()
        for id in ids {
            guard let row=ChinaRailOffline.byID[id] else{continue}
            if let plan {
                guard !plan.edges.isEmpty,plan.edges.allSatisfy({e in
                    ([e.lineName]+e.aliases).contains{ChinaRailOffline.resolve($0)?.id==id}
                }) else{continue}
            }
            let choices=parts(row).compactMap { NationalJourneyPaths.passengerSlice($0,from:a,to:b) }.filter {
                NationalJourneyPaths.plausibleReference(RailTrackJourney.length($0)/1000,train:train,minutes:minutes,fare:km)
            }
            if choices.count==1 { matches.append((row.name,choices[0])) }
            else if !choices.isEmpty {
                guard let one=NationalJourneyPaths.stationCorridor(choices,from:a,to:b) else{return nil}
                matches.append((row.name,one))
            }
        }
        return matches.count==1 ? matches.first:nil
    }
}

extension ExperienceStore {
    func passportFootprint(_ rides:[RailJourney],reusing previous:PassportFootprint? = nil) async throws -> PassportFootprint {
        try await PassportFootprint.load(rides,reusing:previous,timetableEvidence:{
            try await self.historicalPassengerRoutes.evidence(for:$0)
        },partialRoute:{try await self.passportPartialRoute($0,evidence:$1)},
           riderRoute:{try await self.passportRiderRoute($0)}) {
            try await self.passengerRoute($0,allowNetwork:false)
        }
    }

    func passportRiderRoute(_ ride:RailJourney) async throws -> PassportRouteCoverage? {
        guard ride.isPersonalTravel else {return nil}
        let id = UserDefaults.standard.string(forKey: PassportMapChoices.riderKey(ride)) ?? ""
        let result = try await PassportLineAtlas.rideOptions(ride)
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
                    if result.common {
                        let key=PassportMapChoices.key(journey.id,ev.table.stops[i].station,ev.table.stops[i+1].station)
                        if !(UserDefaults.standard.string(forKey:key) ?? "").isEmpty {
                            intervals.append(.unresolved("重新核对手选径路"))
                            continue
                        }
                        intervals.append(.inferred(points,source:"其他客车的共同经由 · "+source,
                            manual:false,choice:"other-service",kilometres:Double(part.kilometres[1])))
                        continue
                    }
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
        var estimates=[Int:[NationalJourneyPaths.MapAlternative]]()
        var physicalEnds=[Int:(Int64,Int64)]()
        var archiveReferences=Set<Int>()
        var physicalLegs=[Int:PassengerPhysicalGraph.Candidate](),permitRealignment=Set<Int>()
        for i in intervals.indices {
            guard case let .unresolved(reason) = intervals[i] else { continue }
            try Task.checkCancellation()
            let from = ev.table.stops[i].station, to = ev.table.stops[i+1].station
            let minutes=ev.table.stops[i].departure.flatMap { start in ev.table.stops[i+1].arrival.map{$0-start} }
            let km = ev.kilometres.isEmpty ? nil : Double(ev.kilometres[i+1] - ev.kilometres[i])
            let saved = UserDefaults.standard.string(forKey:PassportMapChoices.key(journey.id, from, to)) ?? ""
            var plan = numbered.flatMap { (try? $0.1.adjacentLeg(at:i))?.table.routing }
            if plan == nil, km != nil, !ev.referenceOnly {
                // Historical verification above may compare distant editions. For drawing
                // a present-day reference, only a plan tied to this ride can veto the rail.
                do {
                    let leg=try ev.adjacentLeg(at:i)
                    if let dated=try await historicalPassengerRoutes.bracketedPlan(for:leg,rejectConflicts:true) {plan=dated.0}
                    else if ev.corridorDistance {
                        // These kilometres came from a particular route rather than a fare
                        // table. Do not reuse them on a different alignment.
                        let nearby=try await library.archived.referenceConstraint(for:leg,current:current,
                            currentEdition:edition,origin:ev.originDayForMatching ?? ev.table.serviceDate)
                        if let (known,_)=nearby {
                            guard leg.confirmsCorridor(known) else {
                                throw DataError.invalid("同期经由与历史线路记录不同，保留缺口。")
                            }
                            plan=known
                        }
                        // The overview may use the calendar's own repeated
                        // observations. Counting this ride still requires the
                        // independent multi-edition corroboration used before.
                        let independent=try? await library.archived.corroboratedPlan(for:leg,current:current,currentEdition:edition)
                        try Task.checkCancellation()
                        if let (known,_)=independent,leg.confirmsCorridor(known) {
                            plan=known
                        } else {
                            archiveReferences.insert(i)
                            if plan==nil { plan=try leg.referenceLegPlan() }
                            guard plan != nil else {eligibleChoices[i]=[];continue}
                        }
                    } else if let (nearby,_)=try await library.archived.referenceConstraint(for:leg,current:current,
                                    currentEdition:edition,origin:ev.originDayForMatching ?? ev.table.serviceDate) {
                        plan=nearby
                    }
                } catch {
                    try Task.checkCancellation()
                    eligibleChoices[i]=[]
                    intervals[i] = .unresolved(error.localizedDescription)
                    continue
                }
            }
            let options: [NationalJourneyPaths.MapAlternative]
            if let km {
                options = try await atlas.passportCandidates(from:from, to:to, kilometres:km, plan:plan)
            } else {
                options = try await atlas.mapAlternatives(from:from, to:to)
            }
            let permissible=plan==nil ? options:options.filter { $0.fitsPlan==true }
            if plan != nil {
                eligibleChoices[i]=Set(permissible.map(\.id))
                estimates[i]=permissible
            }
            let pick = saved.isEmpty ? NationalJourneyPaths.confidentCandidate(permissible, train:journey.train, hasMileage:km != nil)
                : NationalJourneyPaths.assignedCandidate(permissible, saved:saved, allowUnique:false)
            if let pick {
                let mode = !saved.isEmpty ? "手动选定" : ev.corridorDistance ? "按历史经由及站序匹配" : ev.referenceOnly ? "参考版停站及车型推算" : "按停站及车型推算"
                intervals[i] = .inferred(pick.points, source:"\(mode) · 公开轨迹约 \(Int(pick.kilometres.rounded())) km", manual:!saved.isEmpty, choice:pick.id, kilometres:km)
            } else if !saved.isEmpty {
                intervals[i] = .unresolved("原手选径路与当前资料不符，可撤销选择后重算。")
            } else if permissible.count > 1 {
                intervals[i] = .unresolved("\(reason) 有 \(permissible.count) 条参考走向，请核对后选择。")
            } else if saved.isEmpty, let km,
                      let real=try await atlas.physicalPassportReference(from:from,to:to,train:journey.train,kilometres:km,plan:plan),
                      !ev.referenceOnly || NationalJourneyPaths.plausibleReference(real.km,train:journey.train,minutes:minutes,fare:km) {
                let names=real.lines.isEmpty ? "未署线名":real.lines.prefix(6).joined(separator:"、")
                physicalEnds[i]=(real.startNode,real.endNode)
                physicalLegs[i]=real
                if plan==nil,real.relation==nil {permitRealignment.insert(i)}
                let basis:String
                if let service=real.publicService,let relation=real.relation {
                    basis="现行客车 \(service) 的公开走向（OSM 关系 \(relation)）。共用区段有普速线旧称，标注限速不超过 160 km/h。供比对，不证明本次列车行走此径路。"
                } else {basis="按共享轨道节点、行车方向和区间里程匹配；未确认乘车当日经由。"}
                let age = ev.referenceOnly ? "异期停站 · " : ""
                intervals[i] = .inferred(real.points,source:"\(age)现行实轨参考 · \(names) · 约 \(Int(real.km.rounded())) km。\(basis)© OpenStreetMap contributors",
                    manual:false,choice:"physical-rail/\(real.ways.first ?? 0)/\(real.ways.last ?? 0)",kilometres:km)
            } else if saved.isEmpty, permissible.isEmpty,
                      let (name,line)=await PassportLineAtlas.shared.reference(from:from,to:to,train:journey.train,minutes:minutes,km:km,plan:plan) {
                let basis = ev.referenceOnly ? "异期停站" : "按停站和运行时间"
                intervals[i] = .inferred(line,source:"\(basis) · \(name)正线参考 · © OpenStreetMap contributors",
                    manual:false,choice:"catalog/\(name)",kilometres:km)
            }
        }
        let names=ev.table.stops.map(\.station)
        var automatic=Set<Int>()
        let allNames=Set(names.map(RailStationCall.key))
        for i in intervals.indices {
            guard case let .unresolved(issue) = intervals[i] else { continue }
            try Task.checkCancellation()
            let from=names[i],to=names[i+1]
            let km=ev.kilometres.isEmpty ? nil:Double(ev.kilometres[i+1]-ev.kilometres[i])
            let minutes=ev.table.stops[i].departure.flatMap { d in ev.table.stops[i+1].arrival.map{$0-d} }
            let saved=UserDefaults.standard.string(forKey:PassportMapChoices.key(journey.id,from,to)) ?? ""
            var options=[NationalJourneyPaths.MapAlternative]()
            if let km {options=try await atlas.passportCandidates(from:from,to:to,kilometres:km)}
            let generic=try await atlas.mapAlternatives(from:from,to:to)
            var keys=Set(options.map(\.id))
            options += generic.filter{keys.insert($0.id).inserted}
            options=options.filter{NationalJourneyPaths.recreationalChoice([$0],train:journey.train,minutes:minutes,km:km) != nil}
            if options.isEmpty || saved.hasPrefix("via/") {
                func pin(_ name:String)->Coordinate? {
                    guard let entries=ChinaRailOffline.atName[RailStationCall.key(name)],entries.count==1 else{return nil}
                    return entries.first?.stop.point
                }
                if let via=try await atlas.passingReference(from:from,to:to,train:journey.train,km:km,minutes:minutes,
                    origin:pin(from),destination:pin(to)) {options.append(via)}
            }
            if options.isEmpty || saved.hasPrefix("network/") {
                if let network=try await atlas.referenceNetwork(from:from,to:to,train:journey.train,km:km,minutes:minutes,
                        excluding:allNames.subtracting([RailStationCall.key(from),RailStationCall.key(to)])) {
                    options.append(network)
                }
            }
            if options.isEmpty, saved.isEmpty,
               let rail=try await atlas.illustrativeRail(from:from,to:to,train:journey.train,km:km,minutes:minutes) {
                let label=rail.lines.prefix(6).joined(separator:"、")
                let basis=issue.contains("不同") ? "历史经由有分歧，按现行轨道示意" : "按现行正线和联络线推算"
                physicalEnds[i]=(rail.startNode,rail.endNode)
                physicalLegs[i]=rail
                if rail.relation==nil {permitRealignment.insert(i)}
                intervals[i] = .inferred(rail.points,source:"\(basis) · \(label) · © OpenStreetMap contributors",
                    manual:false,choice:"physical-rail/\(rail.ways.first ?? 0)/\(rail.ways.last ?? 0)",kilometres:km)
                automatic.insert(i)
                continue
            }
            if options.isEmpty || saved.hasPrefix("line/") {
                options += try await PassportLineAtlas.shared.passengerLines(from:from,to:to,train:journey.train,km:km,minutes:minutes)
            }
            estimates[i]=options
            eligibleChoices[i]=Set(options.map(\.id))
            guard let pick=saved.isEmpty ? NationalJourneyPaths.recreationalChoice(options,train:journey.train,minutes:minutes,km:km)
                                         : options.first(where:{$0.id==saved}) else{continue}
            var how = !saved.isEmpty ? "手动选定" : pick.id.hasPrefix("network/") ? "按客车轨迹和同站接续推算" : "按车型和停站优选"
            if pick.id.hasPrefix("line/") {how+=" · "+pick.id.dropFirst(5).replacingOccurrences(of:"/",with:" → ")+" · © OpenStreetMap contributors"}
            let hint = options.count>1 ? "，另有 \(options.count-1) 条可改选" : ""
            intervals[i] = .inferred(pick.points,source:"\(how) · 约 \(Int(pick.kilometres.rounded())) km\(hint)。仅供足迹参考。",
                manual:!saved.isEmpty,choice:pick.id,kilometres:km)
            automatic.insert(i)
        }
        var conflicts=Set<Int>(),stationSeparation=[Int:Double](),approaches=[Int:[Coordinate]]()
        func points(_ interval:PassportRouteCoverage.Match)->[Coordinate] {
            switch interval {case let .verified(p,_),let .inferred(p,_,_,_,_):return p;case .unresolved:return []}
        }
        for i in intervals.indices.dropFirst() {
            try Task.checkCancellation()
            if let a=points(intervals[i-1]).last,let b=points(intervals[i]).first,
               (120...800).contains(RailTrackJourney.metres(a,b)),
               let pin=try await atlas.referencePin(names[i]) ?? PassportLineAtlas.pin(names[i]),
               RailTrackJourney.metres(pin,a)<750,RailTrackJourney.metres(pin,b)<750 {
                stationSeparation[i]=RailTrackJourney.metres(a,b)
            }
            if case let .inferred(left,_,false,_,leftKm)=intervals[i-1],
               case let .inferred(right,_,false,_,rightKm)=intervals[i],
               let a=left.last,let b=right.first,
               physicalLegs[i-1]==nil || physicalLegs[i]==nil {
                let gap=RailTrackJourney.metres(a,b)
                if gap>120, gap<=800 {
                    if let leftKm {
                        approaches[i]=try await atlas.overviewApproach(verified:left,reference:right,
                            from:names[i-1],to:names[i],kilometres:leftKm,reverse:false)
                    }
                    if approaches[i]==nil,let rightKm {
                        approaches[i]=try await atlas.overviewApproach(verified:right,reference:left,
                            from:names[i],to:names[i+1],kilometres:rightKm,reverse:true)
                    }
                    if approaches[i]==nil {
                        approaches[i]=await PassportLineAtlas.shared.stationRail(stops:Array(names[i-1...i+1]),
                            train:journey.train,left:left,right:right)
                    }
                }
            }
            if !ev.kilometres.isEmpty,physicalLegs[i-1]==nil,physicalLegs[i]==nil {
                let v:Int, ref:Int, reverse:Bool
                switch (intervals[i-1],intervals[i]) {
                case (.verified,.inferred(_,_,false,_,_)): (v,ref,reverse)=(i-1,i,false)
                case (.inferred(_,_,false,_,_),.verified): (v,ref,reverse)=(i,i-1,true)
                default: (v,ref,reverse)=(-1,-1,false)
                }
                if v>=0 {
                    approaches[i]=try await atlas.overviewApproach(verified:points(intervals[v]),reference:points(intervals[ref]),
                        from:names[v],to:names[v+1],kilometres:Double(ev.kilometres[v+1]-ev.kilometres[v]),reverse:reverse)
                }
            }
            guard physicalLegs[i-1] != nil || physicalLegs[i] != nil else{continue}
            if let left=physicalLegs[i-1],let right=physicalLegs[i] {
                if await atlas.physicalContinuation(left,right){continue}
                if permitRealignment.contains(i),case let .inferred(_,_,false,_,km?)=intervals[i],
                   let adjusted=await atlas.alignedDeparture(right,after:left,at:names[i],train:journey.train,kilometres:km) {
                    let lines=adjusted.lines.isEmpty ? "未署线名":adjusted.lines.prefix(6).joined(separator:"、")
                    intervals[i] = .inferred(adjusted.points,source:"现行实轨参考 · \(lines)。沿\(names[i])到达股道继续顺向寻路，保留同一走廊；乘车当日经由待核。© OpenStreetMap contributors",
                        manual:false,choice:"physical-rail/\(adjusted.ways.first ?? 0)/\(adjusted.ways.last ?? 0)",kilometres:km)
                    physicalLegs[i]=adjusted;physicalEnds[i]=(adjusted.startNode,adjusted.endNode);continue
                }
                conflicts.insert(i)
            }
            if let a=points(intervals[i-1]).last,let b=points(intervals[i]).first,
               let separation=await atlas.stationSeparation(names[i],arrival:a,departure:b) {stationSeparation[i]=separation}
        }
        var result = try PassportRouteCoverage(stops:names,intervals:intervals,physicalEnds:physicalEnds,conflictingTurns:conflicts,stationSeparation:stationSeparation,approaches:approaches)
        result.eligibleChoices = eligibleChoices
        result.referenceChoices=estimates
        if !automatic.isEmpty {
            result.overviewOnly=true
            result.routeNotes.append("\(automatic.count) 段采用推算径路，详情可查看依据。")
        }
        if result.inferred.contains(where:{archiveReferences.contains($0.id)}) {
            result.overviewOnly=true
            result.routeNotes.append("部分区段按历史经由示意，本程暂不计入里程。")
        }
        // The train number pair belongs to the whole timetable. It does not
        // establish a reversal or a renumbering at a particular station.
        let identifiers=ev.trainNumbers.union(ev.displayNumbers)
        if identifiers.count>1 {
            result.routeNotes.append("时刻表车次 " + identifiers.sorted().joined(separator:" / "))
        }
        for i in ev.numberChanges {
            if let before=ev.callNumbers[i-1],let after=ev.callNumbers[i] {
                result.routeNotes.append("\(names[i-1]) 至 \(names[i]) · 车次由 \(before) 变为 \(after)")
            }
        }
        var start=0
        while start+2<names.count {
            func suitable(_ i:Int)->Bool {
                switch intervals[i] {
                case .unresolved, .inferred(_,_,true,_,_): return false
                default: return true
                }
            }
            guard suitable(start) else{start+=1;continue}
            var end=start+1
            var ids=PassportLineAtlas.sharedLines(Array(names[start...end]),train:journey.train)
            while !ids.isEmpty,end+1<names.count,suitable(end),
                  !conflicts.contains(end), !names[start...end].contains(names[end+1]),
                  !result.brokenJoinIndices.contains(end) || result.overviewJoinIndices.contains(end) {
                let next=Set(PassportLineAtlas.sharedLines([names[end],names[end+1]],train:journey.train))
                let common=ids.filter(next.contains)
                if common.isEmpty {break}
                ids=common;end+=1
            }
            if end>start+1,ids.count==1,let id=ids.first,let row=ChinaRailOffline.byID[id] {
                result.routeNotes.append("\(names[start]) → \(names[end]) · \(row.name)（沿线站序参考）")
                start=end
            } else {start+=1}
        }
        if !result.stationSeams.isEmpty {
            result.stationNotes = await library.archived.stationNotes(for:ev,seams:result.stationSeams,current:library.lulu)
        }
        return result
    }
}
