import Foundation

public struct Coordinate: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-85...85).contains(latitude) && (-180...180).contains(longitude)
    }
}

public struct RailRouteProfileInterval: Identifiable, Equatable, Sendable {
    public let wayReference: String
    public let component: Int
    public let startKilometres: Double
    public let endKilometres: Double
    public let tags: [String: String]
    public var id: String {
        "\(wayReference)/\(component)/\(Int((startKilometres * 1000).rounded()))/\(Int((endKilometres * 1000).rounded()))"
    }
}

public struct RailRouteProfile: Equatable, Sendable {
    public let relationID: String
    public let label: String
    /// Each API geometry component remains independent so branches are not
    /// presented as one ordered train path.
    public let parts: [[Coordinate]]
    public let partLengthsKilometres: [Double]
    public let lengthKilometres: Double
    public let fetchedAt: Date
    public var sourceURL: String { "https://openrailwaymap.app/api/route/\(relationID.replacingOccurrences(of: "relation/", with: ""))" }

    public static func decode(_ data: Data, relationID: String, fetchedAt: Date = .now) throws -> Self {
        let rawID = relationID.hasPrefix("relation/") ? String(relationID.dropFirst(9)) : ""
        guard Int64(rawID).map({ $0 > 0 }) == true, rawID.allSatisfy({ $0 >= "0" && $0 <= "9" }), data.count <= 20_000_000,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["type"] as? String == "Feature",
              let geometry = root["geometry"] as? [String: Any],
              let kind = geometry["type"] as? String,
              let coordinates = geometry["coordinates"] as? [Any] else {
            throw DataError.invalid("线路 API 返回了无法识别的几何")
        }
        guard let apiID = root["id"] as? NSNumber, CFGetTypeID(apiID) != CFBooleanGetTypeID(), apiID.stringValue == rawID else {
            throw DataError.invalid("线路 API 返回了另一条关系")
        }
        func point(_ value: Any) -> Coordinate? {
            guard let pair = value as? [Any], pair.count >= 2,
                  let lon = pair[0] as? NSNumber, let lat = pair[1] as? NSNumber,
                  CFGetTypeID(lon) != CFBooleanGetTypeID(), CFGetTypeID(lat) != CFBooleanGetTypeID(),
                  lon.doubleValue.isFinite, lat.doubleValue.isFinite,
                  abs(lon.doubleValue) <= 180, abs(lat.doubleValue) <= 85 else { return nil }
            return Coordinate(lat.doubleValue, lon.doubleValue)
        }
        let rawParts: [[Any]]
        switch kind {
        case "LineString": rawParts = [coordinates]
        case "MultiLineString":
            rawParts = try coordinates.map { value in
                guard let part = value as? [Any] else { throw DataError.invalid("线路几何分支格式无效") }
                return part
            }
        default: throw DataError.invalid("线路几何类型暂不支持：\(kind)")
        }
        guard !rawParts.isEmpty, rawParts.count <= 128 else {
            throw DataError.invalid("线路几何分支数量无效")
        }
        let parts = try rawParts.map { raw -> [Coordinate] in
            guard raw.count >= 2 else { throw DataError.invalid("线路几何分支点数不足") }
            let decoded = raw.compactMap(point)
            guard decoded.count == raw.count else { throw DataError.invalid("线路几何含无效坐标") }
            return decoded
        }
        let vertices = parts.reduce(0) { $0 + $1.count }
        guard vertices <= 200_000 else {
            throw DataError.invalid("线路几何点数超出上限")
        }
        func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
            let r = Double.pi / 180
            let lat1 = a.latitude * r, lat2 = b.latitude * r
            let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude) * r
            let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
            return 6_371_008.8 * 2 * atan2(sqrt(h), sqrt(max(0, 1 - h)))
        }
        let lengths = parts.map { part in
            zip(part, part.dropFirst()).reduce(0.0) { $0 + metres($1.0, $1.1) } / 1000
        }
        let properties = root["properties"] as? [String: Any] ?? [:]
        let label = properties["label"] as? String ?? "铁路关系 \(relationID)"
        return Self(relationID: "relation/\(rawID)", label: label, parts: parts,
                    partLengthsKilometres: lengths, lengthKilometres: lengths.reduce(0, +), fetchedAt: fetchedAt)
    }

    /// Maps only exact relation-member way features onto API geometry. Ambiguous
    /// branches and nearby non-member lines stay out of the profile.
    public func intervals(for lines: [RailLine], toleranceMetres: Double = 12) -> [RailRouteProfileInterval] {
        guard toleranceMetres.isFinite, toleranceMetres > 0,
              parts.reduce(0, { $0 + $1.count }) <= 4_000 else { return [] }
        func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
            let radians = Double.pi / 180
            let lat1 = a.latitude * radians, lat2 = b.latitude * radians
            let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude) * radians
            let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
            return 6_371_008.8 * 2 * atan2(sqrt(h), sqrt(max(0, 1 - h)))
        }
        func sample(_ path: [Coordinate]) -> [Coordinate] {
            guard path.count >= 2 else { return path }
            let distances = zip(path, path.dropFirst()).map { metres($0.0, $0.1) }
            let total = distances.reduce(0, +)
            guard total.isFinite, total > 0 else { return [path[0], path[path.count - 1]] }
            let count = min(64, max(2, Int(ceil(total / 50)) + 1))
            guard total / Double(count - 1) <= 250 else { return [] }
            var samples = [Coordinate]()
            samples.reserveCapacity(count)
            for index in 0..<count {
                let target = total * Double(index) / Double(count - 1)
                var cursor = 0.0
                for segment in distances.indices {
                    let length = distances[segment]
                    if target <= cursor + length || segment == distances.count - 1 {
                        let fraction = length > 0 ? min(1, max(0, (target - cursor) / length)) : 0
                        let a = path[segment], b = path[segment + 1]
                        samples.append(Coordinate(a.latitude + (b.latitude - a.latitude) * fraction,
                                                   a.longitude + (b.longitude - a.longitude) * fraction))
                        break
                    }
                    cursor += length
                }
            }
            return samples
        }
        let indexedLengths = parts.map { part in zip(part, part.dropFirst()).map { metres($0.0, $0.1) } }
        struct Projection { let kilometre: Double; let distance: Double; let ambiguous: Bool }
        func project(_ point: Coordinate, onto path: [Coordinate], lengths: [Double]) -> Projection? {
            guard path.count >= 2, lengths.count == path.count - 1 else { return nil }
            let xScale = 111_195.0 * cos(point.latitude * .pi / 180)
            let yScale = 111_195.0
            var cumulative = 0.0
            var bestDistance = Double.infinity, bestKilometre = 0.0
            var alternateDistance = Double.infinity, alternateKilometre = 0.0
            for index in 1..<path.count {
                let a = path[index - 1], b = path[index]
                let ax = (a.longitude - point.longitude) * xScale
                let ay = (a.latitude - point.latitude) * yScale
                let bx = (b.longitude - point.longitude) * xScale
                let by = (b.latitude - point.latitude) * yScale
                let dx = bx - ax, dy = by - ay
                let denominator = dx * dx + dy * dy
                let fraction = denominator > 0 ? min(1, max(0, -(ax * dx + ay * dy) / denominator)) : 0
                let distance = hypot(ax + fraction * dx, ay + fraction * dy)
                let segmentLength = lengths[index - 1]
                let kilometre = cumulative + segmentLength * fraction / 1000
                if distance < bestDistance {
                    if bestDistance.isFinite && abs(kilometre - bestKilometre) > 0.15 {
                        alternateDistance = bestDistance; alternateKilometre = bestKilometre
                    }
                    bestDistance = distance; bestKilometre = kilometre
                } else if abs(kilometre - bestKilometre) > 0.15 && distance < alternateDistance {
                    alternateDistance = distance; alternateKilometre = kilometre
                }
                cumulative += segmentLength / 1000
            }
            guard bestDistance.isFinite else { return nil }
            let ambiguous = alternateDistance.isFinite && alternateDistance - bestDistance <= 15
                && abs(alternateKilometre - bestKilometre) > 0.15
            return Projection(kilometre: bestKilometre, distance: bestDistance, ambiguous: ambiguous)
        }
        var results = [RailRouteProfileInterval](), seen = Set<String>()
        var examined = 0
        for line in lines where line.coordinates.count >= 2 {
            guard line.coordinates.allSatisfy(\.isValid) else { continue }
            let matches: Bool
            if line.tags["line_routes"]?.isEmpty == false {
                matches = RailRouteProfileRelations.decode(tags: line.tags).contains { $0.id == relationID }
            } else {
                matches = line.tags["atlas:routeMatch"] == nil && (line.routes ?? []).contains { $0.id == relationID }
            }
            guard matches else { continue }
            examined += 1
            if examined > 64 { break }
            let samples = sample(line.coordinates)
            guard samples.count >= 2 else { continue }
            var candidates = [(component: Int, projections: [Projection])] ()
            for (component, path) in parts.enumerated() {
                let projections = samples.compactMap { project($0, onto: path, lengths: indexedLengths[component]) }
                guard projections.count == samples.count,
                      projections.allSatisfy({ $0.distance <= toleranceMetres && !$0.ambiguous }) else { continue }
                let deltas = zip(projections, projections.dropFirst()).map { $1.kilometre - $0.kilometre }
                let forward = deltas.allSatisfy { $0 >= -0.02 }
                let backward = deltas.allSatisfy { $0 <= 0.02 }
                guard forward || backward else { continue }
                let start = projections.map(\.kilometre).min() ?? 0
                let end = projections.map(\.kilometre).max() ?? 0
                let measured = zip(line.coordinates,line.coordinates.dropFirst()).reduce(0.0) { $0 + metres($1.0,$1.1) } / 1000
                guard end - start >= 0.005, abs(end-start-measured) <= max(0.01, measured * 0.05) else { continue }
                candidates.append((component, projections))
            }
            guard candidates.count == 1, let candidate = candidates.first else { continue }
            let chainages = candidate.projections.map(\.kilometre)
            let start = chainages.min() ?? 0, end = chainages.max() ?? 0
            let way = line.tags["atlas:osm"] ?? line.id
            let value = RailRouteProfileInterval(wayReference: way, component: candidate.component,
                                                 startKilometres: start, endKilometres: end, tags: line.tags)
            if seen.insert(value.id).inserted { results.append(value) }
        }
        return results.sorted {
            $0.component == $1.component ? $0.startKilometres < $1.startKilometres : $0.component < $1.component
        }
    }

}


public enum RailRouteProfileRelations {
    /// Route IDs are kept for inspection even when route type/service is not
    /// sufficient to classify a way as passenger urban transit.
    public static func decode(tags: [String: String]) -> [RailRoute] {
        guard let raw = tags["line_routes"], !raw.isEmpty else { return [] }
        var rows = [[String: Any]]()
        if let data = raw.data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rows = decoded
        }
        if rows.isEmpty {
            let compact = raw
                .replacingOccurrences(of: "\\x1E", with: "\u{001E}")
                .replacingOccurrences(of: "\\x1D", with: "\u{001D}")
                .replacingOccurrences(of: "\\x1F", with: "\u{001F}")
            let records = compact.split(whereSeparator: { $0 == "\u{001D}" || $0 == "\u{001F}" || $0 == "\n" })
            for record in records {
                let fields = record.split(separator: "\u{001E}", omittingEmptySubsequences: false)
                guard fields.count >= 3 else { continue }
                for index in stride(from: 0, to: fields.count - 2, by: 3) {
                    rows.append(["route_id": String(fields[index]), "color": String(fields[index + 1]),
                                 "label": String(fields[index + 2])])
                }
            }
        }
        var seen = Set<String>()
        return rows.prefix(32).compactMap { row in
            guard let rawID = row["route_id"].map({ String(describing: $0) }),
                  !rawID.isEmpty, rawID.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  seen.insert(rawID).inserted else { return nil }
            var routeTags = row.compactMapValues { $0 as? String }
            routeTags["colour"] = (row["colour"] ?? row["color"]) as? String
            routeTags["route"] = row["route"] as? String
                ?? (RailCategory.urbanTypes.contains(tags["railway"] ?? "") ? tags["railway"] : "train")
            routeTags["atlas:routeSource"] = "OpenRailwayMap line_routes"
            return RailRoute(id: "relation/\(rawID)",
                             name: row["label"] as? String ?? row["name"] as? String ?? routeTags["ref"] ?? "铁路关系 \(rawID)",
                             tags: routeTags)
        }
    }
}

public struct MapBounds: Codable, Equatable, Sendable {
    public var south: Double
    public var west: Double
    public var north: Double
    public var east: Double

    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = south
        self.west = west
        self.north = north
        self.east = east
    }

    public static let shanghai = MapBounds(south: 31.14, west: 121.25, north: 31.34, east: 121.55)

    public var isValid: Bool {
        Coordinate(south, west).isValid && Coordinate(north, east).isValid
            && south < north && west < east
    }

    public var canDownload: Bool {
        isValid && north - south <= 0.5 && east - west <= 0.5
    }

    public var center: Coordinate { Coordinate((south + north) / 2, (west + east) / 2) }

    public var overpassValue: String { "\(south),\(west),\(north),\(east)" }
}

public struct RailLine: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var coordinates: [Coordinate]
    public var tags: [String: String]
    public var routes: [RailRoute]?
    public init(id: String, name: String, coordinates: [Coordinate], tags: [String:String], routes: [RailRoute]? = nil) {
        self.id=id; self.name=name; self.coordinates=coordinates; self.tags=tags; self.routes=routes
    }
    public var category: RailCategory {
        .classify(tags, hasUrbanRoute: (routes ?? []).contains { RailCategory.urbanTypes.contains($0.tags["route"] ?? "") })
    }
    public var isUrbanTransit: Bool { RailUrbanService.line(tags, routes: routes ?? []) }
}

public struct RailStation: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var coordinate: Coordinate
    public var tags: [String: String]
    public var routes: [RailRoute]? = nil
    public init(id: String, name: String, coordinate: Coordinate, tags: [String: String], routes: [RailRoute]? = nil) {
        self.id = id; self.name = name; self.coordinate = coordinate; self.tags = tags; self.routes = routes
    }
}

public struct RailwayDataset: Codable, Sendable {
    public var schemaVersion: Int = 1
    public var attribution: String? = "© OpenStreetMap contributors"
    public var licenseURL: String? = "https://opendatacommons.org/licenses/odbl/1-0/"
    public var name: String
    public var downloadedAt: Date
    public var osmTimestamp: String?
    public var sourceURL: String
    public var bounds: MapBounds
    public var lines: [RailLine]
    public var stations: [RailStation]

    public func validate() throws {
        guard schemaVersion == 1 else { throw DataError.invalid("不支持此数据包版本") }
        guard bounds.isValid else { throw DataError.invalid("数据包的区域范围无效") }
        guard lines.count <= 20_000, stations.count <= 8_000,
              lines.reduce(0, { $0 + $1.coordinates.count }) <= 600_000 else {
            throw DataError.invalid("区域过大，请导入较小的铁路数据包")
        }
        guard !lines.isEmpty || !stations.isEmpty else { throw DataError.invalid("此区域没有铁路数据") }
        let ids = lines.map(\.id) + stations.map(\.id)
        guard Set(ids).count == ids.count else { throw DataError.invalid("数据中存在重复的 OSM 标识") }
        guard ids.allSatisfy({ id in
            let pieces = id.split(separator: "/")
            return pieces.count == 2 && ["node", "way", "relation"].contains(String(pieces[0]))
                && UInt64(pieces[1]) != nil
        }) else { throw DataError.invalid("OSM 标识应为 node、way 或 relation 加数字编号") }
        guard lines.allSatisfy({ $0.coordinates.count >= 2 && $0.coordinates.allSatisfy(\.isValid) }),
              stations.allSatisfy({ $0.coordinate.isValid }) else {
            throw DataError.invalid("数据中存在无效坐标")
        }
        for line in lines {
            let routes = line.routes ?? []
            guard routes.count <= 32, Set(routes.map(\.id)).count == routes.count,
                  routes.allSatisfy({ route in
                      [route.id, route.colourSourceID ?? route.id].allSatisfy {
                          let parts = $0.split(separator: "/")
                          return parts.count == 2 && parts[0] == "relation" && UInt64(parts[1]) != nil
                      } && RailUrbanService.supportsRoute(route.tags)
                  }) else { throw DataError.invalid("线路关系的编号、类型或数量无效") }
        }
    }
}

public enum DataError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let message): message }
    }
}

public enum RailwayCodec {
    public static let maxBytes = 32 * 1024 * 1024

    public static func encode(_ dataset: RailwayDataset) throws -> Data {
        try dataset.validate()
        var dataset = dataset
        dataset.attribution = "© OpenStreetMap contributors"
        dataset.licenseURL = "https://opendatacommons.org/licenses/odbl/1-0/"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(dataset)
        guard data.count <= maxBytes else { throw DataError.invalid("数据包不能超过 32 MB") }
        return data
    }

    public static func decode(_ data: Data) throws -> RailwayDataset {
        guard data.count <= maxBytes else { throw DataError.invalid("数据包不能超过 32 MB") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let dataset = try decoder.decode(RailwayDataset.self, from: data)
        try dataset.validate()
        return dataset
    }

    public static func decodeOverpass(
        _ data: Data, bounds: MapBounds, name: String, sourceURL: String
    ) throws -> RailwayDataset {
        guard data.count <= maxBytes else { throw DataError.invalid("响应过大，请缩小下载范围") }
        let document = try JSONDecoder().decode(OSMDocument.self, from: data)
        if let remark = document.remark, !remark.isEmpty {
            // Overpass may return HTTP 200 with a timeout and partial results.
            throw DataError.invalid("数据服务未完成查询，请稍后重试或缩小区域")
        }
        var lines: [RailLine] = []
        var stations: [RailStation] = []
        let memberships = routeMemberships(in: document)
        for element in document.elements {
            let tags = element.tags ?? [:]
            let railway = tags["railway"] ?? ""
            if element.type == "way", RailCategory.isTrack(tags) {
                let coordinates = (element.geometry ?? []).compactMap { point -> Coordinate? in
                    guard let lat = point.lat, let lon = point.lon else { return nil }
                    return Coordinate(lat, lon)
                }
                // Do not silently connect across missing geometry.
                guard coordinates.count >= 2, coordinates.count == element.geometry?.count else { continue }
                let routes = memberships["way/\(element.id)"] ?? []
                lines.append(RailLine(
                    id: "way/\(element.id)",
                    name: tags["name:zh"] ?? tags["name"] ?? tags["ref"]
                        ?? routes.first?.name ?? RailCategory.classify(tags).title,
                    coordinates: coordinates,
                    tags: tags, routes: routes.isEmpty ? nil : routes
                ))
            } else if ["station", "halt"].contains(railway) {
                guard let lat = element.lat ?? element.center?.lat,
                      let lon = element.lon ?? element.center?.lon else { continue }
                stations.append(RailStation(
                    id: "\(element.type)/\(element.id)",
                    name: tags["name:zh"] ?? tags["name"] ?? "未命名车站",
                    coordinate: Coordinate(lat, lon), tags: tags,
                    routes: memberships["\(element.type)/\(element.id)"]
                ))
            }
        }
        let dataset = RailwayDataset(
            name: name, downloadedAt: .now, osmTimestamp: document.osm3s?.timestamp_osm_base,
            sourceURL: sourceURL, bounds: bounds, lines: lines, stations: stations
        )
        try dataset.validate()
        return dataset
    }

    /// Adds relation metadata to an existing package without replacing its track geometry.
    public static func enrichRoutes(_ data: Data, in dataset: RailwayDataset) throws -> RailwayDataset {
        guard data.count <= maxBytes else { throw DataError.invalid("线路关系响应过大") }
        let document = try JSONDecoder().decode(OSMDocument.self, from: data)
        guard document.remark?.isEmpty != false else { throw DataError.invalid("线路关系查询未完成") }
        let memberships = routeMemberships(in: document)
        var result = dataset
        for index in result.lines.indices {
            guard result.lines[index].id.hasPrefix("way/"),
                  let routes = memberships[result.lines[index].id] else { continue }
            result.lines[index].routes = routes
            if result.lines[index].tags["name"] == nil, result.lines[index].tags["name:zh"] == nil,
               result.lines[index].tags["ref"] == nil, let route = routes.first {
                result.lines[index].name = route.name
            }
        }
        for index in result.stations.indices {
            if let routes = memberships[result.stations[index].id] { result.stations[index].routes = routes }
        }
        try result.validate()
        return result
    }

    private static func routeMemberships(in document: OSMDocument) -> [String: [RailRoute]] {
        var masters: [Int64: OSMElement] = [:]
        for master in document.elements where master.type == "relation" && master.tags?["type"] == "route_master" {
            for member in master.members ?? [] where member.type == "relation" {
                // Prefer the lowest relation ID deterministically if the source contains multiple masters.
                if masters[member.ref] == nil || master.id < masters[member.ref]!.id { masters[member.ref] = master }
            }
        }
        var membership: [String: [RailRoute]] = [:]
        for element in document.elements.sorted(by: { $0.id < $1.id })
            where element.type == "relation" && element.tags?["type"] == "route" {
            var tags = element.tags ?? [:]
            var colorSource = "relation/\(element.id)"
            if let master = masters[element.id] {
                for key in ["ref", "network", "network:en", "operator"] + RailUrbanService.evidenceKeys
                    where tags[key] == nil { tags[key] = master.tags?[key] }
                if (tags["colour"] ?? tags["color"]).flatMap(RailColor.init) == nil,
                   let color = master.tags?["colour"] ?? master.tags?["color"], RailColor(color) != nil {
                    tags["colour"] = color
                    colorSource = "relation/\(master.id)"
                }
            }
            guard RailUrbanService.supportsRoute(tags) else { continue }
            let route = RailRoute(
                id: "relation/\(element.id)",
                name: tags["name:zh"] ?? tags["name"] ?? tags["ref"] ?? "未命名城市轨道",
                tags: tags, colourSourceID: colorSource
            )
            for member in element.members ?? [] where
                (member.type == "way" && ["", "forward", "backward", "route", "inactive"].contains(member.role ?? ""))
                || (member.role ?? "").hasPrefix("stop") {
                let key = "\(member.type)/\(member.ref)"
                if membership[key]?.contains(where: { $0.id == route.id }) != true {
                    membership[key, default: []].append(route)
                }
            }
        }
        return membership
    }
}

private struct OSMDocument: Decodable {
    var elements: [OSMElement]
    var remark: String?
    var osm3s: OSMMeta?
}

private struct OSMMeta: Decodable { var timestamp_osm_base: String? }
private struct OSMPoint: Decodable { var lat: Double?; var lon: Double? }
private struct OSMElement: Decodable {
    var type: String
    var id: Int64
    var lat: Double?
    var lon: Double?
    var tags: [String: String]?
    var geometry: [OSMPoint]?
    var center: OSMPoint?
    var members: [OSMMember]?
}
private struct OSMMember: Decodable { var type: String; var ref: Int64; var role: String? }

public enum RailwaySearch {
    public static func normalized(_ text: String) -> String {
        (text.applyingTransform(.toLatin, reverse: false) ?? text)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .filter { !$0.isWhitespace }
    }
}
