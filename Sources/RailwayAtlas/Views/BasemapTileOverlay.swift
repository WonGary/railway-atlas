import Foundation
import MapKit
import RailwayCore

final class BasemapTileOverlay: MKTileOverlay {
    private let provider: BasemapSource
    private let dark: Bool

    init(template: String?, source: BasemapSource, dark: Bool) {
        self.provider = source
        self.dark = dark
        super.init(urlTemplate: template)
        tileSize = CGSize(width:256, height:256)
        maximumZ = 19
        canReplaceMapContent = true
    }

    func rideURL(_ key:RailTile) -> URL? {
        guard provider == .esri else {return nil}
        return url(forTilePath:.init(x:key.x,y:key.y,z:key.z,contentScaleFactor:1))
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping @Sendable (Data?, (any Error)?) -> Void) {
        let street = provider.isVector
        let address = street ? nil : url(forTilePath:path)
        let source = provider.rawValue
        let dark = dark
        Task {
            do {
                let data: Data
                if let address {
                    data = try await BasemapNetwork.shared.image(address)
                } else {
                    let z = min(path.z,14), shift = path.z - z
                    guard (0...19).contains(path.z) else { throw URLError(.badURL) }
                    let parent = try await BasemapNetwork.shared.parent(source:source,z:z,x:path.x >> shift,y:path.y >> shift)
                    data = try parent.png(zoom:path.z,column:path.x,row:path.y,dark:dark,retina:path.contentScaleFactor > 1)
                }
                result(data,nil)
            } catch { result(nil,error) }
        }
    }
}

#if os(iOS) || SATELLITE_LAYER_QA
@MainActor
final class SatelliteBasemapStack {
    private(set) var base: BasemapTileOverlay?
    private(set) var names: SatelliteNameTileOverlay?
    private var key = ""

    func update(_ map: MKMapView, source: BasemapSource, style: BasemapStyle, template: String?,
                customDatum: MapAlignment, dark: Bool, preferredLabels: SatelliteLabelSource = .automatic,
                prefersChinese: Bool = true, labelScale:Double = 1) {
        let layers = SatelliteLayers(source, style, template, customDatum: customDatum)
        let provider: SatelliteLabelSource? = style != .hybrid ? nil : preferredLabels == .automatic
            ? .openFreeMap : preferredLabels
        let datum: MapAlignment? = provider == nil ? nil : layers.labelDatum
            ?? (source == .custom && template == nil ? BasemapSource.apple.defaultAlignment : source.defaultAlignment)
        // Native standard/hybrid road shields must not sit over external imagery.
        switch provider == nil ? layers.nativeType : MKMapType.satellite {
        case .satellite:
            if !(map.preferredConfiguration is MKImageryMapConfiguration) {
                map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
            }
        case .hybrid:
            if !(map.preferredConfiguration is MKHybridMapConfiguration) {
                let config = MKHybridMapConfiguration(elevationStyle: .flat)
                config.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = config
            }
        default:
            if source == .apple {
                if (map.preferredConfiguration as? MKStandardMapConfiguration)?.emphasisStyle != .muted {
                    let quiet = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                    quiet.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = quiet
                }
            } else if map.mapType != .standard { map.mapType = .standard }
        }
        let nextKey = "\(source.rawValue)|\(template ?? "")|\(layers.externalImagery)|\(source.isVector && dark)"
        let changed = key != nextKey
        if changed || names?.datum != datum || names?.provider != provider || names?.prefersChinese != prefersChinese || names?.labelScale != labelScale {
            if let names { map.removeOverlay(names); self.names = nil }
        }
        if changed {
            key = nextKey
            let previous = base
            base = nil
            if source.isVector || template != nil {
                let next = BasemapTileOverlay(template: template, source: source, dark: dark)
                base = next
                map.insertOverlay(next, at: 0, level: layers.externalImagery ? .aboveLabels : .aboveRoads)
            }
            if let previous { map.removeOverlay(previous) }
        }
        if let datum, let provider, names == nil {
            let next = SatelliteNameTileOverlay(datum: datum, provider: provider, prefersChinese: prefersChinese, labelScale:labelScale)
            names = next
            if let base { map.insertOverlay(next, above: base) }
            else { map.insertOverlay(next, at: 0, level: .aboveLabels) }
        }
    }
}

final class SatelliteNameTileOverlay: MKTileOverlay {
    private static let geography: SatelliteGeography? = {
        var url = Bundle.main.url(forResource:"satellite-context",withExtension:"json")
            ?? Bundle.main.url(forResource:"satellite-context",withExtension:"json",subdirectory:"Resources")
        #if SWIFT_PACKAGE
        if url == nil { url = Bundle.module.url(forResource:"satellite-context",withExtension:"json",subdirectory:"Resources") }
        #endif
        guard let url else { return nil }
        return try? SatelliteGeography(Data(contentsOf:url))
    }()
    let datum: MapAlignment
    let provider: SatelliteLabelSource
    let prefersChinese: Bool
    let labelScale: Double
    init(datum: MapAlignment, provider: SatelliteLabelSource, prefersChinese: Bool, labelScale:Double = 1) {
        self.labelScale = labelScale
        self.datum = datum
        self.provider = provider
        self.prefersChinese = prefersChinese
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256)
        maximumZ = 19
        canReplaceMapContent = false
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping @Sendable (Data?, (any Error)?) -> Void) {
        let target = RailTile(z: path.z, x: path.x, y: path.y), scale = path.contentScaleFactor
        let datum = self.datum, source = provider.rawValue, prefersChinese = self.prefersChinese, labelScale = self.labelScale
        Task.detached(priority: .utility) {
            do {
                guard let geography = SatelliteNameTileOverlay.geography else { throw DataError.invalid("卫星地名资料缺失") }
                let keys = SatelliteNameTile.parents(for: target, datum: datum)
                guard !keys.isEmpty else { throw URLError(.badURL) }
                var decoded: [(RailTile, StreetBasemapTile)] = []
                for key in keys where target.z>=6 {
                    if let labels = try? await BasemapNetwork.shared.parent(source: source, z: key.z,
                        x: key.x, y: key.y, namesOnly: true) {
                        decoded.append((key, labels))
                    }
                }
                result(try SatelliteNameTile.png(target: target, datum: datum, parents: decoded, scale: scale,
                                                 prefersChinese: prefersChinese, geography: geography, labelScale:labelScale), nil)
            } catch { result(nil, error) } // A failed label request must never replace the underlying image.
        }
    }
}
#endif

actor BasemapNetwork {
    static let shared = BasemapNetwork()
    private var metadata: Task<String, Error>?
    private var metadataTime = Date.distantPast
    private var pending: [String:Task<StreetBasemapTile,Error>] = [:]
    private var tiles: [String:StreetBasemapTile] = [:]
    private var recent: [String] = []
    private var points = 0

    private var images = [URL:Task<Data,Error>]()
    private var denied = [String:Date]()
    private let imagerySession:URLSession = {
        let config=URLSessionConfiguration.default
        config.urlCache=URLCache(memoryCapacity:48*1024*1024,diskCapacity:0)
        return URLSession(configuration:config)
    }()
    // Reserve the rest of the session for visible tiles. Cancelling a turn must
    // not cancel an image already shared with a visible MKTileOverlay request.
    private var warmingImages=0, warmingLabels=0
    func prefetchImage(_ url:URL) async throws -> Data? {
        try Task.checkCancellation()
        guard warmingImages<2 else {return nil}
        warmingImages+=1
        defer {warmingImages-=1}
        return try await image(url)
    }
    func prefetchLabels(source:String,key:RailTile) async throws {
        try Task.checkCancellation()
        guard warmingLabels<1 else {return}
        warmingLabels+=1
        defer {warmingLabels-=1}
        _ = try await parent(source:source,z:key.z,x:key.x,y:key.y,namesOnly:true)
    }
    func image(_ url:URL) async throws -> Data {
        let host=url.host ?? ""
        if let task=images[url] {return try await task.value}
        if let until=denied[host],until>Date() {
            if let hit=imagerySession.configuration.urlCache?.cachedResponse(for:URLRequest(url:url)) {return hit.data}
            throw URLError(.noPermissionsToReadFile)
        }
        let task=Task<Data,Error> {
            var request=URLRequest(url:url,timeoutInterval:15)
            request.setValue("RailwayAtlas/1.1.4 (https://github.com/WonGary/railway-atlas)",forHTTPHeaderField:"User-Agent")
            let (data,response)=try await imagerySession.data(for:request)
            guard let http=response as? HTTPURLResponse else {throw URLError(.badServerResponse)}
            if http.statusCode==403 || http.statusCode==429 {
                denied[host]=Date().addingTimeInterval(max(900,Double(http.value(forHTTPHeaderField:"Retry-After") ?? "") ?? 0))
            }
            guard http.statusCode==200,!data.isEmpty,data.count<=VectorTileDecoder.maxBytes else {throw URLError(.badServerResponse)}
            return data
        }
        images[url]=task
        defer {images[url]=nil}
        return try await task.value
    }

    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url:url, timeoutInterval:15)
        request.setValue("RailwayAtlas/0.8 (github.com/WonGary/railway-atlas)", forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !data.isEmpty, data.count <= VectorTileDecoder.maxBytes else { throw URLError(.badServerResponse) }
        return data
    }

    private func template(_ source: String) async throws -> String {
        if source == "versaTiles" { return "https://tiles.versatiles.org/tiles/osm-vector/{z}/{x}/{y}" }
        if let metadata, Date().timeIntervalSince(metadataTime) < 3600 { return try await metadata.value }
        let task = Task {
            struct Catalog: Decodable { let tiles:[String] }
            let data = try await Self.fetch(URL(string:"https://tiles.openfreemap.org/planet")!)
            let catalog = try JSONDecoder().decode(Catalog.self,from:data)
            guard let path = catalog.tiles.first, path.hasPrefix("https://tiles.openfreemap.org/"),
                  AtlasConfiguration.validStreetTemplate(path) else { throw URLError(.cannotParseResponse) }
            return path
        }
        metadata = task
        metadataTime = Date()
        do { return try await task.value } catch { metadata = nil; throw error }
    }

    func parent(source: String, z: Int, x: Int, y: Int, namesOnly: Bool = false) async throws -> StreetBasemapTile {
        let key = "\(source)/\(z)/\(x)/\(y)/\(namesOnly)"
        if let tile = tiles[key] { recent.removeAll { $0 == key }; recent.append(key); return tile }
        if let work = pending[key] { return try await work.value }
        let work = Task {
            let template = try await template(source)
            let path = template.replacingOccurrences(of:"{x}",with:String(x))
                .replacingOccurrences(of:"{y}",with:String(y)).replacingOccurrences(of:"{z}",with:String(z))
            guard let url = URL(string:path) else { throw URLError(.badURL) }
            let data = try await Self.fetch(url)
            return try await Task.detached(priority:.utility) { try StreetBasemapTile(data, satelliteNamesOnly: namesOnly) }.value
        }
        pending[key] = work
        defer { pending[key] = nil }
        let tile = try await work.value
        tiles[key] = tile; recent.append(key); points += tile.pointCount
        while recent.count > 16 || points > 900_000 {
            let old = recent.removeFirst()
            points -= tiles.removeValue(forKey:old)?.pointCount ?? 0
        }
        return tile
    }
}
