import CryptoKit
import Foundation
import JavaScriptCore

/// A release contains dated timetable variants and immutable groups of encoded WGS84 paths.
public actor NationalJourneyPaths {
    public static let shared = NationalJourneyPaths()
    private struct Index: Decodable {
        let version: Int
        let edition: String
        let names: [String]
        let calendars: [[String]]
        let groups: [String: String]
        let lookup: [String: [String]]
    }
    private struct Alias: Decodable {
        let names: [String], start: String, end: String
        init(from decoder: Decoder) throws {
            var items = try decoder.unkeyedContainer()
            names = try items.decode([String].self)
            start = try items.decode(String.self)
            end = try items.decode(String.self)
        }
    }
    private struct Row: Decodable {
        let id: String, c: Int, s: [[Int?]], p: [Int], k: [Int]?, a: [Alias], r: String?
    }
    private struct Group: Decodable {
        let paths: [String]
        let byNumber: [String: [(String, Row)]]
        private enum CodingKeys: String, CodingKey { case paths, trains }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            paths = try container.decode([String].self, forKey: .paths)
            let trains = try container.decode([String: [Row]].self, forKey: .trains)
            var byNumber = [String: [(String, Row)]]()
            for (primary, rows) in trains {
                for row in rows {
                    for alias in Set([primary] + row.a.flatMap(\.names)) {
                        byNumber[alias, default: []].append((primary, row))
                    }
                }
            }
            self.byNumber = byNumber
        }
    }
    private let directory: URL
    private var physicalGraph: PassengerPhysicalGraph?
    private var triedPhysicalGraph=false
    private var physicalHits=[String:PassengerPhysicalGraph.Candidate](),physicalMisses=Set<String>()
    public func stationSeparation(_ name:String,arrival:Coordinate,departure:Coordinate)->Double? {
        physicalGraph?.stationSeparation(at:name,arrival:arrival,departure:departure)
    }
    public func physicalContinuation(_ previous:PassengerPhysicalGraph.Candidate,_ next:PassengerPhysicalGraph.Candidate)->Bool {
        physicalGraph?.continues(previous,next) ?? false
    }
    public func alignedDeparture(_ next:PassengerPhysicalGraph.Candidate,after previous:PassengerPhysicalGraph.Candidate,
                                at station:String,train:String,kilometres:Double)->PassengerPhysicalGraph.Candidate? {
        physicalGraph?.alignedDeparture(next,after:previous,at:station,train:train,kilometres:kilometres)
    }
    public func illustrativeRail(from:String,to:String,train:String,km:Double?,minutes:Int?) throws -> PassengerPhysicalGraph.Candidate? {
        try loadPhysicalGraph()
        guard let graph=physicalGraph else{return nil}
        if let km,let r=try physicalPassportReference(from:from,to:to,train:train,kilometres:km,plan:nil),
           minutes.map({Self.plausibleReference(r.km,train:train,minutes:$0,fare:nil)}) ?? true {return r}
        let limit:Double
        if let km {limit=max(km*1.22,km+5)}
        else if let a=stationPin(from),let b=stationPin(to) {
            let direct=RailTrackJourney.metres(a,b)/1000
            limit=max(direct*1.7,direct+15)
        } else if let minutes {limit=Double(minutes)*(Self.lane(train)==2 ? 2.7:6.0)}
        else{return nil}
        return try graph.illustrative(from:from,to:to,train:train,km:km,minutes:minutes,maximum:limit)
    }
    private func loadPhysicalGraph() throws {
        try Task.checkCancellation()
        if !triedPhysicalGraph {
            let u=directory.deletingLastPathComponent().appendingPathComponent("rail-offline/passenger-track-v1.json")
            if let data=try? Data(contentsOf:u,options:.mappedIfSafe) { physicalGraph=try PassengerPhysicalGraph(data:data) }
            triedPhysicalGraph=true
        }
    }
    public func physicalPassportReference(from:String,to:String,train:String,kilometres:Double,plan:LuluRoutePlan?) throws -> PassengerPhysicalGraph.Candidate? {
        try loadPhysicalGraph()
        guard let graph=physicalGraph else{return nil}
        let key=[from,to,String(train.uppercased().prefix(1)),String(kilometres)].joined(separator:"\u{1f}")
        if plan==nil {
            if let found=physicalHits[key]{return found};if physicalMisses.contains(key){return nil}
        }
        let result=try graph.reference(from:from,to:to,train:train,kilometres:kilometres,plan:plan)
        if plan==nil {
            if physicalHits.count>=128 {physicalHits.removeAll(keepingCapacity:true)}
            if physicalMisses.count>=4096 {physicalMisses.removeAll(keepingCapacity:true)}
            if let result {physicalHits[key]=result}else{physicalMisses.insert(key)}
        }
        return result
    }
    private var index: Index?
    private var groups: [String: Group] = [:]
    private var recentLegs: [String:[String:[Coordinate]]] = [:]
    // Directed adjacent stop pairs in every train group. References share the original
    // encoded strings; never manufacture geometry from two station coordinates.
    private var pairIndex:[String:Set<String>]?
    private var encodedShapes = [String]()
    private var throughPairs = [String: Set<[Int]>]()
    private var departingShapes = [String:Set<Int>]()
    private var stationPins: [String:Coordinate]?
    private var passportTrackBank:PassportCorridorTrack?
    private var checkedTrackBank=false
    private var datedMapLines:PassportMappedLines?
    private var checkedDatedMap=false
    private var shideLines:PassportMappedLines?
    private var checkedShide=false
    private var ferryBank:PassportRailFerry?
    private var checkedFerry=false
    private var pairPoints:[String:[Coordinate]]=[:]
    /// 每条已发布轨迹（按编码）被几趟车走过：高速（G/C）、动车（D）、普速。
    private var shapeCounts=[String:SIMD3<Int32>]()
    /// 每趟已发布列车的完整站序与逐段轨迹编号（-1 表示缺站名或缺轨迹），用来查任意两站之间的连续轨迹。
    private var walks=[(stations:[Int32], shapes:[Int32], lane:Int)]()
    private var walksAt=[Int32:[Int32]]()
    private var nameIDs=[String:Int32]()
    private var candidateCache=[String:[MapAlternative]]()
    private var undatedPairs = [String:[MapAlternative]]()
    private struct Link {let target:Int32, shape:Int, lane:Int}
    private var links=[Int32:[Link]]()
    private var passCells=[Int:[Int]]()
    private var referencePins=[String:Coordinate]()
    private var rejectedPins=Set<String>()
    /// Missing or relocated station labels must not remove an otherwise
    /// continuous train path. Only accept a single compact station cluster.
    public func referencePin(_ station:String)throws -> Coordinate? {
        let key=RailStationCall.key(station)
        if let pin=stationPin(key) ?? referencePins[key] {return pin}
        if rejectedPins.contains(key) {return nil}
        try fillPairIndex()
        let points=(departingShapes[key] ?? []).sorted().compactMap { id -> Coordinate? in
            let path=decodedPair(encodedShapes[abs(id)-1])
            return id>0 ? path?.first:path?.last
        }
        guard points.count>=2,let anchor=points.first,
              points.allSatisfy({RailTrackJourney.metres(anchor,$0)<500}) else{
            rejectedPins.insert(key);return nil
        }
        referencePins[key]=anchor
        return anchor
    }
    private func cell(_ p:Coordinate)->Int {
        Int(floor(p.latitude*10))*4000+Int(floor(p.longitude*10))
    }
    /// Nearby points are used for indexing only. The returned fragment is cut
    /// from a published continuous shape, with multiple passages rejected.
    public func passingReference(from:String,to:String,train:String,km:Double?,minutes:Int?,
                                 origin:Coordinate?=nil,destination:Coordinate?=nil) throws -> MapAlternative? {
        try fillPairIndex()
        guard let a=try referencePin(from) ?? origin,let b=try referencePin(to) ?? destination else{return nil}
        if passCells.isEmpty {
            var ready=[Int:[Int]]()
            for (i,encoded) in encodedShapes.enumerated() {
                if i%128==0 {try Task.checkCancellation()}
                guard let p=try? Self.decode(encoded) else{continue}
                for k in Set(p.map(cell)) {ready[k,default:[]].append(i)}
            }
            passCells=ready
        }
        func near(_ p:Coordinate)->Set<Int> {
            let k=cell(p)
            var ids=Set<Int>()
            for i in -1...1 {for j in -1...1 {ids.formUnion(passCells[k+i*4000+j] ?? [])}}
            return ids
        }
        var choices=[MapAlternative]()
        let direct=RailTrackJourney.metres(a,b)/1000
        for index in near(a).intersection(near(b)).sorted() {
            try Task.checkCancellation()
            let code=encodedShapes[index]
            let counts=shapeCounts[code] ?? .zero
            guard counts[Self.lane(train)]>0 || (Self.lane(train)==1 && counts[0]>0),
                  let p=decodedPair(code),let cut=Self.passengerSlice(p,from:a,to:b) else{continue}
            let length=RailTrackJourney.length(cut)/1000
            guard km != nil || length<max(direct+15,direct*1.65) else{continue}
            let id=SHA256.hash(data:Data(code.utf8)).prefix(12).map{String(format:"%02x",$0)}.joined()
            choices.append(.init(id:"via/"+id,points:cut,kilometres:length,families:Self.mask(counts),counts:counts))
        }
        return Self.recreationalChoice(choices,train:train,minutes:minutes,km:km)
    }
    private func fillPairIndex() throws {
        if pairIndex != nil {return}
        let meta=try loadIndex()
        var pairs=[String:Set<String>]()
        var through = [String: Set<[Int]>](), ids = [String:Int](), shapes = [String]()
        var departing = [String:Set<Int>]()
        var counts = [String:SIMD3<Int32>]()
        var walkList = [(stations:[Int32], shapes:[Int32], lane:Int)](), at = [Int32:[Int32]]()
        // 同名车站可能有多个编号；查站序时按站名归一。
        var byName=[String:Int32]()
        for (i,name) in meta.names.enumerated() where byName[name]==nil { byName[name]=Int32(i) }
        for file in Set(meta.groups.values).sorted() {
            try Task.checkCancellation()
            let group=try JSONDecoder().decode(Group.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
            let geometryIDs = group.paths.map { encoded -> Int in
                if let id=ids[encoded] {return id}
                let id=shapes.count; ids[encoded]=id; shapes.append(encoded); return id
            }
            var done=Set<String>()
            for items in group.byNumber.values {
                for (primary,row) in items where done.insert(row.id).inserted {
                    guard row.p.count+1==row.s.count else{continue}
                    let lane=Self.lane(primary)
                    for p in Set(row.p) where group.paths.indices.contains(p) { counts[group.paths[p],default:.zero][lane] += 1 }
                    let stations=row.s.map { call -> Int32 in
                        guard let id=call.first ?? nil, meta.names.indices.contains(id) else { return -1 }
                        return byName[meta.names[id]] ?? Int32(id)
                    }
                    let legs=row.p.map { group.paths.indices.contains($0) ? Int32(geometryIDs[$0]) : -1 }
                    let walk=Int32(walkList.count)
                    walkList.append((stations,legs,lane))
                    for id in Set(stations) where id >= 0 { at[id,default:[]].append(walk) }
                    for (i,p) in row.p.enumerated() where group.paths.indices.contains(p) {
                        guard let a=row.s[i].first ?? nil,let b=row.s[i+1].first ?? nil,
                              meta.names.indices.contains(a),meta.names.indices.contains(b) else{continue}
                        pairs[meta.names[a]+"\u{1f}"+meta.names[b],default:[]].insert(group.paths[p])
                        departing[meta.names[a], default: []].insert(geometryIDs[p]+1)
                        departing[meta.names[b], default: []].insert(-(geometryIDs[p]+1))
                    }
                    // A non-stop historical leg can span stops made by a different train.
                    // Use contiguous legs of ONE witnessed train path, up to eight sections.
                    // Intern encoded geometry separately so repeated published rows share memory.
                    for a in row.p.indices {
                        guard let start = row.s[a].first ?? nil, meta.names.indices.contains(start) else { continue }
                        var segments = [Int]()
                        for k in a..<min(a+8,row.p.count) {
                            let p = row.p[k]
                            guard group.paths.indices.contains(p), let end = row.s[k+1].first ?? nil,
                                  meta.names.indices.contains(end) else { break }
                            segments.append(geometryIDs[p])
                            guard k > a, end != start else { continue }
                            let key = meta.names[start] + "\u{1f}" + meta.names[end]
                            through[key,default:[]].insert(segments)
                        }
                    }
                }
            }
        }
        pairIndex=pairs; throughPairs=through; encodedShapes=shapes; departingShapes=departing; shapeCounts=counts
        walks=walkList; walksAt=at; nameIDs=byName
        var seen=Set<[Int32]>()
        for walk in walks {
            for i in walk.shapes.indices {
                let a=walk.stations[i], b=walk.stations[i+1], s=walk.shapes[i]
                guard a>=0,b>=0,a != b,s>=0,seen.insert([a,b,s,Int32(walk.lane)]).inserted else{continue}
                links[a,default:[]].append(Link(target:b,shape:Int(s)+1,lane:walk.lane))
                links[b,default:[]].append(Link(target:a,shape: -Int(s)-1,lane:walk.lane))
            }
        }
    }
    /// G/C 归高速（1），D 归动车（2），其余车次归普速（4）。
    public static func family(_ train:String) -> UInt8 { 1 << UInt8(lane(train)) }
    private static func lane(_ train:String) -> Int {
        switch train.uppercased().first {
        case "G","C": 0
        case "D": 1
        default: 2
        }
    }
    private static func mask(_ c:SIMD3<Int32>) -> UInt8 {
        (c[0] > 0 ? 1 : 0) | (c[1] > 0 ? 2 : 0) | (c[2] > 0 ? 4 : 0)
    }
    private func publishedPins() -> [String:Coordinate] {
        if let stationPins { return stationPins }
        struct Published: Decodable { let names:[String], coordinates:[[Double]?] }
        var result=[String:Coordinate](),ambiguous=Set<String>()
        let url=directory.deletingLastPathComponent().appendingPathComponent("national.js")
        if let text=try? String(contentsOf:url,encoding:.utf8), text.hasPrefix("globalThis.atlasRailDirectory = "),
           let a=text.firstIndex(of:"{"),let b=text.lastIndex(of:"}"),
           let book=try? JSONDecoder().decode(Published.self,from:Data(text[a...b].utf8)),book.names.count==book.coordinates.count {
            for (n,xy) in zip(book.names,book.coordinates) {
                guard let xy,xy.count==2,xy[0]>0,xy[1]>0 else{continue}
                let p=Coordinate(xy[0],xy[1]);guard p.isValid else{continue}
                if let prior=result[n],RailTrackJourney.metres(prior,p)>200 {ambiguous.insert(n)}
                result[n]=p
            }
            for n in ambiguous {result[n]=nil}
        }
        stationPins=result;return result
    }
    /// The pin restricts trimming to the named station; it is never used as a track vertex.
    public func trimmedPassportArrival(_ incoming:[Coordinate], departing:[Coordinate], at station:String, origin:String?) -> (points:[Coordinate],note:String)? {
        guard let a=incoming.last,let b=departing.first,RailTrackJourney.metres(a,b)>120,
              let pin=publishedPins()[station] else{return nil}
        if let overlap=PassportStationJoin.trimmedArrival(incoming,departing:departing,station:pin) {
            return (overlap,"站内两段同向重叠，只绘一次。")
        }
        guard let origin,station=="郑州东",let edition=try? loadIndex().edition,
              let line=PassportStationJoin.mappedStationCut(incoming,departing:departing,station:station,pin:pin,origin:origin,atlasEdition:edition) else{return nil}
        return (line,"郑州东按 2026 年 3 月和 4 月两期站区地图裁去横向短尾，保留原图共同顶点；不据此认定当天股道（© OpenStreetMap contributors，ODbL）。")
    }
    /// Cut a published through-train's actual rail polyline at the station pin. At least one
    /// endpoint MUST be a named timetable stop of that geometry. Refuse a loop with two
    /// possible passes by the station, and retain the original geometry up to the projection.
    private func passingShapes(_ a:String,_ b:String,km:Double) -> [[Coordinate]] {
        passingMatches(a,b,km:km).map(\.points)
    }
    private func passingMatches(_ a:String,_ b:String,km:Double) -> [(signed:Int,reverse:Bool,points:[Coordinate])] {
        let pins=publishedPins()
        var found=[(signed:Int,reverse:Bool,points:[Coordinate])]()
        for (start,end,reverse) in [(a,b,false),(b,a,true)] {
            guard let target=pins[end],let origin=pins[start] else{continue}
            for signed in (departingShapes[start] ?? []).sorted() {
                guard let raw=decodedPair(encodedShapes[abs(signed)-1]) else{continue}
                let shape=signed>0 ? raw:Array(raw.reversed())
                guard RailTrackJourney.metres(shape[0],origin)<650 else{continue}
                let metres=km*1000,tolerance=max(800,metres*0.025)
                var travelled=0.0, nearest=Double.infinity, best:(Int,Coordinate)?, firstPass:Double?, ambiguous=false
                let cosine=cos(target.latitude * .pi / 180)
                for i in 1..<shape.count {
                    let u=shape[i-1],v=shape[i], dx=(v.longitude-u.longitude)*cosine,dy=v.latitude-u.latitude
                    let span=RailTrackJourney.metres(u,v),den=dx*dx+dy*dy
                    guard den>0 else{continue}
                    let f=min(1,max(0,(((target.longitude-u.longitude)*cosine)*dx+(target.latitude-u.latitude)*dy)/den))
                    let q=Coordinate(u.latitude+f*dy,u.longitude+f*(v.longitude-u.longitude))
                    let dist=RailTrackJourney.metres(q,target),at=travelled+f*span
                    if dist<=220 {
                        if let seen=firstPass,at-seen>950 { ambiguous=true;break }
                        if firstPass==nil {firstPass=at}
                        if dist<nearest,abs(at-metres)<=tolerance {nearest=dist;best=(i,q)}
                    }
                    travelled+=span
                }
                if !ambiguous,let (i,q)=best {
                    var leg=Array(shape[..<i])
                    if leg.last != q {leg.append(q)}
                    guard leg.count>=2 else{continue}
                    found.append((signed,reverse,reverse ? Array(leg.reversed()):leg))
                }
            }
        }
        return found
    }
    /// Discriminate parallel passenger corridors with the provider's intermediate
    /// stations/junctions. Path length alone is not evidence for a specific railway.
    private func fitsWaypoints(_ shape:[Coordinate], plan:LuluRoutePlan, leg:Int,datedKey:Bool=false) -> Bool {
        guard plan.stopIndices.indices.contains(leg+1), shape.count>=2 else{return false}
        let start=plan.stopIndices[leg],end=plan.stopIndices[leg+1], pins=publishedPins()
        guard end-start>=2 else{return false}
        var controls=[(Coordinate,Double)]()
        for i in (start+1)..<end {
            var pin=pins[plan.nodes[i].station]
            // There are two named Dingzhoudong stations, about 6.9 km apart. On
            // the Beijing–Guangzhou HSR the DOP passenger stop is OSM node
            // 8401357513; the catalogue's other homonym is on a different line.
            if datedKey,plan.nodes[i].station=="定州东",plan.nodes[i].code=="DOP",
               plan.edges[i-1].lineName=="京广高铁",plan.edges[i].lineName=="京广高铁",
               let old=pin,abs(old.latitude-38.463862)<0.00005,abs(old.longitude-115.124805)<0.00005 {
                pin=Coordinate(38.5077647,115.0690547)
            }
            if let p=pin {
                controls.append((p,Double(plan.nodes[i].kilometre-plan.nodes[start].kilometre)*1000))
            }
        }
        guard datedKey ? controls.count>=2 : !controls.isEmpty else{return false}
        var distances=[0.0]
        for i in 1..<shape.count {distances.append(distances[i-1]+RailTrackJourney.metres(shape[i-1],shape[i]))}
        var previous=0.0
        for (pin,km) in controls {
            var nearest=Double.infinity,best:Double?
            let cosine=cos(pin.latitude * .pi / 180), tolerance=max(1800,km*0.035)
            for i in 1..<shape.count {
                if distances[i]<max(previous,km-tolerance) {continue}
                if distances[i-1]>km+tolerance {break}
                let a=shape[i-1],b=shape[i],dx=(b.longitude-a.longitude)*cosine,dy=b.latitude-a.latitude
                let den=dx*dx+dy*dy;guard den>0 else{continue}
                let f=min(1,max(0,(((pin.longitude-a.longitude)*cosine)*dx+(pin.latitude-a.latitude)*dy)/den))
                let q=Coordinate(a.latitude+f*dy,a.longitude+f*(b.longitude-a.longitude))
                let d=RailTrackJourney.metres(pin,q),s=distances[i-1]+f*(distances[i]-distances[i-1])
                if d<nearest, s>=previous,abs(s-km)<=tolerance {nearest=d;best=s}
            }
            guard nearest<=600,let best else{return false}; previous=best
        }
        return true
    }
    private func decodedPair(_ ep: String) -> [Coordinate]? {
        if let hit = pairPoints[ep] { return hit }
        guard let shape = try? Self.decode(ep), shape.count >= 2 else { return nil }
        if pairPoints.count >= 2400 { pairPoints.removeAll(keepingCapacity:true) }
        pairPoints[ep] = shape; return shape
    }
    public struct MapAlternative: Identifiable, Sendable {
        public let id: String, points: [Coordinate], kilometres: Double
        /// Families of the published trains that ran every piece (see `family(_:)`); 0 when unknown.
        public var families: UInt8 = 0
        /// How many published shapes were merged into this corridor.
        public var witnesses = 1
        /// 走过这条走廊的已收录车次数：高速（G/C）、动车（D）、普速。
        public var counts: SIMD3<Int32> = .zero
        /// 与计价里程的相对偏差（自动补全的候选才有）。
        public var deviation = 0.0
        /// 有同期经由时：true 表示经过经由的中间站所，false 表示没有候选经过、只能示意；nil 表示没有经由可比。
        public var fitsPlan: Bool? = nil
        public init(id:String, points:[Coordinate], kilometres:Double, families:UInt8 = 0, witnesses:Int = 1,
                    counts:SIMD3<Int32> = .zero, deviation:Double = 0, fitsPlan:Bool? = nil) {
            self.id = id; self.points = points; self.kilometres = kilometres; self.families = families
            self.witnesses = witnesses; self.counts = counts; self.deviation = deviation; self.fitsPlan = fitsPlan
        }
        /// 车次数占两成以上的车型。
        public var mainFamilies: UInt8 {
            let total = max(1, counts[0] + counts[1] + counts[2])
            return (0..<3).reduce(UInt8(0)) { counts[$1] * 5 >= total ? $0 | (1 << UInt8($1)) : $0 }
        }
    }
    public func stationPin(_ name:String) -> Coordinate? { publishedPins()[RailStationCall.key(name)] }

    /// A continuous rail shape may pass a station without stopping. Interpolate
    /// only on that shape and reject multiple passes in splitTrack.
    public static func passengerSlice(_ shape:[Coordinate], from a:Coordinate, to b:Coordinate) -> [Coordinate]? {
        guard RailTrackJourney.metres(a,b)>1000,shape.count>=2 else{return nil}
        let line:[Coordinate]
        if let parts=splitTrack(shape,at:[a,b]) {line=parts[1]}
        else if let parts=splitTrack(shape,at:[b,a]) {line=Array(parts[1].reversed())}
        else{return nil}
        guard line.count>=2, RailTrackJourney.length(line)>500,
              zip(line,line.dropFirst()).allSatisfy({RailTrackJourney.metres($0,$1)<2000}) else{return nil}
        return line
    }

    public static func plausibleReference(_ km:Double, train:String, minutes:Int?, fare:Double?) -> Bool {
        guard km.isFinite,km>0,let minutes,minutes>0 else{return false}
        let ceiling:Double
        switch train.uppercased().first {
        case "G","C": ceiling=355
        case "D": ceiling=310
        case "K","Y": ceiling=125
        default: ceiling=165
        }
        guard km*60 <= ceiling*Double(minutes+1) else{return false}
        if let fare {return fare>0 && abs(km-fare)<=max(2.0,min(20,fare*0.12))}
        return true
    }

    /// 同一列车经过两站的有序轨迹。对没有计价里程的记录也可用，保留不同走向。
    private func longerPassengerPaths(_ a:String,_ b:String) throws -> [(legs:[String], reverse:Bool)] {
        guard let sa=nameIDs[a],let sb=nameIDs[b],sa != sb else{return []}
        let ids=Set(walksAt[sa] ?? []).intersection(walksAt[sb] ?? [])
        var paths=[(legs:[String],reverse:Bool)](),seen=Set<[Int32]>()
        for index in ids.sorted() {
            try Task.checkCancellation()
            let walk=walks[Int(index)]
            guard let i=walk.stations.firstIndex(of:sa),let j=walk.stations.firstIndex(of:sb),
                  i==walk.stations.lastIndex(of:sa),j==walk.stations.lastIndex(of:sb),
                  abs(j-i)>8 else{continue}
            let path=Array(walk.shapes[min(i,j)..<max(i,j)])
            guard !path.contains(-1),seen.insert(path).inserted else{continue}
            paths.append((path.map {encodedShapes[Int($0)]},j<i))
        }
        return paths
    }

    /// Two sources sometimes cut the same station approach at different points.
    /// Reuse the tail of a published rail shape, only on the reference drawing.
    /// Neither a station pin nor a straight station-to-station chord is a rail shape.
    public func overviewApproach(verified:[Coordinate],reference:[Coordinate],from:String,to:String,
                                 kilometres:Double,reverse:Bool) throws -> [Coordinate]? {
        let v=reverse ? Array(verified.reversed()):verified, ref=reverse ? Array(reference.reversed()):reference
        guard v.count>=2,ref.count>=2,let a=v.last,let b=ref.first,let pin=stationPin(reverse ? from:to) else{return nil}
        let gap=RailTrackJourney.metres(a,b), m=RailTrackJourney.metres
        guard (120...700).contains(gap),m(a,pin)<=750,m(b,pin)<=750 else{return nil}
        let choices=try passportCandidates(from:from,to:to,kilometres:kilometres)
        guard choices.count==1 else{return nil}
        let shape=reverse ? Array(choices[0].points.reversed()):choices[0].points
        guard shape.count>=2,let end=shape.last,m(end,b)<=2 else{return nil}
        let c=cos(a.latitude * .pi/180)
        func vector(_ p:Coordinate,_ q:Coordinate)->(Double,Double){((q.longitude-p.longitude)*c,q.latitude-p.latitude)}
        func forward(_ u:(Double,Double),_ w:(Double,Double))->Bool {
            let norm=hypot(u.0,u.1)*hypot(w.0,w.1)
            return norm>0 && (u.0*w.0+u.1*w.1)/norm>0.75
        }
        var remaining=0.0, hits=[[Coordinate]]()
        for i in (1..<shape.count).reversed() {
            let p=shape[i-1],q=shape[i],d=vector(p,q),x=vector(p,a),den=d.0*d.0+d.1*d.1
            if remaining>850{break}
            remaining+=m(p,q)
            guard den>0 else{continue}
            let t=min(1,max(0,(x.0*d.0+x.1*d.1)/den))
            let cut=Coordinate(p.latitude+t*d.1,p.longitude+t*(q.longitude-p.longitude))
            guard m(a,cut)<=18,forward(vector(v[v.count-2],a),d),
                  forward(vector(shape[shape.count-2],end),vector(b,ref[1])) else{continue}
            var path=[a]
            if m(a,cut)>0.5 {path.append(cut)}
            path.append(contentsOf:shape[i...]);path[path.count-1]=b
            let length=RailTrackJourney.length(path)
            guard length<=gap*1.22, path.allSatisfy({m($0,pin)<=800}) else{continue}
            if hits.contains(where:{abs(RailTrackJourney.length($0)-length)>15}) {return nil}
            hits.append(path)
        }
        guard let best=hits.min(by:{RailTrackJourney.length($0)<RailTrackJourney.length($1)}) else{return nil}
        return reverse ? Array(best.reversed()):best
    }
    /// A dated timetable without fare mileage can still identify a reference track.
    /// Require the entire passenger interval in one run, matching clocks, and agreement
    /// between all published same-number runs over those endpoints.
    public func sameServiceReference(_ ev:HistoricalPassengerRoutes.Evidence) throws -> [[Coordinate]]? {
        let stops = ev.table.stops
        guard !ev.referenceOnly, let first=stops.first, let last=stops.last, stops.count>=2 else {return nil}
        let meta=try loadIndex(), numbers=ev.trainNumbers
        var perLeg=Array(repeating:[[Coordinate]](),count:stops.count-1), matchedClocks=false
        var seen=Set<String>()
        for key in Set(numbers.flatMap{meta.lookup[$0] ?? []}).sorted() {
            try Task.checkCancellation()
            guard let file=meta.groups[key] else {continue}
            let group:Group
            if let cached=groups[key] { group=cached }
            else {
                group=try JSONDecoder().decode(Group.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
                if groups.count>=24,let oldest=groups.keys.first {groups.removeValue(forKey:oldest)}
                groups[key]=group
            }
            for code in numbers {
                for (_,row) in group.byNumber[code] ?? [] where seen.insert(key+"/"+row.id).inserted {
                    let names=row.s.compactMap { call in call.first.flatMap{$0}.flatMap { meta.names.indices.contains($0) ? meta.names[$0] : nil } }
                    guard names.count==row.s.count,row.p.count==names.count-1 else {return nil}
                    let pairs=names.indices.filter{names[$0]==first.station}.flatMap{a in names.indices.filter{$0>a && names[$0]==last.station}.map{(a,$0)}}
                    if pairs.isEmpty {continue}
                    guard pairs.count==1,let (a,b)=pairs.first,Array(names[a...b])==stops.map(\.station),
                          row.s[a...b].allSatisfy({$0.count==3}),let minute=row.s[a][2] else {return nil}
                    let offset=minute/1440*1440
                    if stops.enumerated().allSatisfy({ i,s in
                        (i==0 || row.s[a+i][1].map{$0-offset}==s.arrival) &&
                        (i==stops.count-1 || row.s[a+i][2].map{$0-offset}==s.departure)
                    }) { matchedClocks=true }
                    for i in perLeg.indices {
                        let id=row.p[a+i]
                        guard group.paths.indices.contains(id),let shape=decodedPair(group.paths[id]) else {return nil}
                        if !perLeg[i].contains(shape) {perLeg[i].append(shape)}
                    }
                }
            }
        }
        guard matchedClocks else {return nil}
        let pins=publishedPins()
        let parts=perLeg.enumerated().compactMap { i,shapes -> [Coordinate]? in
            if let one=Self.uniqueCorridor(shapes) {return one}
            guard let a=pins[stops[i].station],let b=pins[stops[i+1].station] else{return nil}
            return Self.stationCorridor(shapes,from:a,to:b)
        }
        guard parts.count==perLeg.count else{return nil}
        let result=RailTrackJourney.joinHistoricalLegs(ev,legs:parts)
        try result.validate(for:ev.table)
        return parts
    }
    public static func familyName(_ mask:UInt8) -> String {
        var names=[String]()
        if mask & 1 != 0 { names.append("高速") }
        if mask & 2 != 0 { names.append("动车") }
        if mask & 4 != 0 { names.append("普速") }
        return names.isEmpty ? "车型不明" : names.joined(separator:"、")
    }
    /// 自动补全用的候选：同站对已收录的公开轨迹（直达段、同一趟车的连续多段、途经本站的轨迹）。
    /// 先按计价里程过滤，再把同一走廊合并，合并时保留所有走过它的列车类别；有经由资料时只留
    /// 经过其中间站所的轨迹。候选按与计价里程的差排序。取自现行公开排图，不代表乘车当日的走向。
    public func passportCandidates(from a:String, to b:String, kilometres km:Double,
                                   plan:LuluRoutePlan? = nil, leg:Int = 0) throws -> [MapAlternative] {
        guard km > 0, !a.isEmpty, !b.isEmpty, a != b else { return [] }
        let alignment = plan.map { route in
            route.nodes.map { "\($0.code):\($0.station):\($0.kilometre)" }.joined(separator:"|") + "/" +
                route.stopIndices.map(String.init).joined(separator:",") + "/" + route.edges.map(\.lineName).joined(separator:"|")
        } ?? ""
        let cacheKey=[a,b,String(km),alignment,String(leg)].joined(separator:"\u{1f}")
        if let hit=candidateCache[cacheKey] { return hit }
        try fillPairIndex()
        struct Raw { let id:String, points:[Coordinate], length:Double, counts:SIMD3<Int32> }
        var raws=[Raw](), seen=Set<String>()
        func identifier(_ key:String) -> String {
            SHA256.hash(data:Data(key.utf8)).prefix(12).map { String(format:"%02x",$0) }.joined()
        }
        func consider(_ legs:[String], reverse:Bool, counts known:SIMD3<Int32>? = nil) throws {
            let key=String(reverse)+legs.joined(separator:"\n")
            guard seen.insert(key).inserted else { return }
            if seen.count % 64 == 0 { try Task.checkCancellation() }
            let decoded=legs.compactMap(decodedPair)
            guard decoded.count==legs.count,
                  zip(decoded,decoded.dropFirst()).allSatisfy({ RailTrackJourney.metres($0.last!,$1.first!) <= 120 }) else { return }
            let joined=decoded.flatMap { $0 }, points=reverse ? Array(joined.reversed()) : joined
            guard points.count>=2, zip(points,points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0,$1) < 2000 }) else { return }
            let counts=known ?? legs.map { shapeCounts[$0] ?? .zero }.reduce(SIMD3<Int32>(repeating:.max)) { pointwiseMin($0,$1) }
            raws.append(.init(id:identifier(key), points:points, length:RailTrackJourney.length(points)/1000, counts:counts))
        }
        // 先看同一趟车在两站之间（中间可以有任意多站）实际走过的连续轨迹，并记下有几趟车这样走。
        var chains=[String:(legs:[String], reverse:Bool, counts:SIMD3<Int32>)]()
        for (start,end,reverse) in [(a,b,false),(b,a,true)] {
            guard let sa=nameIDs[start], let sb=nameIDs[end] else { continue }
            let withEnd=Set(walksAt[sb] ?? [])
            for w in walksAt[sa] ?? [] where withEnd.contains(w) {
                let walk=walks[Int(w)]
                for i in walk.stations.indices where walk.stations[i]==sa {
                    guard let j=walk.stations.indices.first(where:{ $0>i && walk.stations[$0]==sb }) else { continue }
                    let ids=walk.shapes[i..<j]
                    guard !ids.contains(-1) else { continue }
                    let legs=ids.map { encodedShapes[Int($0)] }
                    let key=String(reverse)+legs.joined(separator:"\n")
                    if chains[key]==nil { chains[key]=(legs,reverse,.zero) }
                    chains[key]!.counts[walk.lane] += 1
                }
            }
        }
        for chain in chains.values.sorted(by:{ ($0.counts[0]+$0.counts[1]+$0.counts[2]) > ($1.counts[0]+$1.counts[1]+$1.counts[2]) }).prefix(240) {
            try consider(chain.legs,reverse:chain.reverse,counts:chain.counts)
        }
        for (key,reverse) in [(a+"\u{1f}"+b,false),(b+"\u{1f}"+a,true)] {
            for ep in (pairIndex?[key] ?? []).sorted() { try consider([ep],reverse:reverse) }
            for sections in (throughPairs[key] ?? []).sorted(by:{ $0.lexicographicallyPrecedes($1) }).prefix(2000) {
                try consider(sections.map { encodedShapes[$0] },reverse:reverse)
            }
        }
        for match in passingMatches(a,b,km:km) {
            let encoded=encodedShapes[abs(match.signed)-1]
            let key="passing/"+String(match.reverse)+"/"+String(match.signed)+"/"+encoded
            guard seen.insert(key).inserted, zip(match.points,match.points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0,$1) < 2000 })
            else { continue }
            raws.append(.init(id:identifier(key), points:match.points, length:RailTrackJourney.length(match.points)/1000,
                              counts:shapeCounts[encoded] ?? .zero))
        }
        // 计价里程不一定等于轨道长度：不少高铁按并行普速线的运价里程计价，实际轨道短一成多。
        // 先收偏差 18% 以内的走廊，挑选时再按偏差分档（见 preferredCandidate）。
        var pool=raws.filter { abs($0.length-km) <= max(6,km*0.18) }
        var fits:Bool?
        if let plan {
            let fitting=pool.filter { fitsWaypoints($0.points,plan:plan,leg:leg) }
            fits = !fitting.isEmpty
            if !fitting.isEmpty { pool=fitting }
        }
        pool.sort { (abs($0.length-km),$0.id) < (abs($1.length-km),$1.id) }
        let pins=publishedPins(), pinA=pins[a], pinB=pins[b]
        var corridors=[MapAlternative]()
        for raw in pool.prefix(160) {
            try Task.checkCancellation()
            let same=corridors.firstIndex { c in
                Self.uniqueCorridor([c.points,raw.points]) != nil ||
                    (pinA != nil && pinB != nil && Self.stationCorridor([c.points,raw.points],from:pinA!,to:pinB!) != nil)
            }
            if let same {
                corridors[same].counts &+= raw.counts; corridors[same].witnesses += 1
                corridors[same].families = Self.mask(corridors[same].counts)
            } else if corridors.count < 12 {
                corridors.append(.init(id:raw.id, points:raw.points, kilometres:raw.length, families:Self.mask(raw.counts),
                                       counts:raw.counts, deviation:abs(raw.length-km)/km, fitsPlan:fits))
            }
        }
        if candidateCache.count >= 256 { candidateCache.removeAll(keepingCapacity:true) }
        candidateCache[cacheKey]=corridors
        return corridors
    }
    /// 按车型挑选：比较同类车次走过各条走廊的次数（G、C 看高速，D 看动车、没有再看高速，其余看普速），
    /// 次数按与计价里程的偏差打折：4.5% 以内照计，8% 以内计一半，18% 以内计四分之一。
    /// 这样高铁按并行普速线计价时仍走高铁走廊，普速车也不会因为少量串线记录被拉到高铁上。
    /// 动车得分相同时再比高速车次数（动车多走客运专线）；仍相同取里程更接近的一条（候选已排序）。
    /// 都没有同类车时用里程最接近的一条。
    public static func preferredCandidate(_ options:[MapAlternative], train:String) -> MapAlternative? {
        let own=lane(train)
        func weight(_ deviation:Double) -> Double { deviation <= 0.045 ? 1 : deviation <= 0.08 ? 0.5 : 0.25 }
        for index in own == 1 ? [1,0] : [own] {
            let scored=options.enumerated().map { item in
                let w=weight(item.element.deviation)
                return (offset:item.offset, item:item.element, score:Double(item.element.counts[index]) * w,
                        tie:own == 1 && index == 1 ? Double(item.element.counts[0]) * w : 0)
            }
            if let best=scored.max(by: { ($0.score, $0.tie, -$0.offset) < ($1.score, $1.tie, -$1.offset) }), best.score > 0 { return best.item }
        }
        return options.first
    }

    /// Ranking suggests a preview. Assignment requires one admissible corridor or the rider's own choice.
    public static func assignedCandidate(_ options: [MapAlternative], saved: String,
                                         allowUnique: Bool) -> MapAlternative? {
        let admissible = options.filter { $0.fitsPlan != false }
        if !saved.isEmpty { return admissible.first { $0.id == saved } }
        return allowUnique && admissible.count == 1 ? admissible[0] : nil
    }
    /// A preference can be drawn as an estimate. Closely matched corridors stay in the review queue.
    public static func confidentCandidate(_ options: [MapAlternative], train: String, hasMileage: Bool) -> MapAlternative? {
        let admissible = options.filter { $0.fitsPlan != false }
        guard let first = admissible.first, !train.isEmpty else { return nil }
        let lane = lane(train)
        if admissible.count == 1 {
            let compatible = first.families & family(train) != 0 || (lane == 1 && first.families & 1 != 0)
            return compatible || (hasMileage && (first.deviation <= 0.08 || first.fitsPlan == true)) ? first : nil
        }
        let index = lane == 1 && admissible.allSatisfy({ $0.counts[1] == 0 }) ? 0 : lane
        func score(_ option: MapAlternative) -> Double {
            let weight = !hasMileage || option.deviation <= 0.045 ? 1.0 : option.deviation <= 0.08 ? 0.5 : 0.25
            return Double(option.counts[index]) * weight
        }
        let ranked = admissible.sorted { score($0) > score($1) }
        let top = score(ranked[0]), runnerUp = score(ranked[1])
        guard top >= 3, top >= max(2 * runnerUp, runnerUp + 2) else { return nil }
        return ranked[0]
    }

    public struct RideOptions: Sendable {
        public let options: [MapAlternative]
        public let automatic: MapAlternative?
        public let reason: String
        public let referenceStations: [String]
        public let loopRestricted:Bool
        public init(options:[MapAlternative],automatic:MapAlternative?,reason:String,referenceStations:[String],loopRestricted:Bool=false) {
            self.options=options;self.automatic=automatic;self.reason=reason
            self.referenceStations=referenceStations;self.loopRestricted=loopRestricted
        }
    }

    public static func forwardTurn(_ before:Coordinate,_ arrival:Coordinate,_ departure:Coordinate,_ after:Coordinate) -> Bool {
        let scale=cos(arrival.latitude * .pi/180)
        let ax=(arrival.longitude-before.longitude)*scale, ay=arrival.latitude-before.latitude
        let bx=(after.longitude-departure.longitude)*scale, by=after.latitude-departure.latitude
        let norm=hypot(ax,ay)*hypot(bx,by)
        return norm>0 && (ax*bx+ay*by)/norm > -0.45
    }
    /// A display-only fallback. Join published passenger legs at the same
    /// station, never across arbitrary points that happen to be close.
    public func referenceNetwork(from:String,to:String,train:String,km:Double?,minutes:Int?,
                                 excluding:Set<String>=[]) throws -> MapAlternative? {
        try fillPairIndex()
        let book=try loadIndex()
        guard let a=nameIDs[RailStationCall.key(from)],let b=nameIDs[RailStationCall.key(to)],a != b,
              let start=try referencePin(from),let end=try referencePin(to)
        else{return nil}
        let direct=RailTrackJourney.metres(start,end)/1000
        let cap=km.map{max($0*1.28,$0+7)} ?? min(2600,max(direct*1.75,direct+30))
        guard direct>0.5,cap.isFinite,cap>0 else{return nil}
        let lane=Self.lane(train)
        struct Arrival:Hashable {let station:Int32,track:Int}
        struct Step {let arrival:Arrival,cost:Double,distance:Double,estimate:Double}
        let origin=Arrival(station:a,track:0)
        var frontier=[Step(arrival:origin,cost:0,distance:0,estimate:0)]
        var costs=[origin:0.0],prior=[Arrival:Arrival](),visited=Set<Arrival>()
        var finish:Arrival?
        func ordered(_ l:Step,_ r:Step)->Bool {
            (l.estimate,l.arrival.station,l.arrival.track)<(r.estimate,r.arrival.station,r.arrival.track)
        }
        func push(_ step:Step) {
            frontier.append(step)
            var i=frontier.count-1
            while i>0 {
                let parent=(i-1)/2
                if !ordered(frontier[i],frontier[parent]) {break}
                frontier.swapAt(i,parent);i=parent
            }
        }
        func pop()->Step {
            frontier.swapAt(0,frontier.count-1)
            let best=frontier.removeLast()
            var i=0
            while 2*i+1<frontier.count {
                var j=2*i+1
                if j+1<frontier.count,ordered(frontier[j+1],frontier[j]) {j+=1}
                if !ordered(frontier[j],frontier[i]) {break}
                frontier.swapAt(i,j);i=j
            }
            return best
        }
        func line(_ id:Int)->[Coordinate]? {
            guard let p=decodedPair(encodedShapes[abs(id)-1]) else{return nil}
            return id>0 ? p:Array(p.reversed())
        }
        while !frontier.isEmpty,visited.count<4200 {
            try Task.checkCancellation()
            let here=pop()
            let state=here.arrival
            guard visited.insert(state).inserted else{continue}
            if state.station==b {finish=state;break}
            let pin=try referencePin(book.names[Int(state.station)])
            let incoming=state==origin ? nil:line(state.track)
            var history=Set<Int32>(),cursor:Arrival?=state
            while let at=cursor {history.insert(at.station);cursor=prior[at]}
            if history.count>100 {continue}
            for edge in links[state.station] ?? [] {
                let next=Arrival(station:edge.target,track:edge.shape)
                guard !history.contains(edge.target),!visited.contains(next),lane != 2 || edge.lane==2 else{continue}
                let name=book.names[Int(edge.target)]
                guard edge.target==b || !excluding.contains(RailStationCall.key(name)),
                      let anchor=try referencePin(name) else{continue}
                let remaining=RailTrackJourney.metres(anchor,end)/1000
                guard remaining+here.distance<=cap+1,
                      let shape=line(edge.shape),let first=shape.first,let last=shape.last,
                      let pin,RailTrackJourney.metres(pin,first)<700,RailTrackJourney.metres(last,anchor)<700 else{continue}
                if let incoming,let prev=incoming.last {
                    guard RailTrackJourney.metres(prev,first)<120,
                          let before=incoming.reversed().first(where:{RailTrackJourney.metres(prev,$0)>150}),
                          let after=shape.first(where:{RailTrackJourney.metres(first,$0)>150}),
                          Self.forwardTurn(before,prev,first,after)
                    else{continue}
                }
                let d=RailTrackJourney.length(shape)/1000
                let total=here.distance+d
                guard d>0,total+remaining<=cap+1 else{continue}
                let factor=lane==edge.lane ? 1.0 : edge.lane==2 ? 1.55:1.08
                let cost=here.cost+d*factor+0.65
                guard cost<costs[next,default:.infinity] else{continue}
                costs[next]=cost;prior[next]=state
                push(Step(arrival:next,cost:cost,distance:total,estimate:cost+remaining))
            }
        }
        guard var at=finish else{return nil}
        var ids=[Int]()
        while at != origin {
            guard let prev=prior[at],ids.count<100 else{return nil}
            ids.append(at.track);at=prev
        }
        var path=[Coordinate]()
        for id in ids.reversed() {
            guard let p=line(id) else{return nil}
            path+=p
        }
        let distance=RailTrackJourney.length(path)/1000
        guard distance<=cap,km.map({distance >= $0*0.74}) ?? true,
              minutes.map({Self.plausibleReference(distance,train:train,minutes:$0,fare:nil)}) ?? true,
              zip(path,path.dropFirst()).allSatisfy({RailTrackJourney.metres($0,$1)<2000}) else{return nil}
        let signature=ids.reversed().map{String($0>0 ? "+":"-")+encodedShapes[abs($0)-1]}.joined(separator:"\n")
        let key=SHA256.hash(data:Data(signature.utf8)).prefix(12).map{String(format:"%02x",$0)}.joined()
        return .init(id:"network/"+key,points:path,kilometres:distance,families:Self.family(train))
    }
    public static func recreationalChoice(_ options:[MapAlternative],train:String,minutes:Int?=nil,km:Double?=nil)->MapAlternative? {
        let lane=lane(train)
        let usable=options.filter{ option in
            guard option.kilometres>0,option.points.count>1,
                  lane != 2 || option.families & 4 != 0,
                  km.map({abs(option.kilometres-$0)<=max(7,$0*0.25)}) ?? true else{return false}
            return minutes.map{plausibleReference(option.kilometres,train:train,minutes:$0,fare:nil)} ?? true
        }
        let same=usable.filter{$0.families & family(train) != 0}
        return preferredCandidate((same.isEmpty ? usable:same).sorted{($0.kilometres,$0.id)<($1.kilometres,$1.id)},train:train)
    }

    /// Select a passenger's forward slice of a published train, before trying generic tracks
    /// between the two stations. A circular service can pass its terminus on both sides of boarding.
    public func passportRideOptions(_ ride: RailJourney) throws -> RideOptions {
        let meta = try loadIndex()
        let numbers = LuluRouteDatabase.trainNames(ride.train)
        let anchors = HistoricalPassengerRoutes.loopWaypoints(for: ride)
        var options: [MapAlternative] = []
        var calls = [String:[String]](), seen = Set<String>()
        var conflicting = false, seenLoop = anchors != nil
        for key in Set(numbers.flatMap { meta.lookup[$0] ?? [] }).sorted() {
            try Task.checkCancellation()
            guard let file = meta.groups[key] else { continue }
            let group: Group
            if let existing = groups[key] { group = existing }
            else { group = try JSONDecoder().decode(Group.self, from: Data(contentsOf:directory.appendingPathComponent(file))) }
            for number in numbers.sorted() {
                for (_, row) in group.byNumber[number] ?? [] where seen.insert(key + "/" + row.id).inserted {
                    let names = row.s.compactMap { call in call.first.flatMap { $0 }.flatMap { meta.names.indices.contains($0) ? meta.names[$0] : nil } }
                    guard names.count == row.s.count, row.p.count + 1 == names.count, names.count >= 2 else { conflicting = true; continue }
                    if names.first.map(RailStationCall.key) == names.last.map(RailStationCall.key) { seenLoop = true }
                    let intervals = RailStationCall.ranges(in:names,from:ride.from,to:ride.to)
                    guard intervals.count == 1, let range = intervals.first else {
                        if !intervals.isEmpty || (names.contains(ride.to) && names.contains(ride.from)) { conflicting = true }
                        continue
                    }
                    let stops = Array(names[range])
                    if let anchors {
                        var remaining = names[...]
                        guard anchors.allSatisfy({ station in
                            guard let position = remaining.firstIndex(of:station) else { return false }
                            remaining = remaining.suffix(from: position + 1)
                            return true
                        }) else { conflicting = true; continue }
                    }
                    if let ticket = RailCivilDate.minute(ride.departure), let scheduled = row.s[range.lowerBound].last ?? nil {
                        let difference = abs(ticket - scheduled % 1440)
                        if min(difference, 1440 - difference) > 45 { conflicting = true; continue }
                    }
                    let path = row.p[range.lowerBound..<range.upperBound]
                    let pieces = path.compactMap { group.paths.indices.contains($0) ? group.paths[$0] : nil }
                    let legs = pieces.compactMap(decodedPair)
                    guard legs.count == path.count,
                          zip(legs, legs.dropFirst()).allSatisfy({ RailTrackJourney.metres($0.last!, $1.first!) <= 120 }) else { conflicting = true; continue }
                    let points = legs.flatMap { $0 }
                    guard points.count >= 2, zip(points, points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0,$1) < 2000 }) else { conflicting = true; continue }
                    if options.contains(where:{ Self.uniqueCorridor([$0.points, points]) != nil }) { continue }
                    let id = SHA256.hash(data:Data(("false" + pieces.joined(separator:"\n")).utf8)).prefix(12).map { String(format:"%02x",$0) }.joined()
                    options.append(.init(id:id, points:points, kilometres:RailTrackJourney.length(points)/1000, families:Self.family(ride.train)))
                    calls[id] = stops
                }
            }
        }
        let preferred = options.count == 1 && !conflicting ? options.first : nil
        // A generic short route in the reverse direction cannot stand in for a loop.
        if seenLoop && options.isEmpty {
            return RideOptions(options:[], automatic:nil, reason:"环线缺少符合方向和停站顺序的轨迹", referenceStations:[],loopRestricted:true)
        }
        let generic = seenLoop ? [] : try mapAlternatives(from:ride.from, to:ride.to)
        let merged = options + generic.filter { other in !options.contains(where:{ $0.id == other.id }) }
        let reason: String
        if let preferred {
            let stops = calls[preferred.id] ?? []
            let stations = anchors.map { waypoints in stops.filter { waypoints.contains($0) || $0 == ride.from || $0 == ride.to } } ?? stops
            reason = anchors == nil ? "同号车同向站序 · 轨迹版次 \(meta.edition)" : "齐鲁环线 · 2023 年 7 月青岛客运段报道及 3 月、11 月版共同走向"
            return RideOptions(options:merged, automatic:preferred, reason:reason, referenceStations:stations,loopRestricted:seenLoop)
        }
        let auto = options.isEmpty && !seenLoop && !conflicting ? Self.confidentCandidate(generic, train:ride.train, hasMileage:false) : nil
        if auto==nil,!seenLoop {
            if let selected=Self.recreationalChoice(options.isEmpty ? generic:options,train:ride.train) {
                return RideOptions(options:merged,automatic:selected,reason:"按车型优选公开客车走向，供足迹参考",referenceStations:[])
            }
            if let via=try passingReference(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil) {
                return RideOptions(options:[via]+merged,automatic:via,reason:"按经过两站的同类客车轨迹推算",referenceStations:[])
            }
            if let via=try referenceNetwork(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil) {
                return RideOptions(options:[via]+merged,automatic:via,reason:"按同站接续的客车轨迹推算，供足迹参考",referenceStations:[])
            }
            if let route=try illustrativeRail(from:ride.from,to:ride.to,train:ride.train,km:nil,minutes:nil) {
                let via=MapAlternative(id:"rail/"+route.ways.map(String.init).joined(separator:"-"),points:route.points,kilometres:route.km,families:Self.family(ride.train))
                return RideOptions(options:[via]+merged,automatic:via,reason:"按现行正线及联络线推算 · © OpenStreetMap contributors",referenceStations:[])
            }
        }
        reason = auto == nil ? (seenLoop ? "环线需按列车方向核对" : "走向待核对") : "按车型及同区间公开列车走向估算"
        return RideOptions(options:merged, automatic:auto, reason:reason, referenceStations:[],loopRestricted:seenLoop)
    }
    /// Display-only alternatives from published runs. These do not identify the passenger's train.
    public func mapAlternatives(from a:String,to b:String) throws -> [MapAlternative] {
        let cacheKey = a + "\u{1f}" + b
        if let hit = undatedPairs[cacheKey] { return hit }
        try fillPairIndex()
        let extended = try longerPassengerPaths(a,b)
        var picks = [MapAlternative]()
        for (key,rev) in [(a+"\u{1f}"+b,false),(b+"\u{1f}"+a,true)] {
            var lists = (pairIndex?[key] ?? []).sorted().map { [$0] }
            lists += (throughPairs[key] ?? []).sorted { $0.lexicographicallyPrecedes($1) }.prefix(64).map { $0.map { encodedShapes[$0] } }
            lists += extended.filter{$0.reverse == rev}.map(\.legs)
            for legs in lists.prefix(128) {
                try Task.checkCancellation()
                let decoded = legs.compactMap(decodedPair)
                guard decoded.count == legs.count, zip(decoded,decoded.dropFirst()).allSatisfy({ RailTrackJourney.metres($0.last!,$1.first!) <= 120 }) else { continue }
                let p = decoded.flatMap { $0 }, points = rev ? Array(p.reversed()) : p
                guard points.count >= 2, zip(points,points.dropFirst()).allSatisfy({ RailTrackJourney.metres($0,$1) < 2000 }) else { continue }
                let counts = legs.map { shapeCounts[$0] ?? .zero }.reduce(SIMD3<Int32>(repeating:.max)) { pointwiseMin($0,$1) }
                if let i = picks.firstIndex(where:{ Self.uniqueCorridor([$0.points,points]) != nil }) {
                    picks[i].counts = pointwiseMax(picks[i].counts, counts)
                    picks[i].families = Self.mask(picks[i].counts)
                    continue
                }
                let id = SHA256.hash(data:Data((String(rev)+legs.joined(separator:"\n")).utf8)).prefix(12).map {String(format:"%02x",$0)}.joined()
                let families = legs.map { Self.mask(shapeCounts[$0] ?? .zero) }.reduce(7) { $0 & $1 }
                picks.append(.init(id:id, points:points, kilometres:RailTrackJourney.length(points)/1000, families:families, counts:counts))
                if picks.count >= 6 { break }
            }
            if picks.count >= 6 { break }
        }
        let sorted = picks.sorted { ($0.kilometres,$0.id) < ($1.kilometres,$1.id) }
        if undatedPairs.count >= 256 { undatedPairs.removeAll(keepingCapacity:true) }
        undatedPairs[cacheKey] = sorted
        return sorted
    }
    private func pairShapes(_ a:String,_ b:String,km:Double)throws->[[Coordinate]] {
        try fillPairIndex()
        var result=[[Coordinate]]()
        for (key,rev) in [(a+"\u{1f}"+b,false),(b+"\u{1f}"+a,true)] {
            for ep in (pairIndex?[key] ?? []).sorted() {
                guard let shape = decodedPair(ep) else {continue}
                guard abs(RailTrackJourney.length(shape)/1000-km)<=max(1.5,km*0.035) else{continue}
                result.append(rev ? Array(shape.reversed()):shape)
            }
            for sections in (throughPairs[key] ?? []).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                var length = 0.0, pieces = [[Coordinate]]()
                for section in sections {
                    guard let leg = decodedPair(encodedShapes[section]),
                          pieces.last?.last.map({RailTrackJourney.metres($0,leg[0]) <= 120}) ?? true else {pieces=[]; break}
                    pieces.append(leg); length += RailTrackJourney.length(leg)/1000
                    if length > km + max(1.5,km*0.035) {pieces=[];break}
                }
                if !pieces.isEmpty, abs(length-km) <= max(1.5,km*0.035) {
                    let shape = pieces.flatMap { $0 }
                    result.append(rev ? Array(shape.reversed()):shape)
                }
            }
        }
        return result
    }
    /// Densely sample both shapes by cumulative along-track distance. Reject divergent alignments
    /// instead of silently choosing the shortest or most popular corridor.
    private static func uniqueCorridor(_ candidates:[[Coordinate]]) -> [Coordinate]? {
        guard let first=candidates.first else{return nil}
        func samples(_ shape:[Coordinate]) -> [Coordinate] {
            var distances=[0.0];for i in 1..<shape.count {distances.append(distances[i-1]+RailTrackJourney.metres(shape[i-1],shape[i]))}
            let span=distances.last!,n=max(2,Int(ceil(span/400))),delta=span/Double(n)
            guard span>0 else {return []}
            var index=1
            return (0...n).map { i in
                let d=min(span,Double(i)*delta)
                while index<shape.count-1 && distances[index]<d {index+=1}
                let a=shape[index-1],b=shape[index],f=(d-distances[index-1])/max(0.001,distances[index]-distances[index-1])
                return Coordinate(a.latitude+(b.latitude-a.latitude)*f,a.longitude+(b.longitude-a.longitude)*f)
            }
        }
        let ref=samples(first);guard !ref.isEmpty else{return nil}
        // Compare the actual curves rather than the same percentage of two paths:
        // different platform tracks and vertex densities shift accumulated distance.
        // Both directed walks must stay on the same alignment and keep station order.
        func follows(_ a:[Coordinate],_ b:[Coordinate])->Bool {
            var cursor=0
            for p in a {
                var best=Double.infinity, chosen=cursor
                for j in cursor...min(b.count-1,cursor+6) {
                    let d=RailTrackJourney.metres(p,b[j])
                    if d<best {best=d;chosen=j}
                }
                guard best<=400 else{return false}
                cursor=chosen
            }
            return cursor==b.count-1 || RailTrackJourney.metres(a.last!,b.last!)<=120
        }
        for shape in candidates.dropFirst() where shape != first {
            guard RailTrackJourney.metres(first[0],shape[0])<=120,RailTrackJourney.metres(first.last!,shape.last!)<=120 else{return nil}
            let s=samples(shape);guard !s.isEmpty else{return nil}
            guard follows(ref,s), follows(s,ref) else {return nil}
        }
        return first
    }

    /// Distinct platform approaches are not distinct intercity routes. Compare the actual
    /// track outside both mapped stations, with a tighter lateral bound than uniqueCorridor.
    /// Return a whole observed track (never splice or draw from the station coordinates).
    public static func stationCorridor(_ shapes:[[Coordinate]],from a:Coordinate,to b:Coordinate) -> [Coordinate]? {
        guard (2...64).contains(shapes.count),a.isValid,b.isValid,RailTrackJourney.metres(a,b)>5000 else{return nil}
        typealias Track=RailTrackJourney
        func interior(_ points:[Coordinate])->[Coordinate]? {
            guard points.count>1,points.allSatisfy(\.isValid),Track.metres(points[0],a)<=1100,Track.metres(points.last!,b)<=1100
                else{return nil}
            var samples=[points[0]],remaining=90.0
            for (u,v) in zip(points,points.dropFirst()) {
                let d=Track.metres(u,v)
                guard d<2000 else{return nil}
                if d<0.001 {continue}
                while remaining<=d {
                    let f=remaining/d
                    samples.append(.init(u.latitude+(v.latitude-u.latitude)*f,u.longitude+(v.longitude-u.longitude)*f))
                    remaining+=90
                }
                remaining-=d
            }
            samples.append(points.last!)
            guard let first=samples.firstIndex(where:{Track.metres($0,a)>1200}),
                  let last=samples.lastIndex(where:{Track.metres($0,b)>1200}),
                  first<last,first<=27,samples.count-last<=28 else{return nil}
            // Refuse double passes through an endpoint; they could hide a loop or reversal.
            guard samples[first...last].allSatisfy({Track.metres($0,a)>1050 && Track.metres($0,b)>1050}) else{return nil}
            return Array(samples[first...last])
        }
        func follows(_ l:[Coordinate],_ r:[Coordinate])->Bool {
            guard Track.metres(l[0],r[0])<=150,Track.metres(l.last!,r.last!)<=150 else{return false}
            var j=0
            for p in l {
                var dist=Double.infinity,at=j
                for k in j...min(j+4,r.count-1) {
                    let d=Track.metres(p,r[k]);if d<dist {dist=d;at=k}
                }
                guard dist<=150 else{return false};j=at
            }
            return j>=r.count-2
        }
        var known=[[Coordinate]](),pick:[Coordinate]?,best=Double.infinity
        for s in shapes {
            guard let clipped=interior(s) else{return nil}
            if !known.contains(clipped) {
                for other in known {guard follows(clipped,other),follows(other,clipped) else{return nil}}
                known.append(clipped)
            }
            let start=Track.metres(s[0],a),end=Track.metres(s.last!,b)
            if max(start,end)<=500,start+end<best {pick=s;best=start+end}
        }
        return pick
    }
    private var sectionEngine: JSContext?
    public init(directory: URL? = nil) {
        #if ATLAS_STANDALONE_MAC
        self.directory = directory ?? StandaloneMacResources.stationDirectory.appendingPathComponent("paths", isDirectory: true)
        #else
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web/station-directory/paths")
        self.directory = directory ?? Bundle.main.resourceURL?.appendingPathComponent("station-directory/paths")
            .flatMapIfExists ?? checkout
        #endif
    }
    private func loadIndex() throws -> Index {
        if let index { return index }
        let item = try JSONDecoder().decode(Index.self, from: Data(contentsOf: directory.appendingPathComponent("index.json")))
        guard item.version == 1 else { throw DataError.invalid("请更新全国铁路路线资料") }
        index = item
        return item
    }
    private struct Match {
        let primary: String, row: Row, timetable: RailTimetable, group: Group, first: Int, last: Int
    }
    private func matching(_ train: String, date: String, expected: RailTimetable?, from: String?, to: String?,
                          boarding: Bool, departure: String?, trip: String? = nil, geometryOnly: Bool = false) throws -> Match? {
        let matches = try matchingRows(train, date: date, expected: expected, from: from, to: to, boarding: boarding,
                                       departure: departure, trip: trip, geometryOnly: geometryOnly)
        if geometryOnly && matches.count > 1 {
            func shape(_ m:Match)->[String?] {m.row.p.map{m.group.paths.indices.contains($0) ? m.group.paths[$0] : nil}}
            let first=shape(matches[0])
            guard matches.dropFirst().allSatisfy({shape($0)==first}) else {return nil}
            return matches[0]
        }
        guard matches.count <= 1 else { throw DataError.invalid("该日期有多个时刻版本，请选择具体车次") }
        return matches.first
    }
    private func matchingRows(_ train: String, date: String, expected: RailTimetable?, from: String?, to: String?,
                              boarding: Bool, departure: String?, trip: String? = nil, geometryOnly: Bool = false,
                              allBoardings: Bool = false) throws -> [Match] {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("index.json").path) else { return [] }
        let index = try loadIndex(), numbers = LuluRouteDatabase.trainNames(train)
        let keys = Set(numbers.flatMap { index.lookup[$0] ?? [] })
        var matches: [Match] = []
        var signature: String?
        if let timetable = expected, let plan = timetable.routing {
            try plan.validate(for: timetable)
            let text = plan.nodes.enumerated().map { i,n in
                "\(n.station)\t\(n.kilometre)\t\(i < plan.edges.count ? plan.edges[i].lineName : "")"
            }.joined(separator: "\n")
            signature = SHA256.hash(data: Data(text.utf8)).map { String(format:"%02x",$0) }.joined()
        }
        for key in keys {
            guard let file = index.groups[key] else { continue }
            let group: Group
            if let cached = groups[key] { group = cached }
            else {
                group = try JSONDecoder().decode(Group.self, from: Data(contentsOf: directory.appendingPathComponent(file)))
                if groups.count >= 24, let oldest = groups.keys.first { groups.removeValue(forKey: oldest) }
                groups[key] = group
            }
            var seen = Set<String>()
            for number in numbers {
                for (primary, row) in group.byNumber[number] ?? [] where seen.insert(row.id).inserted {
                    if let trip, trip != row.id { continue }
                    if let signature, row.r != signature { continue }
                    let stops: [RailTimetable.Stop] = row.s.compactMap { call in
                        guard call.count == 3, let i = call[0], index.names.indices.contains(i) else { return nil }
                        return .init(index.names[i], arrival: call[1], departure: call[2])
                    }
                    guard stops.count >= 2, stops.count == row.s.count, row.p.count == stops.count-1 else { continue }
                    if geometryOnly {
                        // A dated timetable already exists. Reuse only the physical geometry of an
                        // identical line/station/mileage signature; never infer a service date here.
                        guard signature != nil, expected?.stops.map(\.stationKey) == stops.map(\.stationKey) else {continue}
                    } else if let expected, !expected.stops.elementsEqual(stops, by: { $0.sameCall(as: $1) }) {continue}
                    let names = stops.map(\.station)
                    let ranges = RailStationCall.ranges(in: names, from: from ?? names[0], to: to ?? names[names.count-1])
                    var candidates = [Match]()
                    for range in ranges {
                        let a = range.lowerBound, b = range.upperBound
                        guard (from != nil || a == 0), (to != nil || b == stops.count-1), let minute = stops[a].departure,
                              departure?.isEmpty != false || RailCivilDate.minute(departure!) == minute % 1440 else { continue }
                        let origin = boarding ? RailCivilDate.addingDays(-(minute/1440), to: date) : date
                        guard let origin, index.calendars.indices.contains(row.c),
                          geometryOnly || index.calendars[row.c].contains(origin.replacingOccurrences(of:"-",with:"")),
                          numbers.contains(primary) || row.a.contains(where: { (geometryOnly || ($0.start <= origin && origin <= $0.end)) && !numbers.isDisjoint(with:$0.names) }) else { continue }
                        let tt = expected ?? RailTimetable(id:"national:\(row.id):\(origin)",train:train,serviceDate:origin,
                        source:.init(title:"中国铁路 GTFS · Jeremy Gao",url:"https://github.com/wensimehrp/chinese-railway-gtfs",
                                     retrievedOn:index.edition),stops:stops)
                        candidates.append(Match(primary:primary,row:row,timetable:tt,group:group,first:a,last:b))
                    }
                    if allBoardings {
                        var ids = Set<String>()
                        matches += candidates.filter { ids.insert($0.timetable.id).inserted }
                    } else if candidates.count == 1 { matches += candidates }
                }
            }
        }
        return matches
    }
    /// Never echo a passport field into a share. An alias is public only for its recorded operating dates.
    public func publicBoarding(train: String, day: String, from: String, to: String, departure: String?) throws
        -> (table: RailTimetable, indices: ClosedRange<Int>, trip: String)? {
        guard let m = try matching(train, date: day, expected: nil, from: from, to: to, boarding: true, departure: departure) else { return nil }
        let asked = train.uppercased().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let alternatives = m.row.a.filter { $0.start <= m.timetable.serviceDate && m.timetable.serviceDate <= $0.end }.map(\.names)
        var table = m.timetable
        table.train = m.primary
        for names in alternatives {
            if asked.count == 1, let n = names.first(where: { $0 == asked[0] }) { table.train = n; break }
            if asked.count > 1, asked.count == names.count, Set(asked) == Set(names) { table.train = names.joined(separator: "/"); break }
        }
        return (table, m.first...m.last, m.row.id)
    }

    public func timetables(for q: DatedTrainQuery) throws -> [RailTimetable] {
        try matchingRows(q.train, date: q.day, expected: nil, from: q.station.isEmpty ? nil : q.station, to: nil,
                         boarding: !q.station.isEmpty, departure: nil, allBoardings: true).map(\.timetable)
    }
    public func timetable(train: String, date: String, from: String? = nil, to: String? = nil,
                          boarding: Bool = false, departure: String? = nil) throws -> RailTimetable? {
        try matching(train, date:date, expected:nil, from:from, to:to, boarding:boarding, departure:departure)?.timetable
    }
    /// Historical station calls establish the date; a shape is a reconstruction, never proof a train ran.
    public func historicalRailFerry(_ leg:HistoricalPassengerRoutes.Evidence)throws -> RailTrackJourney? {
        guard leg.table.stops.map(\.station)==["湛江西","海口"] else{return nil}
        if !checkedFerry {
            let root=directory.deletingLastPathComponent().deletingLastPathComponent()
            ferryBank=try PassportRailFerry.read(root.appendingPathComponent("passport-rail-ferry.json"))
            checkedFerry=true
        }
        guard let bank=ferryBank,let curve=bank.match(leg) else{return nil}
        let result=RailTrackJourney.joinHistoricalLegs(leg,legs:[try Self.playbackPoints(curve)])
        try result.validate(for:leg.table)
        return result
    }
    /// Historical station calls establish the date; a shape is a reconstruction, never proof a train ran.
    /// Require actual same-number atlas tracks, a unique directed station pair, and an independent mileage check.
    public func historicalJourney(_ ev:HistoricalPassengerRoutes.Evidence, topology:LuluRouteDatabase?,edition:String) throws -> RailTrackJourney? {
        let plan = try topology?.historicalSection(train:ev.routingTrain, stations:ev.table.stops.map(\.station),
                                                  kilometres:ev.kilometres, edition:edition)
        return try historicalJourney(ev, plan:plan)
    }

    /// Only after an independently corroborated provider alignment is supplied. No fare-to-track
    /// distance tolerance is needed: every operational edge, line name and mileage mark must match.
    public func witnessedHistoricalJourney(_ ev:HistoricalPassengerRoutes.Evidence,plan:LuluRoutePlan) throws -> RailTrackJourney? {
        try plan.validate(for:ev.table)
        guard plan.stopIndices.count==ev.kilometres.count,ev.confirmsCorridor(plan),
              zip(plan.stopIndices,ev.kilometres).allSatisfy({abs(plan.nodes[$0.0].kilometre-$0.1)<=1}) else{return nil}
        if !checkedTrackBank {passportTrackBank=try PassportCorridorTrack.load(directory);checkedTrackBank=true}
        guard let bank=passportTrackBank else{return nil}
        let pins=publishedPins()
        var legs=[[Coordinate]]()
        for i in 0..<(ev.table.stops.count-1) {
            try Task.checkCancellation()
            guard let points=try bank.points(plan:plan,leg:i,pins:pins,decode:{self.decodedPair($0)},agree:{values,a,b in
                Self.uniqueCorridor(values) ?? Self.stationCorridor(values,from:a,to:b)
            }) else{return nil}
            legs.append(points)
        }
        var route=RailTrackJourney.joinHistoricalLegs(ev,legs:legs)
        route.source.note+=" 按 \(bank.edition) 全国图的原始轨迹重建；经由站所、线路和相对里程标逐项一致。地图按轨迹量距，计价里程另列。站内线路不能确定当天站台。"
        try route.validate(for:ev.table)
        return route
    }

    /// The timetable and two agreeing operational plans supply the route; the
    /// map bank supplies only its geometry. Neither a station pair nor a fare is a route.
    public func mappedHistoricalLeg(_ ev:HistoricalPassengerRoutes.Evidence, plan:LuluRoutePlan,
                                    corroboratedBy editions:[String]) throws -> RailTrackJourney? {
        let stops = ev.table.stops.map(\.station)
        guard stops.count == 2, Set(stops) == ["晋州","辛集"], let origin = ev.originDay,
              Set(editions.filter(RailCivilDate.valid)).count >= 2, editions.contains(plan.edition),
              ev.confirmsCorridor(plan), ev.kilometres == [0,21],
              plan.nodes.first?.kilometre == 0, plan.nodes.last?.kilometre == 21 else { return nil }
        try plan.validate(for:ev.table)
        if !checkedShide { shideLines = try PassportMappedLines.load(directory,shide:true); checkedShide=true }
        guard let bank = shideLines,
              let options = bank.alternatives(plan,origin:origin),
              let a = publishedPins()[stops[0]], let b = publishedPins()[stops[1]] else { return nil }
        let tracks = try options.map(Self.playbackPoints)
        guard !tracks.isEmpty, tracks.allSatisfy({ track in
            guard let start=track.first, let end=track.last else{return false}
            return RailTrackJourney.metres(start,a) <= 120 && RailTrackJourney.metres(end,b) <= 120
        }), let points = Self.uniqueCorridor(tracks) else { return nil }
        var result = RailTrackJourney.joinHistoricalLegs(ev,legs:[points])
        result.source.note += " 石德线轨迹取自 \(bank.start) 和 \(bank.end) 两期相同的正线（© OpenStreetMap contributors，ODbL）。示意线路，未区分当天使用的股道。"
        try result.validate(for:ev.table)
        return result
    }

    /// Only after datedPlan has verified the entire timetable, key and operating
    /// signature. Some source trains claim the right line but contain the actual
    /// geometry of a parallel one. Check every available interior station in
    /// travel order before admitting candidates, then require geometric consensus.
    public func datedKeyJourney(_ ev:HistoricalPassengerRoutes.Evidence,plan:LuluRoutePlan,proof:DatedServiceKey)throws -> RailTrackJourney? {
        guard plan.providerID==proof.id,ev.corridorDistance,ev.confirmsCorridor(plan) else{return nil}
        var legs=[[Coordinate]](), choices=[[[Coordinate]]](), usedDatedMap=false
        for i in 0..<ev.table.stops.count-1 {
            try Task.checkCancellation()
            let part=try ev.adjacentLeg(at:i)
            guard let via=part.table.routing else{return nil}
            // A signed bank result requires exactly the same directed alignment
            // and agreement between every recorded geometry of the chosen spans.
            if !checkedTrackBank {passportTrackBank=try PassportCorridorTrack.load(directory);checkedTrackBank=true}
            if let options=try passportTrackBank?.alternatives(plan:via,leg:0,pins:publishedPins(),decode:{self.decodedPair($0)},agree:{vals,a,b in
                Self.uniqueCorridor(vals) ?? Self.stationCorridor(vals,from:a,to:b)
            }) {choices.append(options);continue}
            let a=part.table.stops[0].station,b=part.table.stops[1].station,km=Double(part.kilometres[1])
            if !checkedDatedMap {datedMapLines=try PassportMappedLines.load(directory);checkedDatedMap=true}
            if let raw=datedMapLines?.alternatives(via,origin:proof.origin) {
                let choicesFromMap=try raw.map(Self.playbackPoints)
                if let x=publishedPins()[a],let y=publishedPins()[b],
                   choicesFromMap.allSatisfy({RailTrackJourney.metres($0[0],x)<=350 && RailTrackJourney.metres($0.last!,y)<=350}),
                   Self.uniqueCorridor(choicesFromMap) != nil || Self.stationCorridor(choicesFromMap,from:x,to:y) != nil {
                    usedDatedMap=true;choices.append(choicesFromMap);continue
                }
                return nil
            }
            // If the bank is absent or ambiguous, a contemporaneous numbered plan
            // plus the positions of all known intermediate stations can separate tracks.
            let pins=publishedPins(),interior=via.nodes.dropFirst().dropLast().filter{pins[$0.station] != nil}
            if interior.count>=2 {
                let candidates=try pairShapes(a,b,km:km).filter{fitsWaypoints($0,plan:via,leg:0,datedKey:true)}
                if let x=pins[a],let y=pins[b],!candidates.isEmpty,candidates.count<=64,
                   Self.uniqueCorridor(candidates) != nil || Self.stationCorridor(candidates,from:x,to:y) != nil {
                    choices.append(candidates);continue
                }
                return nil
            }
            guard let r=try historicalJourney(part,plan:via,requireProviderGeometry:true) else{return nil}
            choices.append([r.legs[0]])
        }
        // Compare endpoint pairs only after every leg has independently passed.
        // Keep one predecessor per reachable option; no line is drawn across a gap.
        var parents=[[Int:Int]]()
        for (i,opts) in choices.enumerated() {
            var layer=[Int:Int]()
            for (j,points) in opts.enumerated() where points.count>=2 {
                if i==0 {layer[j] = -1;continue}
                let prior=parents[i-1].keys.sorted(), stop=ev.table.stops[i].station
                if let k=prior.first(where:{RailTrackJourney.metres(choices[i-1][$0].last!,points[0])<=120}) {
                    layer[j]=k
                } else if let k=prior.first(where:{trimmedPassportArrival(choices[i-1][$0],departing:points,at:stop,origin:ev.originDay) != nil}) {
                    layer[j]=k
                }
            }
            guard !layer.isEmpty else{return nil};parents.append(layer)
        }
        guard var cursor=parents.last?.keys.min() else{return nil}
        for i in choices.indices.reversed() {legs.append(choices[i][cursor]);cursor=parents[i][cursor]!}
        legs.reverse()
        var notes=Set<String>()
        for i in legs.indices.dropFirst() where RailTrackJourney.metres(legs[i-1].last!,legs[i][0])>120 {
            guard let trim=trimmedPassportArrival(legs[i-1],departing:legs[i],at:ev.table.stops[i].station,origin:ev.originDay) else{return nil}
            legs[i-1]=trim.points;notes.insert(trim.note)
        }
        var result=RailTrackJourney.joinHistoricalLegs(ev,legs:legs)
        if usedDatedMap {result.source.note="部分区段采用 2026-03-28、2026-05-01 两版共有的正线轨迹（© OpenStreetMap contributors，ODbL）。"}
        for note in notes.sorted() {result.source.note+=" "+note}
        try result.validate(for:ev.table);return result
    }

    public func historicalJourney(_ ev:HistoricalPassengerRoutes.Evidence, plan:LuluRoutePlan?,
                                  requireProviderGeometry:Bool = false) throws -> RailTrackJourney? {
        var t=ev.table
        let names=t.stops.map(\.stationKey), meta=try loadIndex()
        guard names.count==ev.kilometres.count,names.count>=2 else{return nil}
        if requireProviderGeometry && plan == nil {return nil}
        var witnessed = [Int:[Coordinate]]()
        if let plan {
            try plan.validate(for:t)
            guard plan.stopIndices.enumerated().allSatisfy({ abs(plan.nodes[$0.element].kilometre - ev.kilometres[$0.offset]) <= 1 })
            else {throw DataError.invalid("路路通经由与历史区间里程不符")}
            t.routing=plan
            if var via=try? journey(t), via.legs.enumerated().allSatisfy({ i,leg in
                let km = Double(ev.kilometres[i+1] - ev.kilometres[i])
                return abs(RailTrackJourney.length(leg)/1000 - km) <= max(2,km*0.045)
            }) {
                via.source=t.source
                via.source.note+=" 轨迹按路路通 \(plan.edition) 的同号车经由、历史停站及逐段里程重建。"
                try via.validate(for:t);return via
            }
            if let partial=try inspected(t,nil) {
                for (i,leg) in partial.enumerated() where leg.points.count>=2 {
                    let km=Double(ev.kilometres[i+1]-ev.kilometres[i])
                    if abs(RailTrackJourney.length(leg.points)/1000-km)<=max(2,km*0.045) {
                        witnessed[i]=try? Self.playbackPoints(leg.points)
                    }
                }
            }
        }
        let codes=ev.trainNumbers
        var options=Array(repeating:[[Coordinate]](),count:names.count-1)
        // An exact contiguous primary/secondary train number from the atlas, in travel direction.
        for key in Set(codes.flatMap{meta.lookup[$0] ?? []}).sorted() {
            guard let file=meta.groups[key] else{continue}
            let group:Group
            if let cached=groups[key] {group=cached} else {
                group=try JSONDecoder().decode(Group.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
                if groups.count>=24,let k=groups.keys.first {groups.removeValue(forKey:k)}
                groups[key]=group
            }
            var seen=Set<String>()
            for code in codes {
                for (_,row) in group.byNumber[code] ?? [] where seen.insert(row.id).inserted {
                    let calls=row.s.compactMap{call in call.first.flatMap{$0}.flatMap{meta.names.indices.contains($0) ? RailStationCall.key(meta.names[$0]) : nil}}
                    guard calls.count==row.s.count,row.p.count==calls.count-1 else{continue}
                    for i in options.indices {
                        let pairs=calls.indices.filter{calls[$0]==names[i]}.flatMap{a in
                            calls.indices.filter{$0>a && calls[$0]==names[i+1]}.map{(a,$0)}}
                        guard pairs.count==1,let (a,b)=pairs.first else {continue}
                        var combined:[Coordinate]=[]
                        for idx in row.p[a..<b] {
                            guard group.paths.indices.contains(idx) else{combined=[];break}
                            let encoded=group.paths[idx]
                            let leg:[Coordinate]
                            if let cache=recentLegs[key]?[encoded] {leg=cache} else {
                                guard let shape=try? Self.decode(encoded),shape.count>=2 else{combined=[];break}
                                if recentLegs.count>12 {recentLegs.removeAll(keepingCapacity:true)}
                                recentLegs[key,default:[:]][encoded]=shape;leg=shape
                            }
                            if let prev=combined.last, RailTrackJourney.metres(prev,leg[0])>120 {combined=[];break}
                            combined.append(contentsOf:leg)
                        }
                        let expected=Double(ev.kilometres[i+1]-ev.kilometres[i])
                        guard expected>0,combined.count>=2,abs(RailTrackJourney.length(combined)/1000-expected)<=max(2,expected*0.045) else{continue}
                        if !options[i].contains(combined) {options[i].append(combined)}
                    }
                }
            }
        }
        var legs=[[Coordinate]](),usesShared=false, usedStationComparison=false
        func agreement(_ values:[[Coordinate]],_ i:Int)->[Coordinate]? {
            if let existing=Self.uniqueCorridor(values) {return existing}
            let pins=publishedPins()
            guard let a=pins[names[i]],let b=pins[names[i+1]],let s=Self.stationCorridor(values,from:a,to:b) else{return nil}
            usedStationComparison=true;return s
        }
        for i in options.indices {
            let km=Double(ev.kilometres[i+1]-ev.kilometres[i]);guard km>0 else{return nil}
            if let physical=witnessed[i] {legs.append(physical);continue}
            if !options[i].isEmpty {
                let candidates = requireProviderGeometry ? options[i].filter{fitsWaypoints($0,plan:plan!,leg:i)}:options[i]
                guard let shape=agreement(candidates,i) ?? t.routing.flatMap({ plan in
                    agreement(options[i].filter { fitsWaypoints($0,plan:plan,leg:i) },i)
                }) else{throw DataError.invalid("同号车有不同轨迹：\(names[i]) → \(names[i+1])")}
                legs.append(shape)
            } else {
                // Another service documents available track, not this train's historic path.
                // Draw such candidates via the partial resolver, outside verified mileage.
                guard requireProviderGeometry, plan != nil else { return nil }
                var shapes=try pairShapes(names[i],names[i+1],km:km)
                if shapes.isEmpty {shapes=passingShapes(names[i],names[i+1],km:km)}
                if requireProviderGeometry {shapes=shapes.filter{fitsWaypoints($0,plan:plan!,leg:i)}}
                guard let shape=agreement(shapes,i) ?? t.routing.flatMap({ plan in
                    agreement(shapes.filter { fitsWaypoints($0,plan:plan,leg:i) },i)
                }) else{
                    throw DataError.invalid((shapes.isEmpty ? "缺少连续轨迹：" : "同站对有不同轨迹：")+"\(names[i]) → \(names[i+1])")
                }
                usesShared=true;legs.append(shape)
            }
        }
        var route=RailTrackJourney(id:"historic-shape/\(t.id)",train:t.train,serviceDate:t.serviceDate,stations:t.stops.map(\.station),legs:legs,source:t.source)
        route.source.note+=usesShared ? " 使用 \(meta.edition) 全国库同站对与里程一致的唯一已知轨迹重建，不作当年股道实测。"
            : " 参照 \(meta.edition) 随包同号列车的实际轨迹；每段核对方向与历史计价里程。"
        if usedStationComparison {route.source.note+=" 已比对站外轨迹；站内取一条有记录的接入线，不能据此确认当时的站台。"}
        try route.validate(for:t);return route
    }
    public func journey(_ input: RailTimetable, from: String? = nil, to: String? = nil) throws -> RailTrackJourney? {
        if from != nil || to != nil {
            guard let first=input.stops.first, let last=input.stops.last else { return nil }
            let ranges=RailStationCall.ranges(in: input.stops.map(\.station), from: from ?? first.station, to: to ?? last.station)
                .filter { (from != nil || $0.lowerBound == 0) && (to != nil || $0.upperBound == input.stops.count-1) }
            guard ranges.count == 1 else { throw DataError.invalid("请选择具体的上车和下车站次") }
            return try journey(input, indices: ranges[0])
        }
        return try journey(input, indices: nil)
    }

    public func journey(_ input: RailTimetable, indices: ClosedRange<Int>?) throws -> RailTrackJourney? {
        let table = try indices.map { try input.passengerSection(indices: $0) } ?? input
        let a = indices?.lowerBound ?? 0, b = indices?.upperBound ?? input.stops.count-1
        var match = try matching(input.train,date:input.serviceDate,expected:input,from:nil,to:nil,boarding:false,departure:nil)
        if match == nil,input.routing != nil {
            match=try matching(input.train,date:input.serviceDate,expected:input,from:nil,to:nil,boarding:false,departure:nil,geometryOnly:true)
        }
        if let match {
            do { return try geometry(match, table: table, indices: a..<b) }
            catch { try Task.checkCancellation(); if input.routing == nil { throw error } }
        }
        if input.routing == nil, (input.id.hasPrefix("dated:") || input.id.hasPrefix("edition:")),
           var reference = try loopReference(input) {
            if let indices {
                reference = try reference.slice(indices: indices)
                reference.serviceDate = table.serviceDate
            }
            try reference.validate(for: table)
            return reference
        }
        guard input.routing != nil, let inspected = try inspected(input, match) else { return nil }
        let range = a..<b
        guard range.upperBound <= inspected.count else { return nil }
        for i in range where inspected[i].points.count < 2 {
            throw DataError.invalid("缺少连续轨迹：\(input.stops[i].station) → \(input.stops[i+1].station)")
        }
        let legs = try inspected[range].map { try Self.playbackPoints($0.points) }
        var route = RailTrackJourney(id:"atlas-sections/\(table.id)", train:table.train, serviceDate:table.serviceDate,
            stations:table.stops.map(\.station), legs:legs, source:.init(title:"路路通经由 · 随包线路几何",
                url:"https://github.com/wensimehrp/chinese-railway-gtfs",retrievedOn:try loadIndex().edition,
                note:"按经由站所、线路和计价里程拼接。China Railway GTFS · Jeremy Gao / © OpenStreetMap contributors。"))
        route.referenceLegs = inspected.indices.filter { !range.contains($0) && inspected[$0].points.count>=2 }.map { inspected[$0].points }
        try route.validate(for:table)
        return route
    }

    /// A dated loop can call at different stations in a later map edition. Follow a single
    /// same-number run in order. Keep the dated calls, including both visits to the terminal.
    private func loopReference(_ table: RailTimetable) throws -> RailTrackJourney? {
        let keys = table.stops.map(\.stationKey)
        guard keys.count >= 3, keys.first == keys.last, Set(keys).count >= 3 else { return nil }
        let meta = try loadIndex(), numbers = LuluRouteDatabase.trainNames(table.train)
        let wanted = Set(keys), pins = publishedPins()
        var candidates = [[[Coordinate]]](), clocksAgree = false
        for key in Set(numbers.flatMap { meta.lookup[$0] ?? [] }).sorted() {
            guard let file = meta.groups[key] else { continue }
            let group: Group
            if let cached = groups[key] { group = cached }
            else { group = try JSONDecoder().decode(Group.self, from: Data(contentsOf: directory.appendingPathComponent(file))) }
            var seen = Set<String>()
            for code in numbers {
                for (_, row) in group.byNumber[code] ?? [] where seen.insert(row.id).inserted {
                    try Task.checkCancellation()
                    let names = row.s.compactMap { call -> String? in
                        guard call.count == 3, let i = call[0], meta.names.indices.contains(i) else { return nil }
                        return RailStationCall.key(meta.names[i])
                    }
                    guard names.count == row.s.count, row.p.count+1 == names.count else { return nil }
                    guard names.first == keys.first, names.last == keys.last else { continue }
                    let known = Set(names), stops = keys.indices.filter { known.contains(keys[$0]) }
                    let anchors = names.indices.filter { wanted.contains(names[$0]) }
                    guard stops.count >= 4, stops.map({ keys[$0] }) == anchors.map({ names[$0] }) else { return nil }
                    let sameClock = zip(stops, anchors).filter { i,j in
                        let stop = table.stops[i], call = row.s[j]
                        return (stop.departure != nil && stop.departure == call[2]) || (stop.arrival != nil && stop.arrival == call[1])
                    }
                    if sameClock.count >= 3 && sameClock.contains(where: { $0.0 > 0 && $0.0 < keys.count-1 }) { clocksAgree = true }
                    var legs = [[Coordinate]]()
                    for i in 1..<stops.count {
                        var shape = [Coordinate]()
                        for id in row.p[anchors[i-1]..<anchors[i]] {
                            guard group.paths.indices.contains(id), let part = decodedPair(group.paths[id]),
                                  shape.last.map({ RailTrackJourney.metres($0,part[0]) <= 120 }) ?? true else { return nil }
                            shape.append(contentsOf: part)
                        }
                        let between = (stops[i-1]+1)..<stops[i]
                        let controls = between.compactMap { pins[keys[$0]] }
                        guard controls.count == between.count, let pieces = Self.splitTrack(shape, at: controls) else { return nil }
                        legs += pieces
                    }
                    candidates.append(legs)
                }
            }
        }
        guard clocksAgree, !candidates.isEmpty else { return nil }
        let legs = (0..<(keys.count-1)).compactMap { i in Self.uniqueCorridor(candidates.map { $0[i] }) }
        guard legs.count == keys.count-1 else { return nil }
        let source = RailEvidence(title: "环线参考轨迹 · \(meta.edition) 全国径路库",
            url: "https://github.com/wensimehrp/chinese-railway-gtfs", retrievedOn: meta.edition,
            note: "停站和时刻取自\(table.source.title)。地图沿同号列车同方向的连续轨迹绘制，按本期站序分段。China Railway GTFS · Jeremy Gao / © OpenStreetMap contributors。")
        let route = RailTrackJourney(id: "loop-reference/\(table.id)", train: table.train, serviceDate: table.serviceDate,
            stations: table.stops.map(\.station), legs: legs, source: source)
        try route.validate(for: table)
        return route
    }

    /// Project a missing stop only inside its two known neighbouring calls. Reject a
    /// second pass or reversed controls. The projected vertex lies on the published line.
    private static func splitTrack(_ shape: [Coordinate], at pins: [Coordinate]) -> [[Coordinate]]? {
        guard shape.count >= 2 else { return nil }
        if pins.isEmpty { return [shape] }
        var cuts = [(edge: Int, fraction: Double, point: Coordinate)]()
        for pin in pins {
            var best: (edge: Int, fraction: Double, point: Coordinate)?, nearest = Double.infinity
            var firstPass: Double?, distance = 0.0
            let scale = cos(pin.latitude * .pi/180)
            for i in 1..<shape.count {
                let u = shape[i-1], v = shape[i], dx = (v.longitude-u.longitude)*scale, dy = v.latitude-u.latitude
                let den = dx*dx+dy*dy, span = RailTrackJourney.metres(u,v)
                guard den > 0 else { continue }
                let f = min(1,max(0,((pin.longitude-u.longitude)*scale*dx+(pin.latitude-u.latitude)*dy)/den))
                let p = Coordinate(u.latitude+f*dy,u.longitude+f*(v.longitude-u.longitude))
                let error = RailTrackJourney.metres(p,pin), at = distance+f*span
                if error <= 220 {
                    if let firstPass, at-firstPass > 950 { return nil }
                    if firstPass == nil { firstPass = at }
                    if error < nearest { nearest = error; best = (i,f,p) }
                }
                distance += span
            }
            guard let best, cuts.last.map({ ($0.edge,$0.fraction) < (best.edge,best.fraction) }) ?? true else { return nil }
            cuts.append(best)
        }
        var pieces = [[Coordinate]](), remaining = 1, start = shape[0]
        for cut in cuts {
            pieces.append([start] + shape[remaining..<cut.edge] + [cut.point])
            start = cut.point; remaining = cut.edge
        }
        pieces.append([start] + shape[remaining...])
        return pieces
    }

    public struct InspectedLeg: Sendable {
        public let points: [Coordinate]
        public let kind: Int?
        public let issue: String?
    }

    /// Match the dated trip once. Preserve its original vertices and each missing interval.
    public func inspectionLegs(_ table: RailTimetable) throws -> [InspectedLeg]? {
        let match = try matching(table.train, date: table.serviceDate, expected: table, from: nil,
                                 to: nil, boarding: false, departure: nil)
        return try inspected(table, match)
    }

    private func inspected(_ table: RailTimetable, _ match: Match?) throws -> [InspectedLeg]? {
        let empty = InspectedLeg(points: [], kind: nil, issue: nil)
        var rows = try match.map { match in try match.row.p.enumerated().map { i, index in
            try Task.checkCancellation()
            let kind = match.row.k.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            guard match.group.paths.indices.contains(index) else {
                return InspectedLeg(points: [], kind: kind, issue: nil)
            }
            do { return InspectedLeg(points: try Self.decode(match.group.paths[index], densify: false), kind: kind, issue: nil) }
            catch { return InspectedLeg(points: [], kind: kind, issue: error.localizedDescription) }
        } } ?? Array(repeating:empty, count:table.stops.count-1)
        guard let plan = table.routing, table.routingIssue == nil, rows.contains(where: { $0.points.count<2 }) else {
            return match == nil ? nil : rows
        }
        try plan.validate(for:table)
        let directory = directory.deletingLastPathComponent()
        if sectionEngine == nil, let engine = JSContext(),
           let script = try? String(contentsOf: directory.appendingPathComponent("section-router.js"), encoding:.utf8) {
            let folder = directory.appendingPathComponent("sections")
            let read: @convention(block) (String) -> String? = { file in
                guard file == "index.json" || file.range(of: #"^[0-9]+-[0-9a-f]{12}\.json$"#,options:.regularExpression) != nil else { return nil }
                return try? String(contentsOf: folder.appendingPathComponent(file),encoding:.utf8)
            }
            let decode: @convention(block) (String) -> [[Double]] = { text in
                (try? Self.decode(text, densify:false).map { [$0.latitude,$0.longitude] }) ?? []
            }
            engine.setObject(read,forKeyedSubscript:"readSection" as NSString)
            engine.setObject(decode,forKeyedSubscript:"decodeSection" as NSString)
            engine.evaluateScript(script)
            engine.evaluateScript("""
                const sectionFiles = new Map();
                function bucket(name) {
                  if (!sectionFiles.has(name)) {
                    const text = readSection(name);
                    if (!text) return {};
                    sectionFiles.set(name,JSON.parse(text));
                  }
                  return sectionFiles.get(name);
                }
                function fillSections(json, stations, seeds) {
                  const plan=JSON.parse(json), index=bucket("index.json");
                  if (index.version!==1) return [];
                  const titles=RailSectionRouter.lineFiles(plan,index.files);
                  const groups=Object.fromEntries(Object.values(titles).map(v=>[v.file,bucket(v.file)]));
                  return RailSectionRouter.complete(plan,stations,titles,groups,decodeSection,seeds)
                    .map((points,i)=>seeds[i].length ? [] : points);
                }
                """)
            sectionEngine=engine
        }
        guard let engine=sectionEngine else { return match == nil ? nil : rows }
        let seeds: [[[Double]]] = rows.map { leg in
            guard leg.points.count>=2, let a=leg.points.first, let b=leg.points.last else { return [] }
            return [[a.latitude,a.longitude],[b.latitude,b.longitude]]
        }
        let json=String(decoding:try JSONEncoder().encode(plan),as:UTF8.self)
        let result=engine.objectForKeyedSubscript("fillSections")?.call(withArguments:[json,table.stops.map(\.station),seeds])
        try Task.checkCancellation()
        if let values=result?.toArray() as? [[[Double]]], values.count==rows.count {
            for i in rows.indices where rows[i].points.count<2 && values[i].count>=2 {
                let points=values[i].compactMap { $0.count == 2 ? Coordinate($0[0],$0[1]) : nil }
                if points.count==values[i].count && points.allSatisfy(\.isValid) {
                    rows[i]=InspectedLeg(points:points,kind:4,issue:nil)
                }
            }
        }
        return rows
    }

    /// A dated board row and ordered call indices identify the boarded section.
    public func relaySection(train: String, origin: String, trip: String, indices: ClosedRange<Int>) throws -> (RailTimetable, RailTrackJourney) {
        guard let match = try matching(train, date: origin, expected: nil, from: nil, to: nil,
                                       boarding: false, departure: nil, trip: trip) else {
            throw DataError.invalid("全国径路库没有这份排图")
        }
        let table = try match.timetable.passengerSection(indices: indices)
        return (table, try geometry(match, table: table, indices: indices.lowerBound..<indices.upperBound))
    }

    private func geometry(_ match: Match, table: RailTimetable, indices: Range<Int>) throws -> RailTrackJourney {
        let input = match.timetable
        var legs: [[Coordinate]] = []
        for i in indices {
            try Task.checkCancellation()
            let path = match.row.p[i]
            guard match.group.paths.indices.contains(path) else {
                throw DataError.invalid("缺少连续轨迹：\(input.stops[i].station) → \(input.stops[i+1].station)")
            }
            let leg = try Self.decode(match.group.paths[path])
            if let prev = legs.last?.last, let next = leg.first, RailTrackJourney.metres(prev,next) > 120 {
                throw DataError.invalid("\(input.stops[i].station)站内的两段轨迹尚未衔接")
            }
            legs.append(leg)
        }
        var result = RailTrackJourney(id:"atlas-path/\(table.id)",train:input.train,serviceDate:table.serviceDate,
            stations:table.stops.map(\.station),legs:legs,source:.init(title:"全国车次径路 · 中国铁路 GTFS / OpenStreetMap",
            url:"https://github.com/wensimehrp/chinese-railway-gtfs",retrievedOn:try loadIndex().edition,
            note:"车次轨迹或同线路、同站序和里程的轨道。Jeremy Gao · CC BY 4.0，© OpenStreetMap contributors · ODbL。站内股道为近似位置。"))
        try result.validate(for:table)
        if indices.count < match.row.p.count {
            var reference: [[Coordinate]] = []
            for (i, index) in match.row.p.enumerated() where !indices.contains(i) {
                try Task.checkCancellation()
                guard match.group.paths.indices.contains(index),
                      let leg = try? Self.decode(match.group.paths[index], densify: false), leg.count >= 2 else { continue }
                reference.append(leg)
            }
            result.referenceLegs = reference
        }
        return result
    }
    public static func decode(_ text: String, densify: Bool = true) throws -> [Coordinate] {
        let bytes = Array(text.utf8)
        var at = 0, lon = 0, lat = 0, points: [Coordinate] = []
        func delta() throws -> Int {
            var bits = 0, shift = 0
            while at < bytes.count && shift <= 30 {
                let v = Int(bytes[at])-63; at += 1
                guard (0...63).contains(v) else { break }
                bits |= (v & 31) << shift
                if v < 32 { return (bits >> 1) ^ -(bits & 1) }
                shift += 5
            }
            throw DataError.invalid("全国铁路路线坐标无效")
        }
        while at < bytes.count {
            lon += try delta(); lat += try delta()
            let p = Coordinate(Double(lat)/100000,Double(lon)/100000)
            guard p.isValid else { throw DataError.invalid("全国铁路路线坐标越界") }
            if let prev=points.last, RailTrackJourney.metres(prev,p)>=33_000 {
                throw DataError.invalid("原始轨迹有缺口")
            }
            points.append(p)
        }
        return densify ? try playbackPoints(points) : points
    }
    private static func playbackPoints(_ raw: [Coordinate]) throws -> [Coordinate] {
        var points: [Coordinate] = []
        for p in raw {
            if let prev=points.last {
                let distance=RailTrackJourney.metres(prev,p)
                guard distance<33_000 else { throw DataError.invalid("原始轨迹有缺口") }
                let count=max(1,Int(ceil(distance/1800)))
                for j in 1..<count {
                    let f=Double(j)/Double(count)
                    points.append(.init(prev.latitude+(p.latitude-prev.latitude)*f,prev.longitude+(p.longitude-prev.longitude)*f))
                }
            }
            points.append(p)
        }
        return points
    }
}

private extension URL {
    var flatMapIfExists: URL? { FileManager.default.fileExists(atPath: path) ? self : nil }
}
