import Foundation

/// Local extracts from versioned public timetables. Only explicitly listed originating
/// days can supply dated evidence. Snapshot references require the printed departure.
struct PassengerArchiveSheets: Codable {
    struct Stop: Codable, Hashable {
        let station:String, arrival:Int?, departure:Int?
        init(from decoder:Decoder)throws {
            var row=try decoder.unkeyedContainer()
            station=try row.decode(String.self)
            arrival=try row.decodeIfPresent(Int.self)
            departure=try row.decodeIfPresent(Int.self)
            guard row.isAtEnd else {throw DataError.invalid("历史资料的停站字段无效")}
        }
        func encode(to encoder:Encoder)throws {
            var row=encoder.unkeyedContainer()
            try row.encode(station); try row.encode(arrival); try row.encode(departure)
        }
    }
    struct Sheet: Codable, Hashable {
        let codes:[String], edition:String, source:String, days:[String], calls:[Stop], kind:String
        func validate()throws {
            guard (1...24).contains(codes.count), codes.allSatisfy({$0.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil}),
                  RailCivilDate.valid(edition), days.count<=2000, days.allSatisfy(RailCivilDate.valid),
                  (kind=="exact" && !days.isEmpty) || (kind=="reference" && days.isEmpty),
                  let url=URL(string:source),url.scheme=="https",url.host=="github.com",url.user==nil,url.password==nil,
                  url.path.range(of:#"^/[^/]+/[^/]+/(blob|tree)/[a-fA-F0-9]{40}(/|$)"#,options:.regularExpression) != nil
                else {throw DataError.invalid("历史资料缺少固定版本来源、公开车次或有效日期")}
            let table=RailTimetable(id:"archive-check",train:codes[0],serviceDate:edition,
                source:.init(title:"历史资料",url:source,retrievedOn:edition),
                stops:calls.map{.init($0.station,arrival:$0.arrival,departure:$0.departure)})
            try table.validate()
        }
    }
    var version:Int, sheets:[Sheet]
    static func read(_ url:URL)throws -> Self {
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile==true,(1...16_000_000).contains(info.fileSize ?? 0) else {throw DataError.invalid("请选择 16 MB 以内的历史停站资料 JSON")}
        let value=try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
        guard value.version==1,value.sheets.count<=12000 else {throw DataError.invalid("历史资料格式或数量无效")}
        for sheet in value.sheets {try sheet.validate()}
        return value
    }
    func evidence(_ ride:RailJourney) throws -> HistoricalPassengerRoutes.Evidence? {
        let numbers=LuluRouteDatabase.trainNames(ride.train),ticketTime=RailCivilDate.minute(ride.departure)
        var matches=[(evidence:HistoricalPassengerRoutes.Evidence, gap:Int)]()
        guard let tripDay=PublicPassengerCalendar.day(ride.date) else{return nil}
        for s in sheets where !numbers.isDisjoint(with:s.codes) {
            let ranges=RailStationCall.ranges(in: s.calls.map(\.station), from: ride.from, to: ride.to)
                .filter { r in s.calls[r.lowerBound].departure.map { ride.departure.isEmpty || ticketTime == $0 % 1440 } == true }
            guard ranges.count==1,let range=ranges.first,let dep=s.calls[range.lowerBound].departure,
                  let origin=RailCivilDate.addingDays(-(dep/1440),to:ride.date) else{continue}
            let a=range.lowerBound,b=range.upperBound
            let reference=s.kind=="reference"
            if reference {
                guard ticketTime != nil, s.edition.prefix(4)==origin.prefix(4) else{continue}
            } else if !s.days.contains(origin) {continue}
            let offset=dep/1440*1440
            let stops=(a...b).map{i in RailTimetable.Stop(s.calls[i].station,arrival:i==a ? nil:s.calls[i].arrival.map{$0-offset},
                                                         departure:i==b ? nil:s.calls[i].departure.map{$0-offset})}
            let source=RailEvidence(title:(reference ? "历史参考停站 · ":"历史开行日 · ")+s.edition,url:s.source,
                retrievedOn:String(ISO8601DateFormatter().string(from:Date()).prefix(10)),
                note:reference ? "票面车次、方向和发时与该版相符，可对照候选停站。乘车日开行资料待补。" : "原资料的开行日包含 \(origin)，已核对上车日、方向与票面发时。")
            let table=RailTimetable(id:"sheet:\(ride.id):\(s.edition)",train:ride.train,serviceDate:ride.date,source:source,stops:stops)
            try table.validate()
            matches.append((.init(table:table,kilometres:[],editions:[s.edition],trainNumbers:Set(s.codes),referenceOnly:reference,originDay:origin),
                            abs((PublicPassengerCalendar.day(s.edition) ?? tripDay)-tripDay)))
        }
        let confirmed=matches.filter{!$0.evidence.referenceOnly}
        let candidates=(confirmed.isEmpty ? matches:confirmed).sorted{($0.gap,$0.evidence.table.source.url)<($1.gap,$1.evidence.table.source.url)}
        guard let first=candidates.first?.evidence, candidates.allSatisfy({$0.evidence.table.stops==first.table.stops && $0.evidence.originDay==first.originDay}) else{return nil}
        return first
    }
}
