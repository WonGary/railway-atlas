import Foundation
import CSQLite

/// Immutable public index, separate from the passport. A calendar confirms a schedule;
/// a distance witness and the map are separate inputs. This reader never uses the network.
enum PublicPassengerCalendar {
    struct Call: Decodable, Equatable {
        let name:String, arrival:Int?, departure:Int?, km:Int?
        init(from decoder:Decoder)throws {
            var r=try decoder.unkeyedContainer()
            name=try r.decode(String.self); arrival=try r.decodeIfPresent(Int.self)
            departure=try r.decodeIfPresent(Int.self); km=r.isAtEnd ? nil:try r.decode(Int.self)
            guard r.isAtEnd else {throw DataError.invalid("公开历史排图的停站字段有误")}
        }
    }
    private struct Match {
        let calls:[Call], base:String, origin:String, explicit:Bool, notice:String
    }
    private struct Via:Decodable,Equatable {
        var name:String, km:Int, line:String
        init(from decoder:Decoder)throws {
            var r=try decoder.unkeyedContainer()
            name=try r.decode(String.self);km=try r.decode(Int.self);line=try r.decode(String.self)
            guard r.isAtEnd else {throw DataError.invalid("历史经由的站所字段有误")}
        }
    }
    private static let commit="d06894b12261b07c75e54274d0731b5f4bf0dd77"
    static func day(_ s:String)->Int? {
        guard RailCivilDate.valid(s) else{return nil}
        let c=s.split(separator:"-").compactMap{Int($0)}
        var cal=Calendar(identifier:.gregorian);cal.timeZone=TimeZone(secondsFromGMT:0)!
        return cal.date(from:DateComponents(year:c[0],month:c[1],day:c[2])).map{Int($0.timeIntervalSince1970/86400)}
    }
    private static func interval(_ calls:[Call],_ j:RailJourney)->ArraySlice<Call>? {
        let ranges = RailStationCall.ranges(in: calls.map(\.name), from: j.from, to: j.to).filter { r in
            guard let departure = calls[r.lowerBound].departure else { return false }
            return j.departure.isEmpty || departure % 1440 == RailCivilDate.minute(j.departure)
        }
        guard ranges.count == 1 else { return nil }
        return calls[ranges[0]]
    }
    enum Query {
        static func open(_ url:URL)throws->OpaquePointer? {
        guard let bytes=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              bytes.isRegularFile==true,(1...250_000_000).contains(bytes.fileSize ?? 0) else{return nil}
        var db:OpaquePointer?
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil)==SQLITE_OK,let db else{
            sqlite3_close(db);throw DataError.invalid("无法读取公开历史排图库")
        }
        sqlite3_limit(db,SQLITE_LIMIT_LENGTH,200_000)
        do {
            let meta=try rows(db,"SELECT commit_id,retrieved FROM public_meta LIMIT 2",[])
            guard try rows(db,"PRAGMA application_id",[])==[["1380012865"]],try rows(db,"PRAGMA user_version",[])==[["2"]],
                  meta.count==1,meta[0][0]==commit,RailCivilDate.valid(meta[0][1]) else{throw DataError.invalid("公开历史排图的来源或版本不符")}
        } catch {sqlite3_close(db);throw error}
        return db
        }
        static func rows(_ db:OpaquePointer,_ sql:String,_ bindings:[String])throws -> [[String]] {
            var stmt:OpaquePointer?
            guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK,let stmt else {throw DataError.invalid("公开历史排图库版本不符")}
            defer{sqlite3_finalize(stmt)}
            for (i,v) in bindings.enumerated() {
                let rc=v.withCString{sqlite3_bind_text(stmt,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
                guard rc==SQLITE_OK else{throw DataError.invalid("历史排图查询参数无效")}
            }
            var rows=[[String]]()
            while true {
                let result=sqlite3_step(stmt)
                if result==SQLITE_DONE{return rows}
                guard result==SQLITE_ROW,rows.count<1200 else {throw DataError.invalid("公开历史排图的同号记录异常")}
                rows.append((0..<sqlite3_column_count(stmt)).map{sqlite3_column_text(stmt,$0).map{String(cString:$0)} ?? ""})
            }
        }
    }
    /// The (already established) origin day, calls, arrival/departure and every relative
    /// fare mark must agree in both surrounding, nearby snapshot editions. A later
    /// publication after a route change cannot veto a contemporaneous pair, or date a detour.
    static func bracketedPlan(at url:URL,for ev:HistoricalPassengerRoutes.Evidence,origin:String,
                              rejectConflicts:Bool=false)throws->(LuluRoutePlan,[String])? {
        let stops=ev.table.stops, numbers=ev.trainNumbers.sorted(), km=ev.kilometres
        guard !ev.corridorDistance, (1...6).contains(numbers.count),numbers.allSatisfy({$0.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil}),
              km.count==stops.count,let ds=day(origin),let db=try Query.open(url) else{return nil}
        defer{sqlite3_close(db)}
        let days=try Query.rows(db,"SELECT DISTINCT edition FROM path_witness WHERE edition>=? AND edition<=? ORDER BY edition",
                                [RailCivilDate.addingDays(-14,to:origin)!,RailCivilDate.addingDays(14,to:origin)!]).compactMap(\.first)
        guard let left=days.last(where:{$0<=origin}),let right=days.first(where:{$0>origin}),let l=day(left),let r=day(right),
              l<=ds,ds<r,r-l<=14 else{return nil}
        let aliases=numbers.map{_ in "?"}.joined(separator:",")
        var agreed:[Via]?, callIndices=[Int](), evidence=[String]()
        for date in [left,right] {
            let fares=try Query.rows(db,"SELECT DISTINCT calls FROM fare WHERE code IN (\(aliases)) AND edition=? LIMIT 1201",numbers+[date])
            var matching=false
            for f in fares {
                let all=try JSONDecoder().decode([Call].self,from:Data(f[0].utf8))
                let ranges=RailStationCall.ranges(in: all.map(\.name), from: stops[0].station, to: stops.last!.station)
                let matches=ranges.filter { r in r.count == stops.count && all[r.lowerBound].departure.map { $0 % 1440 } == stops[0].departure }
                guard matches.count==1,let range=matches.first else{continue}
                let c=Array(all[range]);guard c.map({ RailStationCall.key($0.name) })==stops.map(\.stationKey),let first=c.first?.departure,let mark=c.first?.km else{continue}
                let offset=first/1440*1440
                guard zip(c,stops).enumerated().allSatisfy({i,e in
                    (i==0 || e.0.arrival.map{$0-offset}==e.1.arrival) &&
                    (i==c.count-1 || e.0.departure.map{$0-offset}==e.1.departure)
                }) else{continue}
                guard c.enumerated().allSatisfy({i,v in v.km.map{$0-mark}==km[i]}) else{return nil}
                matching=true
            }
            guard matching else{return nil}
            let variants=try Query.rows(db,"SELECT DISTINCT commit_id,nodes FROM path_witness WHERE code IN (\(aliases)) AND edition=? LIMIT 1201",numbers+[date])
            var witness=false
            for v in variants {
                let all=try JSONDecoder().decode([Via].self,from:Data(v[1].utf8))
                let names=all.map { RailStationCall.key($0.name) }
                guard names.contains(stops[0].stationKey),names.contains(stops.last!.stationKey) else{continue}
                guard let ii=RailStationCall.alignment(stops.map(\.station), in:names) else{return nil}
                guard let a=ii.first,let b=ii.last,b>a,zip(ii,ii.dropFirst()).allSatisfy({$0<$1}) else{return nil}
                let mark=all[a].km
                guard zip(ii,km).allSatisfy({abs(all[$0.0].km-mark-$0.1)<=1}) else{continue}
                var cut=Array(all[a...b]);for i in cut.indices {cut[i].km-=mark};cut[cut.count-1].line=""
                guard agreed==nil || agreed==cut else {
                    if rejectConflicts {throw DataError.invalid("同期排图的站序、时刻和里程相符，但给出了不同的区间经由。")}
                    return nil
                }
                agreed=cut;callIndices=ii.map{$0-a};witness=true
                evidence.append(date+"@"+String(v[0].prefix(12)))
            }
            guard witness else{return nil}
        }
        guard let via=agreed else{return nil}
        let plan=LuluRoutePlan(providerID:"CRTransfer",edition:left,nodes:via.map{.init(station:$0.name,code:"",kilometre:$0.km)},
                               edges:via.dropLast().map{.init(lineID:0,lineName:$0.line,aliases:[$0.line])},stopIndices:callIndices)
        try plan.validate(for:ev.table)
        return (plan,Array(Set(evidence)).sorted())
    }
    static func evidence(at url:URL,for j:RailJourney)throws -> HistoricalPassengerRoutes.Evidence? {
        guard j.validationMessage==nil,let boarding=day(j.date) else{return nil}
        let codes=LuluRouteDatabase.trainNames(j.train).sorted()
        guard !codes.isEmpty,codes.count<=6,codes.allSatisfy({$0.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil}),
              let db=try Query.open(url) else{return nil}
        defer{sqlite3_close(db)}
        func query(_ sql:String,_ bindings:[String]=[])throws -> [[String]] {try Query.rows(db,sql,bindings)}
        let metas=try query("SELECT commit_id,retrieved FROM public_meta LIMIT 2")
        guard let meta=metas.first else{return nil}
        let params=codes.map{_ in "?"}.joined(separator:",")
        let candidates=try query("SELECT DISTINCT s.base,s.days,p.calls,s.explicit,s.notice FROM service s JOIN patterns p ON p.id=s.pattern WHERE s.code IN (\(params)) AND s.base<=? AND s.base>=? LIMIT 1201",
                                 codes+[j.date,RailCivilDate.addingDays(-190,to:j.date)!])
        let decoder=JSONDecoder()
        var match:Match?
        for row in candidates {
            guard let startDay=day(row[0]),(1...200).contains(row[1].utf8.count) else{continue}
            let calls=try decoder.decode([Call].self,from:Data(row[2].utf8))
            guard (2...250).contains(calls.count),let part=interval(calls,j),let d=part.first?.departure,(0...14*1440).contains(d),
                  j.departure.isEmpty || RailCivilDate.minute(j.departure)==d%1440 else{continue}
            let delta=boarding-d/1440-startDay,mask=Array(row[1].utf8)
            guard mask.indices.contains(delta),mask[delta]==49,let origin=RailCivilDate.addingDays(-(d/1440),to:j.date) else{continue}
            let m=Match(calls:Array(part),base:row[0],origin:origin,explicit:row[3]=="1",notice:row[4])
            if let other=match {
                guard other.calls==m.calls,other.origin==m.origin,other.base==m.base else{return nil}
                if m.explicit {match=m}
            } else {match=m}
        }
        guard let m=match,let dep=m.calls.first?.departure else{return nil}
        let nearby=try query("SELECT DISTINCT edition,commit_id,calls,nondaily FROM fare WHERE code IN (\(params)) AND edition>=? AND edition<=? LIMIT 1201",
                             codes+[RailCivilDate.addingDays(-14,to:m.origin)!,RailCivilDate.addingDays(14,to:m.origin)!])
        var distance:[Int]?, sources=Set<String>(), conflict=false, flaggedNonDaily=false
        for row in nearby {
            // An undated "daily" default is not enough to override an explicit non-daily notice.
            if row[3]=="1" {flaggedNonDaily=true}
            let calls=try decoder.decode([Call].self,from:Data(row[2].utf8))
            guard (2...250).contains(calls.count),let picked=interval(calls,j) else{continue}
            let section=Array(picked)
            guard section.map({ RailStationCall.key($0.name) })==m.calls.map({ RailStationCall.key($0.name) }),zip(section,m.calls).enumerated().allSatisfy({ i,e in
                (i==0 || e.0.arrival==e.1.arrival) && (i==section.count-1 || e.0.departure==e.1.departure)
            }),let offset=section.first?.km else {continue}
            let km=section.compactMap{$0.km.map{$0-offset}}
            guard km.count==section.count,km.first==0,zip(km,km.dropFirst()).allSatisfy({$0<$1}) else{continue}
            if let distance, distance != km {conflict=true}
            distance=km;sources.insert("\(row[0])@\(row[1].prefix(12))")
        }
        if flaggedNonDaily && !m.explicit{return nil}
        if conflict{distance=nil;sources.removeAll()}
        var corridor=false, signature=[String]()
        if distance==nil && !conflict {
            // These are *route* kilometre posts, not fares. Only the same train and the
            // same ordered lines, junctions and km in at least two editions can supply them.
            let plans=try query("SELECT DISTINCT edition,commit_id,nodes FROM path_witness WHERE code IN (\(params)) AND edition>=? AND edition<=? LIMIT 1201",
                                codes+[RailCivilDate.addingDays(-410,to:m.origin)!,RailCivilDate.addingDays(410,to:m.origin)!])
            var known:[Via]?, km:[Int]?, days=Set<String>(), witnesses=Set<String>(), disputed=false
            for r in plans {
                let nodes=try decoder.decode([Via].self,from:Data(r[2].utf8))
                let names=nodes.map { RailStationCall.key($0.name) }, calls=m.calls.map { RailStationCall.key($0.name) }
                // A route which includes both endpoints but misses or repeats an
                // intervening stop is conflicting evidence, not a vote to discard.
                guard names.contains(calls[0]),names.contains(calls[calls.count-1]) else{continue}
                guard let indices=RailStationCall.alignment(calls, in:names) else{disputed=true;break}
                guard let a=indices.first,let b=indices.last,zip(indices,indices.dropFirst()).allSatisfy({$0<$1}),
                      b>a else{disputed=true;break}
                var portion=Array(nodes[a...b])
                let mark=portion[0].km
                for i in portion.indices{portion[i].km-=mark}
                portion[portion.count-1].line=""
                let marks=indices.map{nodes[$0].km-mark}
                guard (known==nil || known==portion), (km==nil || km==marks), zip(marks,marks.dropFirst()).allSatisfy({$0<$1})
                    else{disputed=true;break}
                km=marks;known=portion;days.insert(r[0]);witnesses.insert("\(r[0])@\(r[1].prefix(12))")
            }
            if !disputed,days.count>=2,let km,let known {
                corridor=true;distance=km;sources=witnesses
                signature=known.map{"\($0.name)\u{1f}\($0.km)\u{1f}\($0.line)"}
            }
        }
        let offset=(dep/1440)*1440
        let stops=m.calls.enumerated().map { i,c in RailTimetable.Stop(c.name,
             arrival:i==0 ? nil:c.arrival.map{$0-offset},departure:i==m.calls.count-1 ? nil:c.departure.map{$0-offset}) }
        let period=m.base.replacingOccurrences(of:"-",with:"").suffix(6)
        var note="按列车始发日 \(m.origin) 核对本期日历及上下车站，已填发时须一致。排图不能证明乘车人实际登车。"
        if !m.notice.isEmpty {note+=" 开行星期另据运营方公告复核：\(m.notice)。"}
        if corridor {note+=" 参考里程来自 CRTransfer 同号车在其他版次中一致的经由站所、线路及里程标："+sources.sorted().joined(separator:" / ")+"。不是票面计价里程或当日线路实测。"}
        else if distance != nil {note+=" 计价里程来自同期 CRTransfer 时刻快照，已核对相同站序及到发时刻："+sources.sorted().joined(separator:" / ")+"。"}
        else {note+=" 此日历没有计价里程。"}
        let source=RailEvidence(title:"历史车次日历 · \(m.base) 调图",url:"https://github.com/gpx0214/gpx0214.github.io/blob/\(commit)/js/cr\(period).min.csv",retrievedOn:meta[1],note:note)
        let table=RailTimetable(id:"calendar:\(j.id.uuidString):\(m.base)",train:j.train,serviceDate:j.date,source:source,stops:stops)
        try table.validate()
        return .init(table:table,kilometres:distance ?? [],editions:[m.base]+sources.sorted(),trainNumbers:Set(codes),corridorDistance:corridor,corridorSignature:signature,originDay:m.origin)
    }
}
