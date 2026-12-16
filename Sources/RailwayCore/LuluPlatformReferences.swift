import Foundation

extension LuluTimetableSnapshot {
    /// Recognize the optional resource by its complete frame, not an obfuscated Android filename.
    /// Numeric labels, named tracks and "待定" stay as printed. The resource has no event date.
    private static func platformTable(_ data:Data, trainCount:Int, stations:[String]) -> [Int:[String:String]]? {
        guard data.count >= 14, data.count <= 8_000_000 else { return nil }
        let b=[UInt8](data)
        func int(_ i:Int)->Int { (0..<4).reduce(0){$0*256+Int(b[i+$1])} }
        let count=int(0)
        guard (1...400_000).contains(count), (4+10*count...4+73*count).contains(b.count) else {return nil}
        var pos=4, rows=[Int:[String:String]](), conflicts=Set<Int64>()
        for _ in 0..<count {
            guard pos+9<=b.count else{return nil}
            let service=int(pos),station=int(pos+4),n=Int(b[pos+8]);pos+=9
            guard service<trainCount,stations.indices.contains(station),(1...64).contains(n),pos+n<=b.count,
                  let text=String(bytes:b[pos..<pos+n],encoding:.utf8), !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else{return nil}
            pos+=n
            let key=Int64(service)<<32 | Int64(station), name=stations[station]
            guard !conflicts.contains(key) else{continue}
            if let prior=rows[service]?[name],prior != text {rows[service]?[name]=nil;conflicts.insert(key)}
            else {rows[service,default:[:]][name]=text}
        }
        return pos==b.count ? rows:nil
    }

    mutating func attachPlatformReferences(resources:[String:Data],trains:[String],stations:[String]) {
        let hits=resources.compactMap { name,bytes in
            name.hasSuffix(".dat") ? Self.platformTable(bytes,trainCount:trains.count,stations:stations):nil
        }
        guard hits.count==1,let rows=hits.first else{return}
        for i in services.indices {
            let s=services[i]
            guard trains.indices.contains(s.id),trains[s.id]==s.train,let found=rows[s.id] else{continue}
            let occurrences=Dictionary(grouping:s.stops,by:\.stationKey)
            let selected=found.filter{occurrences[RailStationCall.key($0.key)]?.count==1}
            if !selected.isEmpty {services[i].platformReferences=selected}
        }
    }

    /// Upgrade an old *in-memory* conversion with the publisher's dictionaries from the same package.
    /// The original JSON and the user's current timetable library are never overwritten.
    public mutating func attachArchivedPlatforms(table:Data, trainNames:Data, stationNames:Data, editionText:Data) {
        guard String(data:editionText,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)==edition.replacingOccurrences(of:"-",with:""),
              let trains=Self.dictionary(trainNames), let stations=Self.dictionary(stationNames),
              stations.count==stationCount, services.allSatisfy({trains.indices.contains($0.id) && trains[$0.id]==$0.train}) else{return}
        attachPlatformReferences(resources:["platform.dat":table],trains:trains,stations:stations)
    }
}

public enum LuluPlatformMatch {
    /// Return edition references only for a unique station call on a matching train, local clock,
    /// neighbouring stops and origin date. Neither a gate nor geometry can be inferred here.
    public static func labels(_ services:[LuluTimetableSnapshot.Service], aliases:Set<String>, origin:String,
                              boardDay:String, calls:[RailTimetable.Stop], at i:Int) -> [String] {
        guard i>0,i+1<calls.count,RailCivilDate.valid(origin),RailCivilDate.valid(boardDay),
              let arr=calls[i].arrival,let dep=calls[i].departure,
              let dayA=RailCivilDate.addingDays(arr/1440,to:boardDay),let dayD=RailCivilDate.addingDays(dep/1440,to:boardDay),
              calls.filter({$0.stationKey==calls[i].stationKey}).count==1 else{return []}
        var labels=Set<String>(), missing=false
        for s in services where s.validFrom<=origin && origin<=s.validThrough &&
            !LuluRouteDatabase.trainNames(s.train).isDisjoint(with:aliases) {
            let stops=s.stops, positions=stops.indices.filter{stops[$0].stationKey==calls[i].stationKey}
            guard positions.count==1,let j=positions.first,j>0,j+1<stops.count,
                  stops[j-1].stationKey==calls[i-1].stationKey,stops[j+1].stationKey==calls[i+1].stationKey,
                  let a=stops[j].arrival,let d=stops[j].departure,a%1440==arr%1440,d%1440==dep%1440,
                  RailCivilDate.addingDays(a/1440,to:origin)==dayA,RailCivilDate.addingDays(d/1440,to:origin)==dayD else{continue}
            if let label=s.platformReferences?[stops[j].station] { labels.insert(label) } else {missing=true}
        }
        return missing ? [] : labels.sorted()
    }
}
