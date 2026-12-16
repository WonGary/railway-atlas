import Foundation

/// Public train timetables cached on this device. Does not read ticket price, passenger, seat, or notes.
public actor HistoricalPassengerRoutes {
    struct Sheet: Decodable {
        struct Call: Decodable {
            let station_name,station_no,arrive_time,start_time:String
            let arrive_day_diff,mileage:Int
            let station_train_code:String?
        }
        let trainNumber,train_codes,version:String
        let stops:[Call]
    }
    public struct Evidence:Sendable {
        public let table:RailTimetable
        public let kilometres:[Int]
        public let editions:[String]
        /// Public run numbers shared by every dated witness (a train can change number en route).
        public let trainNumbers:Set<String>
        public internal(set) var displayNumbers:Set<String> = []
        public internal(set) var callNumbers:[String?] = []
        public var numberChanges:[Int] {
            guard callNumbers.count==table.stops.count else{return []}
            return callNumbers.indices.dropFirst().filter { i in
                guard let previous=callNumbers[i-1],let next=callNumbers[i] else{return false}
                return previous != next
            }
        }
        /// Distant editions can supply candidate calls without establishing the itinerary on the ticket date.
        public internal(set) var referenceOnly = false
        public internal(set) var corridorDistance = false
        var corridorSignature:[String] = []
        var originDay:String? = nil
        public var originDayForMatching:String? {originDay}
        public func confirmsCorridor(_ plan:LuluRoutePlan)->Bool {
            guard corridorDistance else{return true}
            return !corridorSignature.isEmpty && corridorSignature==plan.nodes.indices.map { i in
                "\(plan.nodes[i].station)\u{1f}\(plan.nodes[i].kilometre)\u{1f}\(i<plan.edges.count ? plan.edges[i].lineName : "")"
            }
        }
        public var routingTrain:String { trainNumbers.sorted().joined(separator:"/") }
        /// PublicPassengerCalendar only records a corridor signature when at
        /// least two editions agree. Reuse its exact nodes for a reference leg.
        public func referenceLegPlan() throws -> LuluRoutePlan? {
            guard corridorDistance, !referenceOnly, table.stops.count==2,
                  kilometres.count==2, kilometres.first==0,
                  (2...5000).contains(corridorSignature.count) else{return nil}
            var nodes=[LuluRoutePlan.Node](), edges=[LuluRoutePlan.Edge]()
            for (index,mark) in corridorSignature.enumerated() {
                let parts=mark.components(separatedBy:"\u{1f}")
                guard parts.count==3,let distance=Int(parts[1]) else{return nil}
                nodes.append(.init(station:parts[0],code:"",kilometre:distance))
                if index+1<corridorSignature.count {
                    guard !parts[2].isEmpty else{return nil}
                    edges.append(.init(lineID:0,lineName:parts[2],aliases:[parts[2]]))
                }
            }
            guard nodes.first?.kilometre==0,nodes.last?.kilometre==kilometres.last else{return nil}
            let plan=LuluRoutePlan(providerID:"CRTransfer",edition:originDay ?? table.serviceDate,
                nodes:nodes,edges:edges,stopIndices:[0,nodes.count-1])
            try plan.validate(for:table)
            return confirmsCorridor(plan) ? plan:nil
        }
        /// Preserve the original witnesses and board-day rollover. The leg starts at kilometre zero.
        public func adjacentLeg(at index:Int) throws -> Self {
            guard kilometres.count == table.stops.count, index >= 0, index < kilometres.count-1,
                  kilometres[index+1] > kilometres[index] else {throw DataError.invalid("历史分段缺少有效站序或里程")}
            var signature=[String]()
            if corridorDistance {
                let parsed=corridorSignature.map{$0.components(separatedBy:"\u{1f}")}
                let aa=parsed.indices.filter{parsed[$0].count==3 && parsed[$0][0]==table.stops[index].station && Int(parsed[$0][1])==kilometres[index]}
                let bb=parsed.indices.filter{parsed[$0].count==3 && parsed[$0][0]==table.stops[index+1].station && Int(parsed[$0][1])==kilometres[index+1]}
                guard aa.count==1,bb.count==1,aa[0]<bb[0] else{throw DataError.invalid("经由分段的站所或里程不唯一")}
                for i in aa[0]...bb[0] {
                    guard parsed[i].count==3,let k=Int(parsed[i][1]) else{throw DataError.invalid("经由分段缺少里程标")}
                    signature.append("\(parsed[i][0])\u{1f}\(k-kilometres[index])\u{1f}\(i<bb[0] ? parsed[i][2] : "")")
                }
            }
            return Self(table:try table.passengerSection(indices:index...index+1),
                        kilometres:[0,kilometres[index+1]-kilometres[index]],editions:editions,trainNumbers:trainNumbers,referenceOnly:referenceOnly,corridorDistance:corridorDistance,corridorSignature:signature,originDay:originDay)
        }
    }
    private let directory:URL
    private let publicArchive: PassengerCalendarArchive?
    private var importedSheets: PassengerArchiveSheets?
    private var readSheets = false
    private var sheetURL: URL {directory.deletingLastPathComponent().appendingPathComponent("public-archive-sheets.json")}
    private var versions:[String]?
    public init(directory:URL, resources: URL? = Bundle.main.resourceURL) {
        self.directory=directory
        publicArchive = PassengerCalendarArchive(directory:directory.deletingLastPathComponent().appendingPathComponent("PublicCalendarEditions"),
                                                 resources:resources)
    }
    public func cachedTimetables(for query: DatedTrainQuery) throws -> [DatedTrainHit] {
        try publicArchive?.lookup(query) ?? []
    }
    /// The Qingdao Railway Passenger Depot identified this summer 2023 service as a loop
    /// in Qingdao Daily, 2023-07-21, p. 5. The ordered calls below are common to the
    /// RailLog 2023.03.18 and 2023.11.25 editions. They constrain direction only.
    static func loopWaypoints(for journey: RailJourney) -> [String]? {
        guard journey.date.hasPrefix("2023-07-"),
              !LuluRouteDatabase.trainNames(journey.train).isDisjoint(with: ["G6976", "G6977"]) else { return nil }
        return ["青岛北", "潍坊北", "济南东", "济南西", "曲阜东", "临沂北", "日照西", "青岛西", "青岛北"]
    }
    public func prepareEditions(_ rides:[RailJourney]) async throws -> (ready:Int, failed:Int) {
        guard let publicArchive else { throw DataError.invalid("缺少历史调图目录") }
        return try await publicArchive.prepare(Set(rides.filter(\.isPersonalTravel).map(\.date)))
    }
    public func importArchiveSheets(_ url:URL)throws -> Int {
        let addition=try PassengerArchiveSheets.read(url)
        var existing=FileManager.default.fileExists(atPath:sheetURL.path) ? try PassengerArchiveSheets.read(sheetURL) : .init(version:1,sheets:[])
        let before=existing.sheets.count
        var seen=Set(existing.sheets)
        for sheet in addition.sheets where seen.insert(sheet).inserted {existing.sheets.append(sheet)}
        let bytes=try JSONEncoder().encode(existing)
        guard existing.sheets.count<=12000,bytes.count<=16_000_000 else {throw DataError.invalid("本机历史资料超过容量上限")}
        try FileManager.default.createDirectory(at:sheetURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try bytes.write(to:sheetURL,options:.atomic)
        importedSheets=existing;readSheets=true
        return existing.sheets.count-before
    }
    /// Explicit user action only. The server sees public train numbers and published edition
    /// identifiers. Ticket dates, IDs, endpoints, price, passenger names and notes stay local.
    public func prepare(_ rides:[RailJourney]) async throws -> (found:Int,empty:Int,unavailable:Int) {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let config=URLSessionConfiguration.ephemeral;config.httpShouldSetCookies=false
        config.timeoutIntervalForRequest=12;config.timeoutIntervalForResource=24
        let session=URLSession(configuration:config);defer{session.invalidateAndCancel()}
        func get(_ path:String,_ query:[URLQueryItem]=[]) async throws -> Data {
            var u=URLComponents();u.scheme="https";u.host="api.raillog.top";u.path="/api/train-timetables"+path
            if !query.isEmpty {u.queryItems=query}
            guard let url=u.url else{throw DataError.invalid("历史时刻地址无效")}
            let (bytes,res)=try await session.bytes(from:url)
            defer{bytes.task.cancel()}
            guard let h=res as? HTTPURLResponse,h.statusCode==200,h.url?.host==u.host,h.url?.scheme=="https",
                  h.expectedContentLength<=1_500_000 else{throw DataError.invalid("历史时刻源暂不可用")}
            var data=Data()
            for try await b in bytes {
                guard data.count<1_500_000 else{throw DataError.invalid("历史时刻资料超限")};data.append(b)
            }
            return data
        }
        let raw=try await get("/versions"),list=try JSONDecoder().decode([String].self,from:raw)
        guard !list.isEmpty,list.count<=10000,list.allSatisfy({RailCivilDate.valid($0.replacingOccurrences(of:".",with:"-"))}) else{throw DataError.invalid("历史时刻版本列表无效")}
        let editions=Array(Set(list)).sorted()
        try raw.write(to:directory.appendingPathComponent("versions.json"),options:.atomic);versions=editions
        var jobs=[String:(String,String)]()
        for ride in rides where ride.isPersonalTravel {
            let codes = LuluRouteDatabase.trainNames(ride.train).filter { $0.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil }
            let date=ride.date.replacingOccurrences(of:"-",with:".")
            guard let i=editions.lastIndex(where:{$0<=date}) else{continue}
            let earliest = RailCivilDate.addingDays(-14,to:ride.date)?.replacingOccurrences(of:"-",with:".") ?? date
            let first = editions.lastIndex(where: { $0 <= earliest }) ?? 0
            for index in first...min(i+1,editions.count-1) {
                let v=editions[index]
                for code in codes { jobs[v+"_"+code]=(v,code) }
            }
        }
        var found=0,empty=0,failed=0
        for key in jobs.keys.sorted() {
            try Task.checkCancellation()
            let (v,code)=jobs[key]!,url=directory.appendingPathComponent(key+".json")
            do {
                let old=(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize).flatMap{$0<=1_500_000 ? try? Data(contentsOf:url):nil}
                if let old,let s=try? JSONDecoder().decode(Sheet.self,from:old),s.version==v,s.trainNumber==code,!s.stops.isEmpty {
                    found+=1; continue
                }
                let bytes=try await get("",[.init(name:"trainNumber",value:code),.init(name:"version",value:v)])
                let s=try JSONDecoder().decode(Sheet.self,from:bytes)
                guard s.version==v,s.trainNumber==code,s.stops.count<=250 else{failed+=1;continue}
                try bytes.write(to:url,options:.atomic)
                if s.stops.isEmpty {empty+=1} else {found+=1}
            } catch {try Task.checkCancellation();failed+=1}
        }
        return (found,empty,failed)
    }
    public func evidence(for j:RailJourney)throws->Evidence? {
        let local = try logEvidence(for:j)
        let indexed = try calendarLocation().flatMap { try PublicPassengerCalendar.evidence(at:$0, for:j) }
        if let dated = try indexed ?? publicArchive?.evidence(for:j) {
            var combined=dated
            if let local,
               dated.originDay == local.originDay, dated.table.stops.elementsEqual(local.table.stops, by: { $0.sameCall(as: $1) }),
               !local.referenceOnly, !dated.trainNumbers.isDisjoint(with:local.trainNumbers) {
                combined.displayNumbers=local.trainNumbers
                combined.callNumbers=local.callNumbers
            }
            if dated.kilometres.isEmpty, let local,
               dated.originDay == local.originDay, dated.table.stops.elementsEqual(local.table.stops, by: { $0.sameCall(as: $1) }),
               !local.kilometres.isEmpty, !dated.trainNumbers.isDisjoint(with:local.trainNumbers) {
                var table = dated.table
                table.source.note += " 区间各站和到发时刻也与 RailLog 快照相符，里程据 " + local.editions.joined(separator:" / ") + "。"
                return Evidence(table:table,kilometres:local.kilometres,editions:dated.editions+local.editions,
                                trainNumbers:dated.trainNumbers.intersection(local.trainNumbers),displayNumbers:combined.displayNumbers,
                                callNumbers:combined.callNumbers,originDay:dated.originDay)
            }
            return combined
        }
        if let local, !local.referenceOnly {return local}
        if !readSheets {
            if FileManager.default.fileExists(atPath:sheetURL.path) { importedSheets=try PassengerArchiveSheets.read(sheetURL) }
            readSheets=true
        }
        return try importedSheets?.evidence(j) ?? local
    }
    private func calendarLocation()->URL? {
        let installed=directory.deletingLastPathComponent().appendingPathComponent("public-passenger-calendar.sqlite")
        let bundled=Bundle.main.resourceURL?.appendingPathComponent("public-passenger-calendar.sqlite")
        return FileManager.default.fileExists(atPath:installed.path) ? installed:bundled
    }
    public func bracketedPlan(for ev:Evidence,rejectConflicts:Bool=false)throws->(LuluRoutePlan,[String])? {
        guard let day=ev.originDay,let url=calendarLocation() else{return nil}
        return try PublicPassengerCalendar.bracketedPlan(at:url,for:ev,origin:day,rejectConflicts:rejectConflicts)
    }
    private func logEvidence(for j:RailJourney)throws->Evidence? {
        let versions:[String]
        if let cached=self.versions {versions=cached} else {
            let p=directory.appendingPathComponent("versions.json")
            guard FileManager.default.fileExists(atPath:p.path) else {return nil}
            let all=try JSONDecoder().decode([String].self,from:Data(contentsOf:p))
            guard all.count<=10000,all.allSatisfy({RailCivilDate.valid($0.replacingOccurrences(of:".",with:"-"))}) else {throw DataError.invalid("历史快照索引格式无效")}
            versions=Array(Set(all)).sorted();self.versions=versions
        }
        var candidates = [Evidence]()
        for code in LuluRouteDatabase.trainNames(j.train).sorted()
        where code.range(of:#"^[A-Z]{0,3}[0-9]{1,6}$"#,options:.regularExpression) != nil {
            if let result = try logEvidence(for:j,code:code,versions:versions) { candidates.append(result) }
        }
        guard let first=candidates.first else { return nil }
        guard candidates.allSatisfy({ $0.table.stops == first.table.stops && $0.kilometres == first.kilometres && $0.originDay == first.originDay }) else {
            throw DataError.invalid("同组车次号的历史停站或里程不一致，需要核对乘车区间")
        }
        var answer=first
        if !candidates.allSatisfy({$0.callNumbers==first.callNumbers}) {answer.callNumbers=[]}
        return answer
    }
    private func logEvidence(for j:RailJourney, code:String, versions:[String]) throws -> Evidence? {
        let day=j.date.replacingOccurrences(of:"-",with:".")
        guard let prior=versions.lastIndex(where:{$0<=day}) else {return nil}
        func read(_ v:String, checkDeparture: Bool = true)throws->([RailTimetable.Stop],[Int],String,Set<String>,[String?])? {
            let file=directory.appendingPathComponent("\(v)_\(code).json")
            guard let size=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<1_500_000 else {return nil}
            let s=try JSONDecoder().decode(Sheet.self,from:Data(contentsOf:file))
            guard s.version==v,s.trainNumber.uppercased()==code,
                  LuluRouteDatabase.trainNames(s.train_codes).contains(code),(2...250).contains(s.stops.count) else {return nil}
            let ranges = RailStationCall.ranges(in: s.stops.map(\.station_name), from: j.from, to: j.to)
            let matching = ranges.filter { !checkDeparture || j.departure.isEmpty || s.stops[$0.lowerBound].start_time == j.departure }
            guard matching.count == 1, let range = matching.first else {return nil}
            let a = range.lowerBound, calls=s.stops[range];var stops:[RailTimetable.Stop]=[],km:[Int]=[]
            var boardDay=0,prev = -1
            for (i,c) in calls.enumerated() {
                guard Int(c.station_no)==a+i+1,(0...14).contains(c.arrive_day_diff),c.mileage>=0,
                      !c.station_name.isEmpty,c.station_name.count<=80 else {return nil}
                let arr=RailCivilDate.minute(c.arrive_time),dep=RailCivilDate.minute(c.start_time)
                let departureDay=c.arrive_day_diff + ((arr != nil && dep != nil && dep!<arr!) ? 1:0)
                if i==0 {
                    guard let dep,!checkDeparture || j.departure.isEmpty || RailCivilDate.minute(j.departure)==dep else{return nil}
                    boardDay=departureDay
                }
                let arrive=i==0 ? nil:arr.map{(c.arrive_day_diff-boardDay)*1440+$0}
                let depart=i==calls.count-1 ? nil:dep.map{(departureDay-boardDay)*1440+$0}
                guard (i==0 || arrive != nil),(i==calls.count-1 || depart != nil),
                      arrive.map({$0>=prev}) ?? true, depart.map({$0 >= (arrive ?? prev)}) ?? true,
                      km.last.map({c.mileage-calls.first!.mileage >= $0}) ?? true else {return nil}
                prev=depart ?? arrive ?? prev
                stops.append(.init(c.station_name,arrival:arrive,departure:depart));km.append(c.mileage-calls.first!.mileage)
            }
            guard let origin=RailCivilDate.addingDays(-boardDay,to:j.date),km.last ?? 0 > 0 else {return nil}
            let aliases=LuluRouteDatabase.trainNames(s.train_codes)
            let numbers=calls.map { call -> String? in
                guard let number=call.station_train_code?.uppercased(),aliases.contains(number) else{return nil}
                return number
            }
            return (stops,km,origin.replacingOccurrences(of:"-",with:"."),aliases,numbers)
        }
        // Boarding after midnight belongs to the originating train's day, not necessarily the ticket date's edition.
        var idx=prior
        // The boarding date can be in the next edition even if that edition changed the departure time.
        // Match each possible originating edition to its own date range.
        let earliest = RailCivilDate.addingDays(-14,to:j.date)?.replacingOccurrences(of:"-",with:".") ?? day
        let first = versions.lastIndex(where:{$0<=earliest}) ?? 0
        let possible = try (first...prior).filter { i in
            guard let row=try read(versions[i]), versions[i]<=row.2 else {return false}
            return i+1==versions.count || row.2<versions[i+1]
        }
        guard possible.count==1, let selected=possible.first else{return nil}
        idx=selected
        let v=versions[idx]
        guard let (calls,km,origin,priorNumbers,priorCalls)=try read(v),v<=origin else{return nil}
        var callNumbers=priorCalls
        var evidence=[v], sharedOnly=false, ticketAndBothEditionsAgree=false
        var matchedCalls=calls, matchedKm=km, numbers=priorNumbers
        if v != origin {
            guard idx+1<versions.count,versions[idx+1]>origin,let (later,marks,laterOrigin,laterNumbers,laterCalls)=try read(versions[idx+1],checkDeparture:false),
                  laterOrigin==origin,marks.last==km.last else{return nil}
            if priorCalls != laterCalls || later.map(\.stationKey) != calls.map(\.stationKey) {callNumbers=[]}
            numbers.formIntersection(laterNumbers)
            ticketAndBothEditionsAgree = !j.departure.isEmpty && later.elementsEqual(calls, by: { $0.sameCall(as: $1) }) && marks == km
            if later.map(\.stationKey) != calls.map(\.stationKey) || marks != km {
                // A changed stopping pattern does not establish a changed line. Only
                // accept strict nesting: every station and relative mileage of the
                // shorter snapshot must occur in the longer, in order and uniquely.
                guard calls.count != later.count, min(calls.count,later.count)>=3 else{return nil}
                let priorIsShorter=calls.count<later.count
                let shorter=priorIsShorter ? calls:later, distance=priorIsShorter ? km:marks
                let longer=priorIsShorter ? later:calls, longKm=priorIsShorter ? marks:km
                guard let positions = RailStationCall.alignment(shorter.map(\.station), in: longer.map(\.station)),
                      positions.map({ longKm[$0] }) == distance else {return nil}
                matchedCalls=priorIsShorter ? calls : positions.map { calls[$0] };matchedKm=distance;sharedOnly=true
            }
            evidence.append(versions[idx+1])
        }
        let loc=directory.appendingPathComponent("\(v)_\(code).json")
        let stamp=(try? loc.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date()
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        let d=calendar.dateComponents([.year,.month,.day],from:stamp)
        let days = evidence.compactMap {PublicPassengerCalendar.day($0.replacingOccurrences(of:".",with:"-"))}
        let widelySpaced = days.count == 2 && days[1] - days[0] > 31
        let referenceOnly = widelySpaced && !ticketAndBothEditionsAgree
        let source=RailEvidence(title:(referenceOnly ? "RailLog 历史参考版次 · " : "RailLog 历史时刻快照 · ")+evidence.joined(separator:" / "),
            url:"https://api.raillog.top/api/train-timetables?trainNumber=\(code)&version=\(v)",
            retrievedOn:String(format:"%04d-%02d-%02d",d.year!,d.month!,d.day!),
            note:"已核对始发日所属版次、车次、方向和票面发时。\(sharedOnly ? "两版增减了停站，仅显示共同站及相同里程。" : "")\(referenceOnly ? "两版相隔 \(days[1] - days[0]) 天，票面及两版时刻不足以确定当期停站。" : (ticketAndBothEditionsAgree ? "票面发时与前后两版相符，区间各站到发时刻和里程一致。径路按快照重建。" : "径路按历史快照重建。"))")
        let tt=RailTimetable(id:"history:\(j.id.uuidString):\(v)",train:j.train,serviceDate:j.date,source:source,stops:matchedCalls)
        try tt.validate();return Evidence(table:tt,kilometres:matchedKm,editions:evidence,trainNumbers:numbers,
            callNumbers:referenceOnly ? [] : callNumbers,referenceOnly:referenceOnly,originDay:origin.replacingOccurrences(of:".",with:"-"))
    }
}

extension RailTrackJourney {
    public static func joinHistoricalLegs(_ ev:HistoricalPassengerRoutes.Evidence,legs:[[Coordinate]]) -> Self {
        Self(id:"historic-legs/\(ev.table.id)",train:ev.table.train,serviceDate:ev.table.serviceDate,
             stations:ev.table.stops.map(\.station),legs:legs,source:ev.table.source)
    }
}
