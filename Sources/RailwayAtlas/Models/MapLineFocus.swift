import Foundation
import MapKit
import RailwayCore

/// Map-local dimensions. A docked pane is already outside this viewport.
struct LineFitViewport: Equatable {
    var size: CGSize
    var leftFloat: CGRect = .zero
    var rightFloat: CGRect = .zero
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var statusFrame: CGRect = .zero

    var clearArea: CGRect {
        let viewport = CGRect(origin: .zero, size: size)
        let left = viewport.intersection(leftFloat), right = viewport.intersection(rightFloat)
        let start = left.isEmpty ? 0 : left.maxX
        let end = right.isEmpty ? size.width : right.minX
        guard end > start else { return viewport }
        return CGRect(x: start, y: topInset, width: end - start, height: max(0, size.height - topInset - bottomInset))
    }

    func mapRect(for bounds: MKMapRect) -> MKMapRect? {
        let base = clearArea
        guard base.width > 0, base.height > 0, !bounds.isNull else { return nil }
        let card = base.intersection(statusFrame)
        var areas = [base]
        if !card.isEmpty {
            // A dragged card can sit anywhere in the map. Try each clear strip;
            // a long east–west line should not be forced into a narrow column.
            areas = [
                CGRect(x: base.minX, y: card.maxY, width: base.width, height: base.maxY - card.maxY),
                CGRect(x: base.minX, y: base.minY, width: base.width, height: card.minY - base.minY),
                CGRect(x: base.minX, y: base.minY, width: card.minX - base.minX, height: base.height),
                CGRect(x: card.maxX, y: base.minY, width: base.maxX - card.maxX, height: base.height)
            ].filter { $0.width > 0 && $0.height > 0 }
        }
        // Fill 80% of the limiting dimension. Fractional margins also fit narrow screens.
        let world = MKMapSize.world.width
        func scale(_ area: CGRect) -> Double {
            max(bounds.width / (area.width * 0.8), bounds.height / (area.height * 0.8),
                world / 360 * 0.008 / size.width)
        }
        guard let clear = areas.min(by: { a, b in
            let x = scale(a), y = scale(b)
            return x == y ? a.width * a.height > b.width * b.height : x < y
        }) else { return nil }
        let units = scale(clear)
        let center = MKMapPoint(x: bounds.midX + (size.width / 2 - clear.midX) * units,
                                y: bounds.midY + (size.height / 2 - clear.midY) * units)
        return MKMapRect(x: center.x - size.width * units / 2, y: center.y - size.height * units / 2,
                         width: size.width * units, height: size.height * units)
    }

    func region(for bounds: MKMapRect) -> MKCoordinateRegion? {
        guard let rect = mapRect(for: bounds) else { return nil }
        let center = MKMapPoint(x: rect.midX, y: rect.midY)
        let world = MKMapSize.world.width
        let north = MKMapPoint(x: center.x, y: max(0, rect.minY)).coordinate.latitude
        let south = MKMapPoint(x: center.x, y: min(world, rect.maxY)).coordinate.latitude
        let location = center.coordinate
        // The Canvas fits a symmetric latitude span. Inscribe that span in the
        // projected rectangle so latitude cannot force a second zoom-out.
        return MKCoordinateRegion(center: location, span: MKCoordinateSpan(
            latitudeDelta: min(170, max(0.0001, 2 * min(north - location.latitude, location.latitude - south))),
            longitudeDelta: min(359, rect.width * 360 / world)))
    }
}

/// The focused route outlives the individual station being inspected.
struct MapLineFocus {
    var revision = UUID()
    let title: String
    var featureID: String?
    var stationID: String?
    var routeKey: String?
    var relationID: String?
    var trackName: String?
    var stopNames = Set<String>()
    var paths: [[Coordinate]] = []
    var pathColor: RailColor?
    var directionID: String?
    var directionStops = Set<String>()
    var directory = false
    var inspectionOwner: String?
    var inspectionLayers: [InspectionLayer] = []
    var inspectionDirectory: InspectionLine?
    var inspectionSummary: String?
    var overviewStatus: String?
    var requestedStops: [String]?
    var serviceDay: String?
    var overviewRetryable = false
    var verifiedStationScope = false
    var offlineRow: ChinaRailOffline.Line?
    var offlineDrawing: ChinaRailOffline.Drawing?
    var stopLocations: [String:[Coordinate]] = [:]

    func includes(_ line: RailLine) -> Bool {
        if line.id == featureID { return true }
        if let relationID { return line.routes?.contains { $0.id == relationID } == true }
        if let routeKey, line.routes?.contains(where: { $0.visibilityKey == routeKey }) == true { return true }
        guard let trackName else { return false }
        return (line.tags["name:zh-Hans"] ?? line.tags["name:zh"] ?? line.tags["name"]) == trackName
    }

    func includes(_ station: RailStation) -> Bool {
        if directionID != nil { return directionStops.contains(station.id) || directionStops.contains(station.tags["atlas:osm"] ?? "") }
        if let relationID { return station.routes?.contains { $0.id == relationID } == true }
        if let stationID { return station.id == stationID }
        let name = station.name, bare = name.hasSuffix("站") ? String(name.dropLast()) : name
        if let points = stopLocations[name] ?? stopLocations[bare] {
            return points.contains { RailTrackJourney.metres($0,station.coordinate) <= 1400 }
        }
        if verifiedStationScope { return false }
        if stopNames.contains(name) || stopNames.contains(bare) { return true }
        guard let routeKey else { return false }
        return station.routes?.contains { $0.visibilityKey == routeKey } == true
    }
}

/// Immutable, WGS84 selection data. Reading/decoding never runs on the UI actor.
actor LineOverviewReader {
    static let shared = LineOverviewReader()
    static func selected(_ title: String, _ names: [String]?) async throws -> Result? {
        try await shared.load(title,requested:names)
    }
    struct Ends: Sendable {
        var arriving: [Int:[Coordinate]] = [:], leaving: [Int:[Coordinate]] = [:]
        mutating func add(_ a: Int, _ b: Int, _ path: [Coordinate]) {
            guard let first=path.first, let last=path.last, a != b else { return }
            leaving[min(a,b),default:[]].append(a<b ? first : last)
            arriving[max(a,b),default:[]].append(a<b ? last : first)
        }
        func gaps(except joined: Set<Int>) -> Set<Int> {
            Set(arriving.compactMap { i,left in
                guard !joined.contains(i), let right=leaving[i],
                      !left.contains(where:{ a in right.contains{RailTrackJourney.metres(a,$0)<=120} }) else { return nil }
                return i
            })
        }
    }
    struct PriorHit: Decodable, Sendable {
        let ref: String, p: [Double]
        var point: Coordinate? {
            guard p.count==2,p.allSatisfy(\.isFinite),abs(p[0])<=85,abs(p[1])<=180 else {return nil}
            return Coordinate(p[0],p[1])
        }
    }
    struct Result: Sendable {
        let title: String, names: [String]
        var paths: [[Coordinate]]
        var covered: Set<Int>
        var pins: [RailStation]
        let record: InspectionLine?
        var joinGaps = Set<Int>()
        var ends = Ends(), joined = Set<Int>()
        var checkedTrainDay: String?
        var lookupMissing: [Int] = []
        var lookupPaths: [Int:[[Coordinate]]] = [:]
        var lookupHeld: [String:[PriorHit]] = [:]
        var lookupKilometres: [Int?]?
        var usedTrainShapes = false
        var offlineRow: ChinaRailOffline.Line?
        var offlineDrawing: ChinaRailOffline.Drawing?
        var missingSections: [String] {
            names.indices.dropLast().filter { !covered.contains($0) }.map { "\(names[$0])—\(names[$0 + 1])" }
        }
        var complete: Bool { names.count >= 2 && pins.count == names.count && covered.count == names.count-1 && joinGaps.isEmpty }
        var note: String {
            var text = "\(complete ? "全线已补全" : "部分覆盖") · \(pins.count)/\(names.count) 个站所，\(covered.count)/\(max(0,names.count-1)) 个区间"
            + (joinGaps.isEmpty ? "" : "，\(joinGaps.count) 处站内未接续")
            if checkedTrainDay != nil, pins.count<names.count {
                let present=Set(pins.compactMap{Int($0.id.split(separator:":").last ?? "")})
                let missing=names.indices.filter{!present.contains($0)}.map{names[$0]}
                text += "；待定位："+missing.prefix(3).joined(separator:"、")
                if missing.count>3 {text += "等 \(missing.count) 处"}
            }
            return text
        }
    }
    private struct Index: Decodable { let schema: Int, files: [String:String], aliases: [String:String], trainDay: String? }
    private struct Edge: Decodable {
        let a,b: Int, shape: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            a = try row.decode(Int.self); b = try row.decode(Int.self); shape = try row.decode(String.self)
        }
    }
    private struct Join: Decodable {
        let station: Int, shape: String
        init(from decoder: Decoder) throws {
            var row = try decoder.unkeyedContainer()
            station = try row.decode(Int.self); shape = try row.decode(String.self)
        }
    }
    private struct Line: Decodable {
        let names: [String], pins: [[Double]?], edges: [Edge], joins: [Join], gaps: [Int]
        let stationSources: [String:[String]]?, lookupMissing: [Int]?
        let lookupHeld: [String:[PriorHit]]?, lookupKilometres: [Int?]?
    }
    private var index: Index?
    private var cached: [String: Result] = [:]
    private let folder: URL
    init(folder: URL = MapContextFiles.directory.appendingPathComponent("overviews")) { self.folder = folder }

    func load(_ rawTitle: String, requested: [String]?) throws -> Result? {
        try Task.checkCancellation()
        if index == nil {
            index = try? JSONDecoder().decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("index.json")))
        }
        let title = index?.aliases[rawTitle] ?? rawTitle
        let explicit = rawTitle.hasPrefix("cnpack:")
        if explicit || (index?.files[title] == nil && requested == nil),
           let row = ChinaRailOffline.resolve(explicit ? String(rawTitle.dropFirst(7)):rawTitle),
           let drawing = try ChinaRailOffline.drawing(row) {
            let paths = drawing.parts.compactMap { try? NationalJourneyPaths.decode($0,densify:false) }
            let names = drawing.stops.map(\.name)
            return Result(title:row.name,names:names,paths:paths,covered:[],pins:(drawing.stops+drawing.connections).map(\.pin),
                          record:nil,offlineRow:row,offlineDrawing:drawing)
        }
        func agrees(_ names: [String]) -> Bool {
            guard let requested else { return true }
            // A local or historical directory can use the same title for a different alignment.
            return requested == names || requested == Array(names.reversed())
        }
        if let hit = cached[title], agrees(hit.names) { return hit }
        let record = (try? InspectionDirectory.bundled.get())?.byTitle[title]
        if index?.schema == 1, let file = index?.files[title],
           let bucket = try? JSONDecoder().decode([String:Line].self, from: Data(contentsOf: folder.appendingPathComponent(file))),
           let line = bucket[title], agrees(line.names), line.pins.count == line.names.count {
            var paths: [[Coordinate]] = [], covered = Set<Int>(), pins: [RailStation] = [], ends=Ends()
            for (i, row) in line.pins.enumerated() {
                guard let row, row.count == 2 else { continue }
                let point = Coordinate(row[0], row[1]); guard point.isValid else { continue }
                var tags=["railway":"station","source":"铁道漫游线路目录 / OpenStreetMap / Wikidata"]
                if let fields=line.stationSources?[String(i)], let ref=fields.first {
                    tags["source"] = ref.hasPrefix("Q") ? "Wikidata: \(ref)" : "OpenStreetMap: \(ref)"
                    tags["atlas:stationRef"] = ref
                    if fields.count > 2, !fields[2].isEmpty { tags["atlas:sourceState"] = fields[2] }
                }
                pins.append(RailStation(id:"line:\(title):\(i)",name:line.names[i],coordinate:point,tags:tags))
            }
            let missing=(line.lookupMissing ?? []).filter{line.pins.indices.contains($0) && line.pins[$0] == nil}
            var lookupPaths:[Int:[[Coordinate]]]=[:]
            for edge in line.edges {
                try Task.checkCancellation()
                guard 0 <= edge.a, edge.a < edge.b, edge.b < line.names.count,
                      let points = try? NationalJourneyPaths.decode(edge.shape, densify: false), points.count >= 2 else { continue }
                paths.append(points); covered.formUnion(edge.a..<edge.b); ends.add(edge.a,edge.b,points)
                for i in missing where edge.a<i && i<edge.b {lookupPaths[i,default:[]].append(points)}
            }
            var gaps = Set(line.gaps), joined = Set<Int>()
            for join in line.joins {
                guard let path = try? NationalJourneyPaths.decode(join.shape, densify: false), path.count >= 2 else {
                    gaps.insert(join.station); continue
                }
                paths.append(path); joined.insert(join.station)
            }
            let result = Result(title: title, names: line.names, paths: paths, covered: covered, pins:pins, record: record,
                                joinGaps: gaps.union(ends.gaps(except:joined)), ends:ends, joined:joined, checkedTrainDay:index?.trainDay,
                                lookupMissing:missing,lookupPaths:lookupPaths,lookupHeld:line.lookupHeld ?? [:],
                                lookupKilometres:line.lookupKilometres?.count==line.names.count ? line.lookupKilometres : nil)
            if cached.count >= 16 { cached.removeAll(keepingCapacity: true) }
            cached[title] = result
            return result
        }
        // Also works with a local-only directory absent from the built-in edition.
        guard let names = requested ?? record?.stops.map(\.name), !names.isEmpty else { return nil }
        let positions = Dictionary(grouping: names.indices, by: {names[$0]})
        var paths: [[Coordinate]] = [], covered = Set<Int>(), ends = Ends()
        for edge in MapContextFiles.sections(title, stops: Set(names)) {
            try Task.checkCancellation()
            guard let a = positions[edge.from], a.count == 1, let b = positions[edge.to], b.count == 1,
                  a[0] != b[0] else { continue }
            // Different station sequences cannot borrow implied intermediate stops.
            guard abs(a[0]-b[0]) == 1 else { continue }
            paths.append(edge.points); covered.insert(min(a[0],b[0])); ends.add(a[0],b[0],edge.points)
        }
        return Result(title: title, names: names, paths: paths, covered: covered, pins: names.compactMap {NationalDirectoryPins.byName[$0]},
                      record: record.flatMap { agrees($0.stops.map(\.name)) ? $0 : nil },
                      joinGaps:ends.gaps(except:[]), ends:ends)
    }
}

/// Check only public names listed as unsurveyed in the current directory. No
/// camera position, ticket, travel date or user-entered line leaves the device.
actor LineStationLookup {
    static let shared = LineStationLookup()
    struct Hit: Sendable { let point:Coordinate, ref:String }
    private var cache:[String:(Date,[Hit])] = [:]
    private let session:URLSession
    init(session:URLSession = URLSession(configuration:.ephemeral)) { self.session=session }

    private func find(_ names:[String]) async throws -> [String:[Hit]] {
        let todo=Set(names.filter{(cache[$0]?.0 ?? .distantPast) <= Date()})
        if !todo.isEmpty {
            let template=try String(contentsOf:MapContextFiles.directory.appendingPathComponent("station-query.rq"),encoding:.utf8)
            var forms:[String:Set<String>]=[:]
            for n in todo {
                var variants=[n,n+"站"]
                if n.hasSuffix("所"), !n.hasSuffix("线路所") { variants.append(String(n.dropLast())+"线路所") }
                if !n.hasSuffix("所") { variants += ["线路所","乘降所","乘降点","信号所"].map{n+$0} }
                for form in variants { forms[form,default:[]].insert(n) }
            }
            let values=try forms.keys.sorted().map{String(decoding:try JSONEncoder().encode($0),as:UTF8.self)}.joined(separator:" ")
            var url=URLComponents(string:"https://qlever.dev/api/osm-planet")!
            url.queryItems=[URLQueryItem(name:"query",value:template.replacingOccurrences(of:"__NAMES__",with:values)),
                            URLQueryItem(name:"action",value:"tsv_export")]
            guard let endpoint=url.url else { throw DataError.invalid("站所查询地址无效") }
            var request=URLRequest(url:endpoint,timeoutInterval:25)
            request.httpShouldHandleCookies=false
            let (bytes,res)=try await session.bytes(for:request)
            defer { bytes.task.cancel() }
            guard let http=res as? HTTPURLResponse,http.statusCode==200,http.url?.host=="qlever.dev",
                  http.expectedContentLength<131072 else {throw DataError.invalid("站所来源未响应")}
            var data=Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count>=131072 {throw DataError.invalid("站所查询回复过大")}
            }
            var rows=String(decoding:data,as:UTF8.self).split(whereSeparator:\.isNewline)[...]
            guard rows.popFirst()=="?id\t?n\t?p" else {throw DataError.invalid("站所查询格式已变")}
            var found:[String:[Hit]]=[:]
            for row in rows {
                let fields=row.components(separatedBy:"\t")
                let prefix="<https://www.openstreetmap.org/node/"
                guard fields.count==3, fields[0].hasPrefix(prefix),fields[0].hasSuffix(">"),
                      fields[2].hasPrefix("POINT("),fields[2].hasSuffix(")"),
                      let id=UInt64(fields[0].dropFirst(prefix.count).dropLast()),
                      let name=try? JSONDecoder().decode(String.self,from:Data(fields[1].utf8)) else { continue }
                let xy=fields[2].dropFirst(6).dropLast().split(separator:" ")
                guard xy.count==2,let lon=Double(xy[0]),let lat=Double(xy[1]),
                      lat>17,lat<55,lon>72,lon<137 else {continue}
                for n in forms[name] ?? [] {found[n,default:[]].append(Hit(point:Coordinate(lat,lon),ref:"node/\(id)"))}
            }
            try Task.checkCancellation()
            if cache.count+todo.count>192 { cache.removeAll(keepingCapacity:true) }
            for n in todo {cache[n]=(Date().addingTimeInterval(600),found[n] ?? [])}
        }
        return Dictionary(uniqueKeysWithValues:Set(names).map{($0, cache[$0]?.1 ?? [])})
    }
    func resolve(_ result:LineOverviewReader.Result, _ line:InspectionLine) async throws -> [RailStation] {
        guard line.stops.map(\.name)==result.names else { return [] }
        var slots=[Coordinate?](repeating:nil,count:result.names.count), additions:[RailStation]=[]
        for pin in result.pins {
            if let i=Int(pin.id.split(separator:":").last ?? ""), slots.indices.contains(i) {slots[i]=pin.coordinate}
        }
        let marks=result.lookupKilometres ?? line.stops.map(\.kilometre)
        func acceptable(_ p:Coordinate,_ i:Int) -> Bool {
            if let paths=result.lookupPaths[i], !paths.isEmpty {
                let scale=cos(p.latitude * .pi/180)
                guard paths.contains(where:{ path in
                    zip(path,path.dropFirst()).contains{ a,b in
                        let x=(a.longitude-p.longitude)*scale,y=a.latitude-p.latitude
                        let dx=(b.longitude-a.longitude)*scale,dy=b.latitude-a.latitude
                        let norm=dx*dx+dy*dy,t=norm>0 ? min(1,max(0,-(x*dx+y*dy)/norm)) : 0
                        return 111195*hypot(x+t*dx,y+t*dy)<=1400
                    }
                }) else {return false}
            }
            var matched:[Int]=[]
            for direction in [-1,1] {
                var j=i+direction
                while slots.indices.contains(j),slots[j]==nil {j+=direction}
                guard slots.indices.contains(j),let q=slots[j] else {continue}
                let span=marks[min(i,j)...max(i,j)]
                let kms=span.compactMap{$0}
                guard kms.count==span.count,zip(kms,kms.dropFirst()).allSatisfy({$0.0 <= $0.1}),
                      let a=kms.first,let b=kms.last,b>a,b-a<=90 else {continue}
                let km=b-a,d=RailTrackJourney.metres(p,q)
                if d<Double(max(0,km*320-1800)) || d>Double(km*1100+1700) {return false}
                matched.append(km)
            }
            let near=matched.min() ?? Int.max
            return matched.count==2 && near<=45 || result.names[i].hasSuffix("所") && near<=18
        }
        for start in stride(from:0,to:result.lookupMissing.count,by:8) {
            try Task.checkCancellation()
            let batch=result.lookupMissing[start..<min(start+8,result.lookupMissing.count)].filter{ slots.indices.contains($0) && slots[$0]==nil }
            let found=try await find(batch.map{result.names[$0]})
            var accepted:[(Int,Hit)]=[]
            for i in batch {
                let held=result.lookupHeld[String(i)] ?? []
                if held.contains(where:{ h in h.point.map{acceptable($0,i)} ?? true }) {continue}
                let hits=(found[result.names[i]] ?? []).filter{hit in
                    acceptable(hit.point,i) && !held.contains(where:{ h in
                        h.ref==hit.ref || (h.point.map{RailTrackJourney.metres($0,hit.point)<=500} ?? true)
                    })
                }
                guard let hit=hits.first,hits.allSatisfy({RailTrackJourney.metres($0.point,hit.point)<=500}) else {continue}
                accepted.append((i,hit))
            }
            for (i,hit) in accepted {
                slots[i]=hit.point
                additions.append(RailStation(id:"line:\(line.title):\(i)",name:result.names[i],coordinate:hit.point,
                    tags:["railway":"station","source":"OpenStreetMap: \(hit.ref)","atlas:stationRef":hit.ref]))
            }
        }
        return additions
    }
}

enum MapContextFiles {
    struct PhysicalLine: Decodable {
        let title: String
        let speed: Int
        var color: RailColor { RailCategory.classify(["railway":"rail", "maxspeed":String(speed)]).color }
    }
    static let directory: URL = {
        #if ATLAS_STANDALONE_MAC
        return StandaloneMacResources.stationDirectory
        #else
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("station-directory")
        if let bundled, FileManager.default.fileExists(atPath: bundled.appendingPathComponent("national.js").path) { return bundled }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web/station-directory")
        #endif
    }()
    private static let index: [String: String] = {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("lines/index.json")) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    static let physicalLines: [String: PhysicalLine] = {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("lines/physical-lines.json")) else { return [:] }
        return (try? JSONDecoder().decode([String: PhysicalLine].self, from: data)) ?? [:]
    }()
    static func directoryLine(for track: String) -> InspectionLine? {
        (try? InspectionDirectory.bundled.get())?.byTitle[physicalLines[track]?.title ?? track]
    }
    static func parts(_ name: String, stops: Set<String>? = nil) -> [[Coordinate]] {
        sections(name, stops: stops).map(\.points)
    }

    struct Section: Sendable {
        let from, to: String
        let points: [Coordinate]
    }
    static func sections(_ name: String, stops: Set<String>? = nil) -> [Section] {
        let name = physicalLines[name]?.title ?? name
        guard let file = index[name],
              let data = try? Data(contentsOf: directory.appendingPathComponent("lines").appendingPathComponent(file)),
              let rows = (try? JSONDecoder().decode([String: [[String]]].self, from: data))?[name] else { return [] }
        return rows.compactMap {
            guard $0.count == 3, stops?.contains($0[0]) != false, stops?.contains($0[1]) != false else { return nil }
            guard let path = try? NationalJourneyPaths.decode($0[2], densify: false), path.count > 1 else { return nil }
            return Section(from: $0[0], to: $0[1], points: path)
        }
    }
}
