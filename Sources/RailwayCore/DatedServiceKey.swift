import Foundation
import CSQLite

/// Operating mileage in one coherent provider timetable. Do not compare it directly
/// to another publisher's tariff mileage or replace the latter in the passport.
public struct DatedServiceKey: Sendable {
    public let id:String, origin:String, timetable:RailTimetable, kilometres:[Int], via:String, witnesses:[String]
    public static func match(at url:URL,ride:RailJourney,history:HistoricalPassengerRoutes.Evidence)throws -> Self? {
        guard ride.validationMessage==nil,history.table.serviceDate==ride.date,
              history.table.stops.first?.stationKey==RailStationCall.key(ride.from),history.table.stops.last?.stationKey==RailStationCall.key(ride.to),
              let board=PublicPassengerCalendar.day(ride.date),let datedOrigin=history.originDay,
              let low=RailCivilDate.addingDays(-190,to:ride.date),
              let sz=try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              sz.isRegularFile==true,sz.isSymbolicLink != true,(1...200_000_000).contains(sz.fileSize ?? 0) else{return nil}
        let codes=LuluRouteDatabase.trainNames(ride.train).sorted()
        guard (1...6).contains(codes.count),codes.allSatisfy({$0.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil}) else{return nil}
        var handle:OpaquePointer?
        guard sqlite3_open_v2(url.path,&handle,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK,let db=handle else{
            sqlite3_close(handle);throw DataError.invalid("无法读取历史服务编号")
        }
        defer{sqlite3_close(db)}
        sqlite3_limit(db,SQLITE_LIMIT_LENGTH,200_000)
        func rows(_ sql:String,_ args:[String]=[])throws->[[String]] {try PublicPassengerCalendar.Query.rows(db,sql,args)}
        guard try rows("PRAGMA application_id")==[["1380012875"]],try rows("PRAGMA user_version")==[["1"]] else{return nil}
        let params=codes.map{_ in "?"}.joined(separator:",")
        let matches=try rows("SELECT DISTINCT r.service_key,r.base,r.days,r.explicit,p.id,p.calls FROM run r JOIN profile p ON p.id=r.profile WHERE r.code IN (\(params)) AND r.base BETWEEN ? AND ? LIMIT 1201",codes+[low,ride.date])
        var chosen:(key:String,base:String,profile:String,origin:String,explicit:Bool,stops:[RailTimetable.Stop])?
        for row in matches {
            guard row[0].range(of:#"^[a-zA-Z0-9]{12}$"#,options:.regularExpression) != nil,
                  let base=PublicPassengerCalendar.day(row[1]),(1...200).contains(row[2].utf8.count) else{return nil}
            let calls=try JSONDecoder().decode([PublicPassengerCalendar.Call].self,from:Data(row[5].utf8))
            guard (2...250).contains(calls.count) else{return nil}
            let ranges=RailStationCall.ranges(in:calls.map(\.name),from:ride.from,to:ride.to)
            var eligible=false
            for range in ranges {
                let a=range.lowerBound
                guard let dep=calls[a].departure,(0...20160).contains(dep),ride.departure.isEmpty || RailCivilDate.minute(ride.departure)==dep%1440 else{continue}
                let delta=board-dep/1440-base,mask=Array(row[2].utf8)
                guard mask.indices.contains(delta),mask[delta]==49 else{continue}
                guard !eligible else{return nil}
                eligible=true
                guard let origin=RailCivilDate.addingDays(-(dep/1440),to:ride.date),origin==datedOrigin else{return nil}
                if let c=chosen {
                    guard c.key==row[0],c.base==row[1],c.profile==row[4],c.origin==origin else{return nil}
                    if row[3]=="1" {chosen?.explicit=true}
                } else {
                    chosen=(row[0],row[1],row[4],origin,row[3]=="1",calls.map{.init($0.name,arrival:$0.arrival,departure:$0.departure)})
                }
            }
        }
        guard let c=chosen,let left=RailCivilDate.addingDays(-14,to:c.origin),let right=RailCivilDate.addingDays(14,to:c.origin) else{return nil}
        let table=RailTimetable(id:"service-key:\(c.key):\(c.origin)",train:ride.train,serviceDate:c.origin,
                                source:history.table.source,stops:c.stops)
        try table.validate()
        guard let range=table.passengerRange(for:ride),let section=try? table.passengerSection(indices:range),
              section.stops.elementsEqual(history.table.stops,by:{$0.sameCall(as:$1)}) else{return nil}
        let evidence=try rows("SELECT DISTINCT w.edition,w.commit_id,m.km,w.via,w.nondaily FROM witness w JOIN marks m ON m.id=w.marks WHERE w.profile=? AND w.code IN (\(params)) AND w.edition BETWEEN ? AND ? LIMIT 1201",[c.profile]+codes+[left,right])
        var km:[Int]?,vias=Set<String>(),receipts=Set<String>(),dates=Set<String>()
        for e in evidence {
            guard e[1].range(of:#"^[a-f0-9]{40}$"#,options:.regularExpression) != nil,(e[4]=="0" || c.explicit),
                  RailCivilDate.valid(e[0]) else{return nil}
            let marks=try JSONDecoder().decode([Int].self,from:Data(e[2].utf8))
            guard marks.count==c.stops.count,marks.first==0,(marks.last ?? 0)<=15_000,
                  zip(marks,marks.dropFirst()).allSatisfy({$0<$1}),km==nil || km==marks else{return nil}
            km=marks;dates.insert(e[0]);receipts.insert(e[0]+"@"+String(e[1].prefix(12)))
            if !e[3].isEmpty {
                guard e[3].range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil else{return nil}
                vias.insert(e[3])
            }
        }
        guard let a=dates.filter({$0<=c.origin}).max(),let b=dates.filter({$0>c.origin}).min(),
              let lo=PublicPassengerCalendar.day(a),let hi=PublicPassengerCalendar.day(b),hi-lo<=14,
              let km,vias.count==1,let via=vias.first else{return nil}
        return Self(id:c.key,origin:c.origin,timetable:table,kilometres:km,via:via,witnesses:receipts.sorted())
    }
}

extension HistoricalPassengerRoutes {
    public func serviceKey(ride:RailJourney,history:Evidence)throws -> DatedServiceKey? {
        guard let root=Bundle.main.resourceURL else{return nil}
        return try DatedServiceKey.match(at:root.appendingPathComponent("passport-route-keys.sqlite"),ride:ride,history:history)
    }
    public static func operatingEvidence(_ original:Evidence,table:RailTimetable,plan:LuluRoutePlan)throws -> Evidence {
        try plan.validate(for:table)
        guard original.table.stops.elementsEqual(table.stops,by:{$0.sameCall(as:$1)}),original.table.serviceDate==table.serviceDate else{throw DataError.invalid("同行程的经由时刻不一致")}
        return Evidence(table:table,kilometres:plan.stopIndices.map{plan.nodes[$0].kilometre},editions:original.editions,
                        trainNumbers:original.trainNumbers,corridorDistance:true,corridorSignature:plan.nodes.indices.map{i in
                            "\(plan.nodes[i].station)\u{1f}\(plan.nodes[i].kilometre)\u{1f}\(i<plan.edges.count ? plan.edges[i].lineName : "")"
                        },originDay:original.originDay)
    }
}
