import Foundation

/// Simulation only. These values never enter timetable calls, the passport, or the route index.
public struct NightRide: Sendable {
    public let departure: Double
    public let running: Double
    public let wait: Double
    public let fraction: Double
    public let near: String
    public let samples: Int
    public var waitStart: Double { departure + running * fraction }
    public func paused(_ seconds:Double) -> Bool { seconds >= waitStart && seconds < waitStart + wait }
    public func progress(_ seconds:Double) -> Double {
        if paused(seconds) { return fraction }
        let elapsed = seconds - departure - (seconds < waitStart ? 0 : wait)
        return max(0,min(1,elapsed/running))
    }
}

extension LuluTimetableSnapshot {
    /// Resolve aliases or a boarded slice without changing the dated public trip.
    public func playbackPlan(for table: RailTimetable) -> LuluRoutePlan? {
        guard let db=routing, table.timeZone=="Asia/Shanghai", table.stops.count>=2,
              let first=table.stops.first, let departure=first.departure else { return nil }
        let names=LuluRouteDatabase.trainNames(table.train)
        var result:LuluRoutePlan?
        for service in services where service.train.split(separator:"/").contains(where:{names.contains(String($0))}) ||
            !LuluRouteDatabase.trainNames(service.train).isDisjoint(with:names) {
            for a in service.stops.indices where service.stops[a].stationKey==first.stationKey {
                let b=a+table.stops.count-1
                guard b<service.stops.count,let start=service.stops[a].departure else {continue}
                let offset=start-departure
                guard offset>=0,offset%1440==0,
                      let date=RailCivilDate.addingDays(-offset/1440,to:table.serviceDate),
                      service.validFrom<=date,date<=service.validThrough else {continue}
                guard table.stops.indices.allSatisfy({ i in
                    let s=service.stops[a+i], t=table.stops[i]
                    return s.stationKey==t.stationKey &&
                        (i==0 || s.arrival.map{$0-offset}==t.arrival) &&
                        (i==table.stops.count-1 || s.departure.map{$0-offset}==t.departure)
                }) else { continue }
                guard var plan=try? db.plan(for:service,edition:edition) else {return nil}
                let left=plan.stopIndices[a], right=plan.stopIndices[b], km=plan.nodes[left].kilometre
                plan.nodes=plan.nodes[left...right].map { var n=$0; n.kilometre-=km;return n }
                plan.edges=Array(plan.edges[left..<right])
                plan.stopIndices=plan.stopIndices[a...b].map{$0-left}
                guard (try? plan.validate(for:table)) != nil else { return nil }
                if let result,!result.sameAlignment(as:plan) { return nil }
                result=plan
            }
        }
        return result
    }

    public func nightRides(for table:RailTimetable) -> [Int:NightRide] {
        guard let db=routing,let plan=table.routing,table.timeZone=="Asia/Shanghai",
              let trainClass=table.train.first,"DG".contains(trainClass),
              (try? plan.validate(for:table)) != nil else {return [:]}
        var result=[Int:NightRide]()
        for i in 0..<(table.stops.count-1) {
            let a=table.stops[i],b=table.stops[i+1]
            guard let start=a.departure,let end=b.arrival,(180...720).contains(end-start),
                  let day=RailCivilDate.addingDays(start/1440,to:table.serviceDate),
                  start%1440 >= 20*60 || start%1440 < 3*60 else {continue}
            let midnight=(start/1440 + (start%1440 >= 1200 ? 1:0))*1440
            guard min(end,midnight+360)-max(start,midnight)>=120 else {continue}
            let left=plan.stopIndices[i],right=plan.stopIndices[i+1]
            let total=plan.nodes[right].kilometre-plan.nodes[left].kilometre
            guard total>=80,right>left+1 else {continue}
            var samples=[String:Int]()
            for row in services where row.train.first==trainClass && row.validFrom<=day && day<=row.validThrough {
                guard let m=row.stops.firstIndex(where:{$0.stationKey==a.stationKey}),
                      let n=row.stops.indices.first(where:{$0>m && row.stops[$0].stationKey==b.stationKey}),
                      let d=row.stops[m].departure,let t=row.stops[n].arrival,
                      d>=360,t<=1320,t>d, row.kilometreMarks.indices.contains(n),
                      abs(row.kilometreMarks[n]-row.kilometreMarks[m]-total)<=1,
                      let other=try? db.plan(for:row,edition:edition) else {continue}
                let l=other.stopIndices[m],r=other.stopIndices[n]
                guard r-l==right-left, (0...(right-left)).allSatisfy({ k in
                    let u=other.nodes[l+k],v=plan.nodes[left+k]
                    return u.station==v.station && u.kilometre-other.nodes[l].kilometre==v.kilometre-plan.nodes[left].kilometre
                      && (k==right-left || other.edges[l+k].lineName==plan.edges[left+k].lineName)
                }) else { continue }
                samples[row.train]=t-d
            }
            let minutes=samples.values.sorted()
            guard minutes.count>=3 else{continue}
            let typical=Double(minutes[(minutes.count-1)/2]+minutes[minutes.count/2])/2
            let extra=Double(end-start)-typical
            guard extra>=90,extra>=typical*0.6,Double(total)*60/typical<=350 else{continue}
            // Choose a real intermediate station near the midpoint of the overnight gap.
            let candidates=plan.nodes[(left+1)..<right].filter {
                !$0.station.hasSuffix("所") && $0.kilometre>plan.nodes[left].kilometre && $0.kilometre<plan.nodes[right].kilometre
            }
            func fraction(_ n:LuluRoutePlan.Node)->Double { Double(n.kilometre-plan.nodes[left].kilometre)/Double(total) }
            guard let node=candidates.min(by:{abs(fraction($0)-0.5)<abs(fraction($1)-0.5)}) else{continue}
            result[i]=NightRide(departure:Double(start*60),running:typical*60,wait:extra*60,
                                fraction:fraction(node),near:node.station,samples:minutes.count)
        }
        return result
    }
}
