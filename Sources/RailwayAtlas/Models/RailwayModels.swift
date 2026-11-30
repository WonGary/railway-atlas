import MapKit
import RailwayCore
import SwiftUI
import UniformTypeIdentifiers

enum MapMode: String, CaseIterable, Identifiable {
    case apple, cached, offline
    var id: String { rawValue }
    var title: String {
        switch self {
        case .apple: "全国在线"
        case .cached: "仅使用缓存"
        case .offline: "本地地图包"
        }
    }
    var icon: String { self == .apple ? "globe.asia.australia" : "internaldrive" }
}

struct RailwaySelection: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let tags: [String: String]
    let coordinate: Coordinate
    var isStation: Bool { ["station", "halt", "tram_stop"].contains(tags["railway"] ?? "") }
    var osmReference: String? {
        if let value = tags["atlas:osm"] { return value }
        let parts = id.split(separator: "/")
        return parts.count == 2 && ["way", "node", "relation"].contains(parts[0]) ? id : nil
    }
}

extension RailCategory {
    var tint: Color { color.tint }
    var icon: String {
        switch self {
        case .speed350, .speed300, .speed250, .speed200, .speed160, .below160: "tram.fill"
        case .unknown: "questionmark.circle"
        case .urban: "tram"
        case .freight: "shippingbox"
        case .branch, .service: "arrow.triangle.branch"
        case .construction: "hammer"
        case .disused, .abandoned: "clock"
        }
    }
}

extension RailColor {
    var tint: Color { Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1) }
}

struct RailRenderGroup {
    let appearance: RailAppearance
    let lines: [RailLine]
    let path: CGPath
    let geometryToken: UUID
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var mapPoint: MKMapPoint { MKMapPoint(location) }
}

extension MKCoordinateRegion {
    var usableForRailMap: Bool {
        CLLocationCoordinate2DIsValid(center) && span.latitudeDelta.isFinite && span.longitudeDelta.isFinite
            && span.latitudeDelta > 0 && span.latitudeDelta <= 180
            && span.longitudeDelta > 0 && span.longitudeDelta <= 360
    }

    /// Both native maps are north-up with pitch disabled. Use the rectangle
    /// on screen, even while MapKit's geographic `region` is stale or invalid.
    static func railViewport(in rect: MKMapRect) -> Self? {
        let world = MKMapRect.world
        guard !rect.isNull, rect.width.isFinite, rect.width > 0,
              rect.height.isFinite, rect.height > 0, rect.midX.isFinite,
              rect.minY.isFinite, rect.maxY.isFinite else { return nil }
        let top = max(world.minY, rect.minY), bottom = min(world.maxY, rect.maxY)
        guard bottom > top else { return nil }
        let x = rect.midX.truncatingRemainder(dividingBy: world.width)
        let centerX = x < 0 ? x + world.width : x
        let north = MKMapPoint(x: centerX, y: top).coordinate.latitude
        let south = MKMapPoint(x: centerX, y: bottom).coordinate.latitude
        let center = MKMapPoint(x: centerX, y: min(bottom, max(top, rect.midY))).coordinate
        let region = Self(center: center, span: .init(latitudeDelta: north - south,
            longitudeDelta: min(rect.width / world.width, 1) * 360))
        return region.usableForRailMap ? region : nil
    }
}

extension MKMapView {
    @MainActor var railViewport: MKCoordinateRegion? {
        guard bounds.width.isFinite, bounds.width > 0, bounds.height.isFinite, bounds.height > 0 else { return nil }
        if let projected = MKCoordinateRegion.railViewport(in: visibleMapRect) { return projected }
        let converted = convert(bounds, toRegionFrom: self)
        if converted.usableForRailMap { return converted }
        let reported = region
        return reported.usableForRailMap ? reported : nil
    }
}

extension MapBounds {
    var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: center.location,
            span: MKCoordinateSpan(latitudeDelta: north - south, longitudeDelta: east - west)
        )
    }

    init(region: MKCoordinateRegion) {
        self.init(
            south: max(-84.9, region.center.latitude - region.span.latitudeDelta / 2),
            west: max(-180, region.center.longitude - region.span.longitudeDelta / 2),
            north: min(84.9, region.center.latitude + region.span.latitudeDelta / 2),
            east: min(180, region.center.longitude + region.span.longitudeDelta / 2)
        )
    }
}

struct RailwayFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .data] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct RailwayCacheFile: FileDocument {
    static var readableContentTypes: [UTType] { [.railwayCache, .data] }
    var file: URL?
    var data: Data?
    init(file: URL) { self.file = file }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        if let file { return try FileWrapper(url: file, options: []) }
        return FileWrapper(regularFileWithContents: data ?? Data())
    }
}

extension UTType {
    static let railwayCache = UTType(exportedAs: "app.railwayatlas.cache", conformingTo: .database)
}
