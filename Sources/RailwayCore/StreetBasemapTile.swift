import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The two providers use OpenMapTiles and Shortbread respectively. Keep the
/// drawing order independent of how layers were serialized in the MVT.
public struct StreetBasemapTile: Sendable {
    private static let areas = ["land", "landuse", "landcover", "park", "sites", "ocean", "water", "water_polygons", "street_polygons", "building", "buildings"]
    private static let lines = ["waterway", "water_lines", "ferries", "boundary", "boundaries", "transportation", "streets"]
    private static let names = ["place", "place_labels", "water_name", "water_polygons_labels", "water_lines_labels", "transportation_name", "street_labels", "street_labels_points"]
    private struct Shape: Sendable {
        let paths: [[CGPoint]]
        let bounds: CGRect
        let kind: String
        let label: String
        let localPlaceName: String?
        let rank: Int
    }
    private var layers: [String: [Shape]] = [:]
    public private(set) var pointCount = 0
    private static let invalid = DataError.invalid("街道底图瓦片损坏或过大")
    private enum Selection { case street, placeLabels, satelliteTile }
    public init(_ data: Data, satelliteLabelsOnly: Bool = false) throws {
        try self.init(data, selection: satelliteLabelsOnly ? .placeLabels : .street)
    }
    public init(_ data: Data, satelliteNamesOnly: Bool) throws {
        try self.init(data, selection: satelliteNamesOnly ? .satelliteTile : .street)
    }
    private init(_ data: Data, selection: Selection) throws {
        guard data.count <= VectorTileDecoder.maxBytes else { throw Self.invalid }
        var tile = ProtoReader(data)
        while let field = try tile.field() {
            if field == 26 { try readLayer(tile.bytes(), selection: selection) }
            else { try tile.skip(field & 7) }
        }
    }
    private mutating func readLayer(_ bytes: Data, selection: Selection) throws {
        if selection != .street {
            let labels = selection == .placeLabels ? ["place", "water_name", "transportation_name"] : Self.names
            var header = ProtoReader(bytes)
            while let field = try header.field() {
                if field == 10 {
                    guard labels.contains(try header.string()) else { return }
                    break
                }
                try header.skip(field & 7)
            }
        }
        var r = ProtoReader(bytes), name = "", extent = 4096
        var keys = [String](), values = [String](), features = [Data]()
        while let field = try r.field() {
            switch field {
            case 10: name = try r.string()
            case 18: features.append(try r.bytes())
            case 26: keys.append(try r.string())
            case 34: values.append(try VectorTileDecoder.value(r.bytes()))
            case 40:
                let n = try r.varint()
                guard (1...65536).contains(n) else { throw Self.invalid }
                extent = Int(n)
            default: try r.skip(field & 7)
            }
            guard features.count <= 100_000, keys.count <= 10_000, values.count <= 500_000 else { throw Self.invalid }
        }
        let area = Self.areas.contains(name), line = Self.lines.contains(name), label = Self.names.contains(name)
        guard area || line || label else { return }
        for feature in features {
            var item = ProtoReader(feature), tags = [String:String](), kind: UInt64 = 0, bytes = Data()
            while let field = try item.field() {
                switch field {
                case 18:
                    var pairs = ProtoReader(try item.bytes())
                    while !pairs.isAtEnd {
                        let k = try pairs.varint(), v = try pairs.varint()
                        guard k < keys.count, v < values.count else { throw Self.invalid }
                        tags[keys[Int(k)]] = values[Int(v)]
                    }
                case 24: kind = try item.varint()
                case 34: bytes = try item.bytes()
                default: try item.skip(field & 7)
                }
            }
            guard label || (area && kind == 3) || (line && kind == 2) else { continue }
            let category = tags["class"] ?? tags["subclass"] ?? tags["kind"] ?? tags["type"] ?? name
            if selection == .placeLabels && SatelliteName.Kind(layer: name, category: category) == nil { continue }
            if selection == .satelliteTile && ["rail", "railway", "transit", "subway", "tram"].contains(category) { continue }
            if selection == .street {
                let railKinds: Set<String> = ["rail","railway","subway","light_rail","monorail","tram","funicular","transit","station","railway_station","train_station","tram_stop","platform","concourse","station_area","halt"]
                if [category,tags["subclass"] ?? "",tags["kind"] ?? "",tags["building"] ?? "",tags["landuse"] ?? ""].contains(where: {railKinds.contains($0)})
                    || ["true","1","yes"].contains(tags["rail"] ?? "")
                    || tags["railway"].map({!$0.isEmpty && $0 != "no"}) == true
                    || tags["public_transport"].map({!$0.isEmpty && $0 != "no"}) == true { continue }
            }
            let nameKeys = selection == .street
                ? ["name","name:zh-Hans","name_zh-Hans","name:zh","name_zh","name:en","name_en"]
                : ["name:zh-Hans","name_zh-Hans","name:zh","name_zh","name","name:en","name_en"]
            let text = nameKeys
                .lazy.compactMap { tags[$0] }.first { !$0.isEmpty }
                ?? (selection == .satelliteTile && name == "transportation_name" ? tags["ref"] ?? "" : "")
            if label && text.isEmpty { continue }
            var geometry = ProtoReader(bytes), paths = [[CGPoint]](), path = [CGPoint](), bounds = CGRect.null
            var x: Int64 = 0, y: Int64 = 0
            while !geometry.isAtEnd {
                let command = try geometry.varint(), count = command >> 3, op = command & 7
                if op == 7 && count == 1 { continue }
                guard (op == 1 || op == 2), count > 0, count <= 600_000 - pointCount else { throw Self.invalid }
                for _ in 0..<count {
                    if op == 1 && !path.isEmpty { paths.append(path); path = [] }
                    let dx = try geometry.signed(), dy = try geometry.signed()
                    guard absBound(dx), absBound(dy) else { throw Self.invalid }
                    x += dx; y += dy
                    guard absBound(x), absBound(y) else { throw Self.invalid }
                    let point = CGPoint(x: Double(x) / Double(extent), y: Double(y) / Double(extent))
                    bounds = bounds.union(CGRect(origin: point, size: .zero))
                    path.append(point)
                    pointCount += 1
                }
            }
            if !path.isEmpty { paths.append(path) }
            if !paths.isEmpty {
                // Cached iOS tiles can serve both languages without another request.
                let local = selection == .satelliteTile && (name == "place" || name == "place_labels")
                    ? tags["name"].flatMap { $0.isEmpty || $0 == text ? nil : String($0.prefix(100)) } : nil
                layers[name, default: []].append(Shape(paths: paths, bounds: bounds, kind: category,
                    label: String(text.prefix(100)), localPlaceName: local, rank: Int(tags["rank"] ?? "") ?? 20))
            }
        }
    }
    private func absBound(_ n: Int64) -> Bool { (-10_000_000...10_000_000).contains(n) }

    /// Anchor the text in geographic space. MapKit lays out glyphs across tile boundaries.
    public func satelliteNames(in tile: RailTile) -> [SatelliteName] {
        var names: [SatelliteName] = []
        for layer in ["place", "water_name", "transportation_name"] {
            for shape in layers[layer] ?? [] {
                guard let kind = SatelliteName.Kind(layer: layer, category: shape.kind),
                      let part = shape.paths.max(by: { $0.count < $1.count }), let first = part.first else { continue }
                var anchor = first
                if part.count > 1 {
                    let segments = zip(part, part.dropFirst())
                    var remaining = segments.reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } / 2
                    for (a, b) in segments {
                        let length = hypot(b.x - a.x, b.y - a.y)
                        if remaining <= length, length > 0 {
                            anchor = CGPoint(x: a.x + (b.x - a.x) * remaining / length,
                                             y: a.y + (b.y - a.y) * remaining / length)
                            break
                        }
                        remaining -= length
                    }
                }
                // Buffered features occur in adjacent tiles too. Keep their owner.
                guard (0..<1).contains(anchor.x), (0..<1).contains(anchor.y) else { continue }
                names.append(SatelliteName(text: shape.label, kind: kind, rank: shape.rank,
                                           coordinate: tile.coordinate(anchor.x, anchor.y, extent: 1)))
            }
        }
        return names
    }

    func satelliteSymbols(in parent: RailTile, target: RailTile, datum: MapAlignment,
                          prefersChinese: Bool, geography: SatelliteGeography? = nil) -> [SatelliteNameTile.Symbol] {
        var result: [SatelliteNameTile.Symbol] = []
        for layer in Self.names {
            let road = layer == "transportation_name" || layer.hasPrefix("street_label")
            let place = layer.contains("place")
            guard target.z >= (place ? 0 : road ? 10 : 7) else { continue }
            for f in layers[layer] ?? [] {
                if let geography, let path = f.paths.first, !path.isEmpty,
                   !geography.accepts(path[path.count/2],parent:parent,category:f.kind,zoom:target.z-1) { continue }
                let smallRoad = ["minor", "service", "track", "path", "residential"].contains(f.kind)
                if road && smallRoad && target.z < 14 { continue }
                let text = prefersChinese ? f.label : f.localPlaceName ?? f.label
                if let symbol = SatelliteNameTile.symbol(text: text, paths: f.paths, parent: parent, target: target,
                    datum: datum, road: road, size: place ? (["country","state","city"].contains(f.kind) ? 14 : 12) : 10.5,
                    priority: (place ? 0 : road ? (smallRoad ? 70 : 45) : 35) + min(30, max(0, f.rank))) {
                    result.append(symbol)
                }
            }
        }
        return result
    }

    public func png(zoom: Int, column: Int, row: Int, dark: Bool, retina: Bool) throws -> Data {
        guard (0...19).contains(zoom), column >= 0, row >= 0,
              column < 1 << zoom, row < 1 << zoom else { throw Self.invalid }
        let subdivisions = 1 << max(0, zoom - 14), side = CGFloat(256 * subdivisions)
        let origin = CGPoint(x: (column % subdivisions) * 256, y: (row % subdivisions) * 256)
        let clip = CGRect(x:(origin.x - 8)/side, y:(origin.y - 8)/side, width:272/side, height:272/side)
        let pixels = retina ? 512 : 256, density = CGFloat(pixels) / 256
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data:nil, width:pixels, height:pixels, bitsPerComponent:8, bytesPerRow:pixels * 4,
                                  space:space, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Self.invalid }
        ctx.translateBy(x:0,y:CGFloat(pixels)); ctx.scaleBy(x:density,y:-density)
        func color(_ light: UInt32, _ night: UInt32) -> CGColor {
            let c = dark ? night : light
            return CGColor(srgbRed:CGFloat(c >> 16)/255, green:CGFloat(c >> 8 & 255)/255, blue:CGFloat(c & 255)/255, alpha:1)
        }
        let land = color(0xf3f3ef,0x20282f), park = color(0xe9eee7,0x27343a), water = color(0xcbdfe6,0x213747)
        let residential = color(0xeaeae7,0x292f35), road = color(0xfafaf7,0x3a444b), casing = color(0xdadddc,0x232a31)
        ctx.setFillColor(land); ctx.fill(CGRect(x:0,y:0,width:256,height:256))
        func position(_ p: CGPoint) -> CGPoint { CGPoint(x:p.x * side - origin.x,y:p.y * side - origin.y) }
        func path(_ f: Shape, close: Bool) -> CGPath {
            let path = CGMutablePath()
            for part in f.paths where !part.isEmpty {
                path.move(to:position(part[0]))
                for p in part.dropFirst() { path.addLine(to:position(p)) }
                if close { path.closeSubpath() }
            }
            return path
        }
        for layer in Self.areas where zoom >= 16 || (layer != "building" && layer != "buildings") {
            for shape in layers[layer] ?? [] where clip.intersects(shape.bounds.insetBy(dx:-0.000001,dy:-0.000001)) {
                let c: CGColor
                switch (layer,shape.kind) {
                case ("ocean",_): c = color(0xd6e5e9,0x182a37)
                case ("water",_),("water_polygons",_): c = water
                case ("building",_),("buildings",_): c = color(0xe2e3df,0x333f46)
                case (_,"forest"),(_,"wood"): c = color(0xe2ebe2,0x2a393e)
                case ("park",_),(_,"grass"),(_,"park"),(_,"scrub"),(_,"wetland"),(_,"grassland"): c = park
                case (_,"farmland"),(_,"orchard"),(_,"meadow"): c = color(0xeeeee6,0x292f33)
                case (_,"commercial"),(_,"industrial"),(_,"retail"): c = color(0xe7e8e7,0x2c3339)
                case ("landuse",_),(_,"residential"): c = residential
                default: c = land
                }
                ctx.setFillColor(c); ctx.addPath(path(shape,close:true)); ctx.drawPath(using:.eoFill)
            }
        }
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for layer in Self.lines {
            for shape in layers[layer] ?? [] where clip.intersects(shape.bounds.insetBy(dx:-0.000001,dy:-0.000001)) {
                let c: CGColor, width: CGFloat
                let z = CGFloat(zoom)
                let kind = shape.kind.replacingOccurrences(of: "_link", with: "")
                let boundary = ["boundaries","boundary"].contains(layer)
                let waterLine = ["waterway","water_lines","ferries"].contains(layer) || kind == "ferry"
                switch (layer,kind) {
                case ("boundaries",_),("boundary",_): c = color(0xb4bbbe,0x49575e); width = zoom < 12 ? 0.55 : 0.75
                case ("waterway",_),("water_lines",_),("ferries",_),(_,"ferry"): c = color(0x9ebdc9,0x3f5b6b); width = max(0.7,(z-4)*0.14)
                case (_,"motorway"),(_,"trunk"): c = color(0xcccfd1,0x4c5a64); width = zoom < 8 ? 0.65 : min(3,1.15+max(0,z-12)*0.25)
                case (_,"primary"): c = color(0xd7d9db,0x43515b); width = zoom < 13 ? 0.85 : min(3,1+(z-12)*0.23)
                case (_,"secondary"),(_,"tertiary"):
                    guard zoom >= 11 else { continue }
                    c = color(0xe1e2e1,0x3c4851); width = zoom < 13 ? 0.55 : min(2.2,0.8+(z-12)*0.16)
                default:
                    guard zoom >= 13 else { continue }
                    c = road; width = max(0.5,min(2,0.55+(z-7)*0.10))
                }
                let line = path(shape,close:false)
                ctx.setLineDash(phase:0,lengths:boundary ? [2,4] : kind == "ferry" ? [3,5] : [])
                if !boundary && !waterLine && zoom >= 13 {
                    ctx.addPath(line); ctx.setStrokeColor(casing); ctx.setLineWidth(width+0.5); ctx.strokePath()
                }
                ctx.addPath(line); ctx.setStrokeColor(c); ctx.setLineWidth(width); ctx.strokePath()
            }
        }
        ctx.setLineDash(phase:0,lengths:[])
        let ink = color(0x58686f,0xa5b5bd), halo = color(0xf3f3ef,0x20282f)
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, zoom >= 12 ? 10 : 11,nil)
        var occupied: [CGRect] = []
        for layer in Self.names {
            guard zoom >= (layer.contains("place") ? 4 : layer.contains("water") ? 10 : 13) else { continue }
            for shape in (layers[layer] ?? []).sorted(by:{ $0.rank < $1.rank })
                where occupied.count < (zoom >= 15 ? 5 : zoom >= 12 ? 3 : 2) {
                if layer.contains("place") {
                    let major = ["country","state","capital","state_capital","city","province","continent"].contains(shape.kind)
                    guard zoom >= (major ? 4 : shape.kind == "town" ? 10 : 13) else { continue }
                } else if !layer.contains("water") && zoom < 16 {
                    guard ["motorway","trunk","primary","secondary","tertiary"].contains(shape.kind) else { continue }
                }
                guard let part = shape.paths.first else { continue }
                let p = position(part[part.count / 2])
                guard (0..<256).contains(p.x), (8..<248).contains(p.y) else { continue }
                let attrs: [NSAttributedString.Key:Any] = [.init(kCTFontAttributeName as String):font,
                    .init(kCTForegroundColorFromContextAttributeName as String):true]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string:shape.label,attributes:attrs))
                let w = CTLineGetTypographicBounds(line,nil,nil,nil)
                let box = CGRect(x:p.x - w/2 - 3, y:p.y - 7, width:w + 6, height:14)
                guard box.minX >= 0, box.maxX <= 256, !occupied.contains(where:{$0.intersects(box)}) else { continue }
                occupied.append(box)
                ctx.saveGState(); ctx.translateBy(x:p.x-w/2,y:p.y+3); ctx.scaleBy(x:1,y:-1)
                ctx.textMatrix = .identity; ctx.textPosition = .zero; ctx.setTextDrawingMode(.fillStroke)
                ctx.setLineWidth(2); ctx.setStrokeColor(halo); ctx.setFillColor(ink); CTLineDraw(line,ctx)
                ctx.textPosition = .zero; ctx.setTextDrawingMode(.fill); CTLineDraw(line,ctx); ctx.restoreGState()
            }
        }
        let data = NSMutableData()
        guard let image = ctx.makeImage(), let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString,1,nil) else { throw Self.invalid }
        CGImageDestinationAddImage(dst,image,nil)
        guard CGImageDestinationFinalize(dst) else { throw Self.invalid }
        return data as Data
    }
}

public struct SatelliteName: Sendable {
    public enum Kind: Int, Sendable {
        case country, region, city, town, district, locality, water, mainRoad, secondaryRoad

        fileprivate init?(layer: String, category: String) {
            switch (layer, category) {
            case ("place", "country"), ("place", "continent"): self = .country
            case ("place", "state"), ("place", "province"): self = .region
            case ("place", "city"): self = .city
            case ("place", "town"): self = .town
            case ("place", "suburb"), ("place", "borough"), ("place", "district"): self = .district
            case ("place", "village"), ("place", "hamlet"), ("place", "quarter"),
                 ("place", "neighbourhood"), ("place", "neighborhood"): self = .locality
            case ("water_name", _): self = .water
            case ("transportation_name", "motorway"), ("transportation_name", "trunk"),
                 ("transportation_name", "primary"): self = .mainRoad
            case ("transportation_name", "secondary"), ("transportation_name", "tertiary"): self = .secondaryRoad
            default: return nil
            }
        }

        public var zooms: ClosedRange<Int> {
            switch self {
            case .country: 0...6
            case .region: 4...9
            case .city: 4...14
            case .town: 8...16
            case .district: 10...22
            case .locality: 12...22
            case .water: 6...22
            case .mainRoad: 15...22
            case .secondaryRoad: 17...22
            }
        }
    }
    public let text: String
    public let kind: Kind
    public let rank: Int
    public let coordinate: Coordinate
}
