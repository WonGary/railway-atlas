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
    private var pairPoints:[String:[Coordinate]]=[:]
    private func fillPairIndex() throws {
        if pairIndex != nil {return}
        let meta=try loadIndex()
        var pairs=[String:Set<String>]()
        var through = [String: Set<[Int]>](), ids = [String:Int](), shapes = [String]()
        var departing = [String:Set<Int>]()
        for file in Set(meta.groups.values).sorted() {
            try Task.checkCancellation()
            let group=try JSONDecoder().decode(Group.self,from:Data(contentsOf:directory.appendingPathComponent(file)))
            let geometryIDs = group.paths.map { encoded -> Int in
                if let id=ids[encoded] {return id}
                let id=shapes.count; ids[encoded]=id; shapes.append(encoded); return id
            }
            var done=Set<String>()
            for items in group.byNumber.values {
                for (_,row) in items where done.insert(row.id).inserted {
                    guard row.p.count+1==row.s.count else{continue}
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
        pairIndex=pairs; throughPairs=through; encodedShapes=shapes; departingShapes=departing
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
    /// Cut a published through-train's actual rail polyline at the station pin. At least one
    /// endpoint MUST be a named timetable stop of that geometry. Refuse a loop with two
    /// possible passes by the station, and retain the original geometry up to the projection.
    private func passingShapes(_ a:String,_ b:String,km:Double) -> [[Coordinate]] {
        let pins=publishedPins()
        var found=[[Coordinate]]()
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
                    found.append(reverse ? Array(leg.reversed()):leg)
                }
            }
        }
        return found
    }
    /// Discriminate parallel passenger corridors with the provider's intermediate
    /// stations/junctions. Path length alone is not evidence for a specific railway.
    private func fitsWaypoints(_ shape:[Coordinate], plan:LuluRoutePlan, leg:Int) -> Bool {
        guard plan.stopIndices.indices.contains(leg+1), shape.count>=2 else{return false}
        let start=plan.stopIndices[leg],end=plan.stopIndices[leg+1], pins=publishedPins()
        guard end-start>=2 else{return false}
        var controls=[(Coordinate,Double)]()
        for i in (start+1)..<end {
            if let p=pins[plan.nodes[i].station] {
                controls.append((p,Double(plan.nodes[i].kilometre-plan.nodes[start].kilometre)*1000))
            }
        }
        guard !controls.isEmpty else{return false}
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
    private var sectionEngine: JSContext?
    public init(directory: URL? = nil) {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web/station-directory/paths")
        self.directory = directory ?? Bundle.main.resourceURL?.appendingPathComponent("station-directory/paths")
            .flatMapIfExists ?? checkout
    }
    private func loadIndex() throws -> Index {
        if let index { return index }
        let item = try JSONDecoder().decode(Index.self, from: Data(contentsOf: directory.appendingPathComponent("index.json")))
        guard item.version == 1 else { throw DataError.invalid("请更新全国铁路路线资料") }
        index = item
        return item
    }
    private struct Match {
        let row: Row, timetable: RailTimetable, group: Group, first: Int, last: Int
    }
    private func matching(_ train: String, date: String, expected: RailTimetable?, from: String?, to: String?,
                          boarding: Bool, departure: String?, trip: String? = nil, geometryOnly: Bool = false) throws -> Match? {
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("index.json").path) else { return nil }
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
                        guard signature != nil, expected?.stops.map(\.station) == stops.map(\.station) else {continue}
                    } else if let expected,expected.stops != stops {continue}
                    let pairs = stops.indices.filter { from == nil ? $0 == 0 : stops[$0].station == from }.flatMap { a in
                        stops.indices.filter { $0 > a && (to == nil ? $0 == stops.count-1 : stops[$0].station == to) }.map { (a,$0) }
                    }
                    guard pairs.count == 1, let (a,b) = pairs.first, let minute = stops[a].departure else { continue }
                    if let departure, !departure.isEmpty, RailCivilDate.minute(departure) != minute % 1440 { continue }
                    let origin = boarding ? RailCivilDate.addingDays(-(minute/1440), to: date) : date
                    guard let origin, index.calendars.indices.contains(row.c),
                          geometryOnly || index.calendars[row.c].contains(origin.replacingOccurrences(of:"-",with:"")),
                          numbers.contains(primary) || row.a.contains(where: { (geometryOnly || ($0.start <= origin && origin <= $0.end)) && !numbers.isDisjoint(with:$0.names) }) else { continue }
                    let tt = expected ?? RailTimetable(id:"national:\(row.id):\(origin)",train:train,serviceDate:origin,
                        source:.init(title:"中国铁路 GTFS · Jeremy Gao",url:"https://github.com/wensimehrp/chinese-railway-gtfs",
                                     retrievedOn:index.edition),stops:stops)
                    matches.append(Match(row:row,timetable:tt,group:group,first:a,last:b))
                }
            }
        }
        if geometryOnly && matches.count > 1 {
            func shape(_ m:Match)->[String?] {m.row.p.map{m.group.paths.indices.contains($0) ? m.group.paths[$0] : nil}}
            let first=shape(matches[0])
            guard matches.dropFirst().allSatisfy({shape($0)==first}) else {return nil}
            return matches[0]
        }
        guard matches.count <= 1 else { throw DataError.invalid("该日期有多个时刻版本，请选择具体车次") }
        return matches.first
    }
    public func timetable(train: String, date: String, from: String? = nil, to: String? = nil,
                          boarding: Bool = false, departure: String? = nil) throws -> RailTimetable? {
        try matching(train, date:date, expected:nil, from:from, to:to, boarding:boarding, departure:departure)?.timetable
    }
    /// Historical station calls establish the date; a shape is a reconstruction, never proof a train ran.
    /// Require actual same-number atlas tracks, a unique directed station pair, and an independent mileage check.
    public func historicalJourney(_ ev:HistoricalPassengerRoutes.Evidence, topology:LuluRouteDatabase?,edition:String) throws -> RailTrackJourney? {
        let plan = try topology?.historicalSection(train:ev.table.train, stations:ev.table.stops.map(\.station),
                                                  kilometres:ev.kilometres, edition:edition)
        return try historicalJourney(ev, plan:plan)
    }

    public func historicalJourney(_ ev:HistoricalPassengerRoutes.Evidence, plan:LuluRoutePlan?) throws -> RailTrackJourney? {
        var t=ev.table
        let names=t.stops.map(\.station), meta=try loadIndex()
        guard names.count==ev.kilometres.count,names.count>=2 else{return nil}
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
        let codes=LuluRouteDatabase.trainNames(t.train)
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
                    let calls=row.s.compactMap{call in call.first.flatMap{$0}.flatMap{meta.names.indices.contains($0) ? meta.names[$0] : nil}}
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
        var legs=[[Coordinate]](),usesShared=false
        for i in options.indices {
            let km=Double(ev.kilometres[i+1]-ev.kilometres[i]);guard km>0 else{return nil}
            if let physical=witnessed[i] {legs.append(physical);continue}
            if !options[i].isEmpty {
                guard let shape=Self.uniqueCorridor(options[i]) ?? t.routing.flatMap({ plan in
                    Self.uniqueCorridor(options[i].filter { fitsWaypoints($0,plan:plan,leg:i) })
                }) else{throw DataError.invalid("同号车有不同轨迹：\(names[i]) → \(names[i+1])")}
                legs.append(shape)
            } else {
                var shapes=try pairShapes(names[i],names[i+1],km:km)
                if shapes.isEmpty {shapes=passingShapes(names[i],names[i+1],km:km)}
                guard let shape=Self.uniqueCorridor(shapes) ?? t.routing.flatMap({ plan in
                    Self.uniqueCorridor(shapes.filter { fitsWaypoints($0,plan:plan,leg:i) })
                }) else{
                    throw DataError.invalid((shapes.isEmpty ? "缺少连续轨迹：" : "同站对有不同轨迹：")+"\(names[i]) → \(names[i+1])")
                }
                usesShared=true;legs.append(shape)
            }
        }
        var route=RailTrackJourney(id:"historic-shape/\(t.id)",train:t.train,serviceDate:t.serviceDate,stations:names,legs:legs,source:t.source)
        route.source.note+=usesShared ? " 使用 \(meta.edition) 全国库同站对与里程一致的唯一已知轨迹重建，不作当年股道实测。"
            : " 参照 \(meta.edition) 随包同号列车的实际轨迹；每段核对方向与历史计价里程。"
        try route.validate(for:t);return route
    }
    public func journey(_ input: RailTimetable, from: String? = nil, to: String? = nil) throws -> RailTrackJourney? {
        var match = try matching(input.train,date:input.serviceDate,expected:input,from:from,to:to,boarding:false,departure:nil)
        if match == nil,input.routing != nil {
            match=try matching(input.train,date:input.serviceDate,expected:input,from:from,to:to,boarding:false,departure:nil,geometryOnly:true)
        }
        let table = try (from != nil && to != nil) ? input.passengerSection(from:from!,to:to!) : input
        if let match {
            do { return try geometry(match, table: table, indices: match.first..<match.last) }
            catch { try Task.checkCancellation(); if input.routing == nil { throw error } }
        }
        guard input.routing != nil, let inspected = try inspected(input, match) else { return nil }
        let a = from.flatMap { name in input.stops.firstIndex { $0.station == name } } ?? 0
        let range = a..<(a + table.stops.count - 1)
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
