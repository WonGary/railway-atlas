import Foundation

/// Provider line topology and train-specific routings, separate from map geometry.
public struct LuluRouteDatabase: Codable, Equatable, Sendable {
    public struct Station: Codable, Equatable, Sendable {
        public var name: String
        public var code: String
        public var kilometre: Int
    }
    public struct Line: Codable, Equatable, Sendable {
        public var id: Int
        public var name: String
        public var stations: [Station]
    }
    public struct Part: Codable, Hashable, Sendable {
        public var from: String
        public var lineID: Int
    }
    public struct Route: Codable, Equatable, Sendable {
        public var id: String
        public var end: String
        public var parts: [Part]
        // The public catalogue also contains six-character prefixes (499000C649210).
        // Keep the full provider ID. The train field precedes the two-character suffix.
        public var train: String { String(id.dropLast(2).suffix(5).drop(while: { $0 == "0" })) }
    }
    public let lines: [Line]
    public let routes: [Route]
    private let byID: [Int:Line]
    private let byTrain: [String:[Route]]
    private let stationLines: [String:[Int:Int]]
    fileprivate struct PathKey: Hashable, Sendable {let parts:[Part], end:String}
    public struct CorridorLookup: Sendable {
        fileprivate let parts:[PathKey]
        fileprivate let first:[String:[Int]]
        fileprivate let database:LuluRouteDatabase
        fileprivate init(database:LuluRouteDatabase) {
            self.database=database
            let lines=database.byID,routes=database.routes
            // Distinct services often share the entire path. Index each physical pattern once,
            // not every date, number or station pair in the nationwide catalogue.
            var unique=Set<PathKey>(),groups=[[Int]:Set<String>](), keys=[PathKey](), first=[String:[Int]]()
            let positions=lines.mapValues { line in
                Dictionary(grouping:line.stations.indices,by:{line.stations[$0].name})
            }
            for route in routes {
                let key=PathKey(parts:route.parts,end:route.end)
                guard unique.insert(key).inserted else { continue }
                var starts=Set<String>(), valid=true
                for (i,part) in key.parts.enumerated() {
                    let dest=i+1 < key.parts.count ? key.parts[i+1].from:key.end
                    guard let map=positions[part.lineID],let a=map[part.from],a.count==1,let b=map[dest],b.count==1,a[0] != b[0],
                          let line=lines[part.lineID] else {valid=false;break}
                    let idx=[part.lineID,min(a[0],b[0]),max(a[0],b[0])]
                    if groups[idx]==nil {groups[idx]=Set(line.stations[idx[1]...idx[2]].map(\.name))}
                    starts.formUnion(groups[idx]!)
                }
                // An ambiguous part must not be silently discarded as if it were negative evidence.
                // Index the possible endpoints; a relevant unresolved pattern vetoes consensus later.
                if !valid {
                    starts=Set(key.parts.flatMap{lines[$0.lineID]?.stations.map(\.name) ?? []})
                }
                let id=keys.count;keys.append(key); for s in starts {first[s,default:[]].append(id)}
            }
            self.parts=keys;self.first=first
        }
        public func plan(from:String,to:String,kilometres:Int,edition:String)throws -> LuluRoutePlan? {
            try database.commonPassengerSection(from:from,to:to,kilometres:kilometres,edition:edition,index:self)
        }
    }
    public func corridorLookup() -> CorridorLookup { CorridorLookup(database:self) }
    private enum CodingKeys: String,CodingKey { case lines,routes }
    public init(lines:[Line],routes:[Route]) {
        self.lines=lines; self.routes=routes
        let lookup=Dictionary(lines.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        byID=lookup
        byTrain=Dictionary(grouping:routes,by:\.train)
        var stations=[String:[Int:Int]]()
        for line in lines {
            for s in line.stations where stations[s.name]?[line.id] == nil {
                stations[s.name,default:[:]][line.id]=s.kilometre
            }
        }
        stationLines=stations
    }
    public init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        self.init(lines:try c.decode([Line].self,forKey:.lines),routes:try c.decode([Route].self,forKey:.routes))
    }
    public static func ==(a:Self,b:Self)->Bool { a.lines==b.lines && a.routes==b.routes }

    public static func recognizes(_ data: Data) -> Bool {
        data.count > 18 && String(data: data.subdata(in: 9..<18), encoding: .utf8) == "线路名"
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 8_000_000, recognizes(data) else { throw invalid("线路资源标识无效") }
        var reader = Reader(bytes: [UInt8](data))
        let count = try reader.count(1...5000)
        var lines: [Line] = []
        for _ in 0..<count {
            let id = try reader.integer(), name = try reader.string(), n = try reader.count(1...5000)
            var stations: [Station] = []
            for _ in 0..<n {
                let name = try reader.string(), code = try reader.string()
                _ = try reader.integer() // Reserved field, commonly 0xffffffff.
                stations.append(.init(name: name, code: code, kilometre: try reader.integer()))
            }
            if id != 0 { lines.append(.init(id: id, name: name, stations: stations)) }
        }
        var routes: [Route] = []
        for _ in 0..<(try reader.count(1...100_000)) {
            let id = try reader.string(), end = try reader.string(), n = try reader.count(1...1000)
            var parts: [Part] = []
            for _ in 0..<n { parts.append(.init(from: try reader.string(), lineID: try reader.integer())) }
            routes.append(.init(id: id, end: end, parts: parts))
        }
        guard reader.offset == reader.bytes.count else { throw invalid("线路资源有未识别尾部") }
        let result = Self(lines: lines, routes: routes)
        try result.validate()
        return result
    }

    public func validate() throws {
        let ids = Set(lines.map(\.id))
        guard (1...5000).contains(lines.count), ids.count == lines.count,
              (1...100_000).contains(routes.count),
              Set(routes.map(\.id)).count == routes.count else { throw Self.invalid("线路或径路编号重复") }
        for line in lines {
            guard !line.name.isEmpty, line.name.count <= 100, (1...5000).contains(line.stations.count),
                  line.stations.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 80 && $0.code.count <= 20
                    && (0...100_000).contains($0.kilometre) }) else { throw Self.invalid("线路站表无效") }
        }
        for route in routes {
            let extended = route.id.utf8.count == 13 &&
                route.id.range(of: #"^[0-9]{5}0[A-Z][0-9]{6}$"#, options: .regularExpression) != nil
            guard route.id.utf8.count == 12 || extended, route.id.utf8.allSatisfy({ (32...126).contains($0) }), !route.train.isEmpty,
                  !route.end.isEmpty, (1...1000).contains(route.parts.count),
                  route.parts.allSatisfy({ ids.contains($0.lineID) && !$0.from.isEmpty }) else {
                throw Self.invalid("列车径路引用无效")
            }
        }
    }

    public static func trainNames(_ value: String) -> Set<String> {
        let pieces = value.uppercased().split(separator: "/").map(String.init)
        guard let first = pieces.first else { return [] }
        var result: Set<String> = [first]
        for part in pieces.dropFirst() {
            if part.first?.isLetter == true { result.insert(part) }
            else { result.insert(String(first.dropLast(part.count)) + part) }
        }
        return result
    }

    /// Stop order AND every cumulative mileage must agree. A matching train
    /// number alone never authorizes borrowing another revision's routing.
    public func plan(for service: LuluTimetableSnapshot.Service, edition: String) throws -> LuluRoutePlan {
        let names = Self.trainNames(service.train)
        let candidates = names.flatMap { byTrain[$0] ?? [] }.sorted { $0.id < $1.id }
        var plans: [LuluRoutePlan] = []
        for candidate in candidates {
            guard let plan = try? expand(candidate, edition: edition),
                  plan.nodes.first.map({ RailStationCall.key($0.station) }) == service.stops.first?.stationKey,
                  plan.nodes.last.map({ RailStationCall.key($0.station) }) == service.stops.last?.stationKey else { continue }
            var selected = plan, cursor = 0, indices: [Int] = []
            for (i, stop) in service.stops.enumerated() {
                let km = service.kilometreMarks[i] - (service.kilometreMarks.first ?? 0)
                guard let index = selected.nodes.indices.dropFirst(cursor).first(where: {
                    RailStationCall.key(selected.nodes[$0].station) == stop.stationKey && abs(selected.nodes[$0].kilometre - km) <= 1
                }) else { indices = []; break }
                indices.append(index); cursor = index + 1
            }
            guard indices.count == service.stops.count, indices.first == 0, indices.last == selected.nodes.count - 1 else { continue }
            selected.stopIndices = indices
            if !plans.contains(where: { $0.nodes == selected.nodes && $0.edges == selected.edges }) { plans.append(selected) }
        }
        guard plans.count == 1 else {
            throw Self.invalid(plans.isEmpty ? "该车次尚无与停站及里程一致的径路，请同步或核对日期"
                               : "该车次存在多个不同径路，需核对版本后再绘图")
        }
        return plans[0]
    }

    /// Match the boarded section independently of changes elsewhere on a train's run.
    /// All dated calls and their relative kilometres must fit one physical corridor.
    public func historicalSection(train:String, stations:[String], kilometres:[Int], edition:String) throws -> LuluRoutePlan? {
        guard stations.count >= 2, kilometres.count == stations.count,zip(kilometres,kilometres.dropFirst()).allSatisfy({$0 <= $1}),
              let first=stations.first,let final=kilometres.last,final>kilometres[0] else {return nil}
        var answer:LuluRoutePlan?
        for r in Self.trainNames(train).flatMap({byTrain[$0] ?? []}) {
            guard let full=try? expand(r,edition:edition) else {continue}
            for a in full.nodes.indices where RailStationCall.key(full.nodes[a].station) == RailStationCall.key(first) {
                var indices=[a], cursor=a+1
                for i in 1..<stations.count {
                    let km=kilometres[i]-kilometres[0]
                    let choices=full.nodes.indices.dropFirst(cursor).filter {
                        RailStationCall.key(full.nodes[$0].station)==RailStationCall.key(stations[i]) && abs(full.nodes[$0].kilometre-full.nodes[a].kilometre-km)<=1
                    }
                    guard choices.count==1,let n=choices.first else {indices=[];break}
                    indices.append(n);cursor=n+1
                }
                guard indices.count==stations.count,let b=indices.last else {continue}
                var p=full
                let offset=full.nodes[a].kilometre
                p.nodes=full.nodes[a...b].map{var n=$0;n.kilometre-=offset;return n}
                p.edges=Array(full.edges[a..<b]);p.stopIndices=indices.map{$0-a}
                if let answer,answer.nodes != p.nodes || answer.edges != p.edges {
                    throw Self.invalid("历史停站和里程对应不止一条线路")
                }
                answer=p
            }
        }
        return answer
    }

    /// A 12-byte, case-sensitive operating key is scoped to its verified timetable.
    /// Require the full route, not just the passenger's two stops. A sighting of
    /// the same key with different geometry must be reported to the caller.
    public func datedPlan(_ proof:DatedServiceKey,edition:String)throws -> LuluRoutePlan? {
        guard let row=routes.first(where:{$0.id==proof.id}) else{return nil}
        for (i,part) in row.parts.enumerated() {
            let to=i+1<row.parts.count ? row.parts[i+1].from:row.end
            guard let line=byID[part.lineID],line.stations.filter({$0.name==to}).count==1,
                  line.stations.filter({$0.name==part.from}).count==1,to != part.from else{
                throw Self.invalid("完整服务编号指向有歧义的站所")
            }
        }
        var p=try expand(row,edition:edition)
        let pos=Dictionary(grouping:p.nodes.indices,by:{RailStationCall.key(p.nodes[$0].station)})
        let stops=proof.timetable.stops
        guard stops.count==proof.kilometres.count else{return nil}
        var indices=[Int]()
        for (s,k) in zip(stops,proof.kilometres) {
            let ii=(pos[s.stationKey] ?? []).filter { $0 > (indices.last ?? -1) && abs(p.nodes[$0].kilometre-k)<=1 }
            guard ii.count==1,let i=ii.first else{throw Self.invalid("该服务编号的全程站序或里程不符")}
            indices.append(i)
        }
        p.stopIndices=indices;try p.validate(for:proof.timetable)
        guard PassportCorridorTrack.signature(p,0,p.nodes.count-1)==proof.via else{throw Self.invalid("该服务编号的完整经由与同期线路表不符")}
        return p
    }

    /// Compare actually published through-routings (never arbitrary graph walks).
    /// Only an unambiguous common directed corridor may be passed to the geometry matcher.
    private func commonPassengerSection(from:String,to:String,kilometres:Int,edition:String,index candidatePaths:CorridorLookup) throws -> LuluRoutePlan? {
        guard !from.isEmpty,from != to,kilometres>0,let a=candidatePaths.first[from],let b=candidatePaths.first[to] else{return nil}
        let withEnd=Set(b)
        var known:LuluRoutePlan?
        for id in a where withEnd.contains(id) {
            try Task.checkCancellation()
            let key=candidatePaths.parts[id]
            // Expand with strict, unique interchange occurrences. With an invalid through-route,
            // use only the maximal uninterrupted blocks we can prove; never cross a gap.
            var block=[Part]()
            func examine(_ parts:[Part],_ end:String)throws {
                guard !parts.isEmpty else{return}
                let path=try expand(Route(id:"common-track",end:end,parts:parts),edition:edition)
                let starts=path.nodes.indices.filter{path.nodes[$0].station==from}
                let ends=path.nodes.indices.filter{path.nodes[$0].station==to}
                for i in starts { for j in ends where j>i && abs((path.nodes[j].kilometre-path.nodes[i].kilometre)-kilometres)<=1 {
                    var p=path
                    p.nodes=path.nodes[i...j].map{var n=$0;n.kilometre-=path.nodes[i].kilometre;return n}
                    p.edges=Array(path.edges[i..<j]);p.stopIndices=[0,j-i]
                    if let known,!known.sameAlignment(as:p) {throw DataError.invalid("同站对有不同轨迹：同方向和计价里程对应多个铁路经由")}
                    known=p
                }}
            }
            for (i,part) in key.parts.enumerated() {
                let dest=i+1<key.parts.count ? key.parts[i+1].from:key.end
                guard let line=byID[part.lineID] else {continue}
                let aa=line.stations.indices.filter{line.stations[$0].name==part.from}
                let bb=line.stations.indices.filter{line.stations[$0].name==dest}
                if aa.count==1,bb.count==1,aa[0] != bb[0] {block.append(part)}
                else {
                    // The gap could conceal another alignment. Ignore a gap elsewhere on the
                    // train only if both requested stations lie on the SAME proven side.
                    let before=Set(block.flatMap{part in byID[part.lineID]?.stations.map(\.name) ?? []})
                    let gap=Set(line.stations.map(\.name))
                    let after=Set(key.parts.dropFirst(i+1).flatMap{part in byID[part.lineID]?.stations.map(\.name) ?? []})
                    if (gap.contains(from) && (gap.contains(to) || after.contains(to))) ||
                        (before.contains(from) && (gap.contains(to) || after.contains(to))) {
                        throw DataError.invalid("同站对有不同轨迹：途经的线路缺少可核对的站所")
                    }
                    try examine(block,part.from);block.removeAll()
                }
            }
            try examine(block,key.end)
        }
        return known
    }
    private func expand(_ route: Route, edition: String) throws -> LuluRoutePlan {
        var nodes: [LuluRoutePlan.Node] = [], edges: [LuluRoutePlan.Edge] = [], cumulative = 0
        for (i, part) in route.parts.enumerated() {
            guard let line = byID[part.lineID] else { throw Self.invalid("线路不存在") }
            let to = i + 1 < route.parts.count ? route.parts[i + 1].from : route.end
            guard let a = line.stations.firstIndex(where: { $0.name == part.from }),
                  let b = line.stations.firstIndex(where: { $0.name == to }), a != b else {
                throw Self.invalid("\(line.name)缺少\(part.from)或\(to)")
            }
            let ordered = a < b ? Array(line.stations[a...b]) : Array(line.stations[b...a].reversed())
            var previous = ordered[0]
            if nodes.isEmpty { nodes.append(.init(station: previous.name, code: previous.code, kilometre: 0)) }
            for station in ordered.dropFirst() {
                let distance = abs(station.kilometre - previous.kilometre)
                if station.name == previous.name && distance == 0 { previous = station; continue }
                // A shared physical section may be named for either constituent
                // line by OSM (e.g. the shared Nanguang/Guiguang approach).
                let aliases = (stationLines[previous.name] ?? [:]).compactMap { id,start -> String? in
                    guard let end=stationLines[station.name]?[id], abs(abs(end-start)-distance)<=1 else { return nil }
                    return byID[id]?.name
                }.sorted()
                edges.append(.init(lineID: line.id, lineName: line.name, aliases: aliases))
                cumulative += distance
                nodes.append(.init(station: station.name, code: station.code, kilometre: cumulative))
                previous = station
            }
        }
        return .init(providerID: route.id, edition: edition, nodes: nodes, edges: edges, stopIndices: [])
    }

    private static func invalid(_ message: String) -> DataError { .invalid("路路通径路：" + message) }
    private struct Reader {
        var bytes: [UInt8]
        var offset = 0
        mutating func integer() throws -> Int {
            guard offset + 4 <= bytes.count else { throw LuluRouteDatabase.invalid("资源被截断") }
            defer { offset += 4 }
            return (0..<4).reduce(0) { ($0 << 8) | Int(bytes[offset + $1]) }
        }
        mutating func count(_ range: ClosedRange<Int>) throws -> Int {
            let n = try integer()
            guard range.contains(n) else { throw LuluRouteDatabase.invalid("记录数超限") }
            return n
        }
        mutating func string() throws -> String {
            guard offset < bytes.count else { throw LuluRouteDatabase.invalid("字符串被截断") }
            let n = Int(bytes[offset]); offset += 1
            guard n > 0, offset + n <= bytes.count,
                  let text = String(bytes: bytes[offset..<offset + n], encoding: .utf8),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw LuluRouteDatabase.invalid("字符串无效")
            }
            offset += n; return text
        }
    }
}

public struct LuluRoutePlan: Codable, Equatable, Sendable {
    /// Providers can renumber lines or trains without changing the physical itinerary.
    /// Provider IDs never serve as a substitute for the direction, nodes, mileage or line names.
    public func sameAlignment(as other: Self) -> Bool {
        guard stopIndices == other.stopIndices, nodes.count == other.nodes.count,
              edges.count == nodes.count-1, edges.map(\.lineName) == other.edges.map(\.lineName) else {return false}
        if nodes == other.nodes {return true}
        // Old Tongzhou on the Beijing–Harbin line became Zhongcang. The new Beijing
        // Tongzhou hub is a different station. Compare a pass-through node only:
        // preserve all ticket names, dated calls, codes, kilometre marks and edges.
        // Source: Beijing Key Station Areas Administration, 2025-12-26,
        // https://www.beijing.gov.cn/ywdt/gzdt/202512/t20251226_4366443.html ;
        // signed 2025-12-19 catalogue and later Lulu line tables: SQP—TOP—12P.
        let changed=nodes.indices.filter {nodes[$0] != other.nodes[$0]}
        guard changed.count==1,let i=changed.first,i>0,i+1<nodes.count,!stopIndices.contains(i),
              edges[i-1].lineName=="京哈线",edges[i].lineName=="京哈线",
              nodes[i].code=="TOP",other.nodes[i].code=="TOP",nodes[i].kilometre==other.nodes[i].kilometre,
              nodes[i].kilometre-nodes[i-1].kilometre==8,nodes[i+1].kilometre-nodes[i].kilometre==8 else{return false}
        let previous=(nodes[i-1].station,nodes[i-1].code),next=(nodes[i+1].station,nodes[i+1].code)
        guard (previous==("双桥","SQP") && next==("高辛庄所","12P")) ||
              (previous==("高辛庄所","12P") && next==("双桥","SQP")) else{return false}
        func witnessed(_ old:Self,_ new:Self)->Bool {
            old.nodes[i].station=="通州" && new.nodes[i].station=="中仓" &&
                RailCivilDate.valid(old.edition) && RailCivilDate.valid(new.edition) &&
                old.edition <= "2025-12-19" && new.edition >= "2025-12-30"
        }
        return witnessed(self,other) || witnessed(other,self)
    }
    public struct Node: Codable, Equatable, Sendable {
        public var station: String
        public var code: String
        public var kilometre: Int
    }
    public struct Edge: Codable, Equatable, Sendable {
        public var lineID: Int
        public var lineName: String
        public var aliases: [String]
    }
    public var providerID: String
    public var edition: String
    public var nodes: [Node]
    public var edges: [Edge]
    public var stopIndices: [Int]
    public func validate(for timetable: RailTimetable) throws {
        guard (2...5000).contains(nodes.count), edges.count == nodes.count - 1,
              stopIndices.count == timetable.stops.count, stopIndices.first == 0, stopIndices.last == nodes.count - 1,
              zip(stopIndices, stopIndices.dropFirst()).allSatisfy({ $0 < $1 }),
              stopIndices.allSatisfy({ nodes.indices.contains($0) }),
              zip(stopIndices, timetable.stops).allSatisfy({ RailStationCall.key(nodes[$0].station) == $1.stationKey }),
              nodes.allSatisfy({ !$0.station.isEmpty && (0...100_000).contains($0.kilometre) }),
              zip(nodes, nodes.dropFirst()).allSatisfy({ $0.kilometre <= $1.kilometre }),
              edges.allSatisfy({ !$0.lineName.isEmpty && !$0.aliases.isEmpty }),
              RailCivilDate.valid(edition) else { throw DataError.invalid("车次径路与时刻快照不一致") }
    }
}

extension RailTrackJourney {
    /// Slice in train travel order; never reverse a wrong-direction ticket or
    /// substitute a direct line between the passenger's two station names.
    public func slice(from: String, to: String) throws -> Self {
        let pairs = RailStationCall.ranges(in: stations, from: from, to: to)
        guard pairs.count == 1 else {
            throw DataError.invalid("乘车起终点不在该车次的顺序径路上，或同名站重复，请核对")
        }
        return try slice(indices: pairs[0])
    }
    public func slice(indices: ClosedRange<Int>) throws -> Self {
        let a = indices.lowerBound, b = indices.upperBound
        guard a >= 0, a < b, b < stations.count, legs.count == stations.count - 1 else {
            throw DataError.invalid("所选区间超出列车径路")
        }
        var result = self
        result.id += "/slice/\(a)-\(b)"
        result.referenceLegs = (referenceLegs ?? []) + legs[..<a] + legs[b...]
        result.stations = Array(stations[a...b]); result.legs = Array(legs[a..<b])
        return result
    }
}

extension RailJourney {
    public mutating func updateBoardingTime() {
        guard let timetable, !LuluRouteDatabase.trainNames(train).isDisjoint(with: LuluRouteDatabase.trainNames(timetable.train)),
              let i = timetable.passengerRange(for: self)?.lowerBound ?? {
                  let matches = timetable.stops.indices.filter { timetable.stops[$0].stationKey == RailStationCall.key(from) && timetable.stops[$0].departure != nil }
                  return matches.count == 1 ? matches[0] : nil
              }(), let minute = timetable.stops[i].departure,
              let boardingDate = RailCivilDate.addingDays(minute / 1440, to: timetable.serviceDate) else { return }
        date = boardingDate
        departure = String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }
}

extension RailTimetable {
    public func passengerSection(from: String, to: String) throws -> Self {
        let pairs = RailStationCall.ranges(in: stops.map(\.station), from: from, to: to)
        guard pairs.count == 1 else { throw DataError.invalid("乘车起终点未按顺序出现在该车次中，或同名停站有歧义") }
        return try passengerSection(indices: pairs[0])
    }

    /// A station board identifies the occurrence even on a train that calls twice.
    public func passengerSection(indices: ClosedRange<Int>) throws -> Self {
        let (a, b) = (indices.lowerBound, indices.upperBound)
        guard a >= 0, a < b, b < stops.count else { throw DataError.invalid("乘车站序超出时刻表") }
        guard let departure = stops[a].departure, stops[b].arrival != nil else {
            throw DataError.invalid("乘车起终点缺少到发时刻")
        }
        let days = departure / 1440, offset = days * 1440
        guard let date = RailCivilDate.addingDays(days, to: serviceDate) else { throw DataError.invalid("乘车日期无效") }
        var result = self
        result.selectedSection = nil
        result.id += "/section/\(a)-\(b)"; result.serviceDate = date
        result.stops = Array(stops[a...b]).map { stop in
            .init(stop.station, arrival: stop.arrival.map { $0 - offset },
                  departure: stop.departure.map { $0 - offset }, coordinate: stop.coordinate)
        }
        result.stops[0].arrival = nil; result.stops[result.stops.count - 1].departure = nil
        if var plan = routing {
            try plan.validate(for: self)
            let start = plan.stopIndices[a], end = plan.stopIndices[b], km = plan.nodes[start].kilometre
            plan.nodes = Array(plan.nodes[start...end]).map { node in
                var value = node; value.kilometre -= km; return value
            }
            plan.edges = Array(plan.edges[start..<end])
            plan.stopIndices = plan.stopIndices[a...b].map { $0 - start }
            result.routing = plan
        }
        try result.validate()
        return result
    }
}
