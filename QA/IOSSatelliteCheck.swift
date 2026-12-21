import AppKit
import ImageIO
import MapKit
import RailwayCore

// Mac MapKit harness for the iOS tile stack. No user defaults or live rail data.
// Optional args: Chinese and Russian z13 vector tile fixtures, output directory.
@main @MainActor struct IOSSatelliteCheck {
    static func main() throws {
        _ = NSApplication.shared
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        map.setRegion(MKCoordinateRegion(center: .init(latitude: 49.62, longitude: 117.37),
                                         span: .init(latitudeDelta: 0.06, longitudeDelta: 0.10)), animated: false)
        let stack = SatelliteBasemapStack()
        var checked = 0
        func expect(_ ok: Bool, _ message: String) throws {
            guard ok else { throw DataError.invalid(message) }; checked += 1
        }
        let track = MKPolyline(coordinates: [CLLocationCoordinate2D(latitude: 49.58, longitude: 117.44),
                                             CLLocationCoordinate2D(latitude: 49.65, longitude: 117.32)], count: 2)
        map.addOverlay(track, level: .aboveLabels)
        let station = MKPointAnnotation()
        station.title = "满洲里"; station.coordinate = .init(latitude: 49.58, longitude: 117.44)
        map.addAnnotation(station)
        let saved = "https://tiles.example.org/{z}/{x}/{y}.jpg"
        func set(_ source: BasemapSource, _ style: BasemapStyle, _ value: String = "", _ datum: MapAlignment = .wgs84) {
            stack.update(map, source: source, style: style,
                         template: source.template(for: style, customStandard: "", customSatellite: value),
                         customDatum: datum, dark: false)
        }
        func order() -> [ObjectIdentifier] { map.overlays(in: .aboveLabels).map(ObjectIdentifier.init) }
        try expect(BasemapSource.satelliteChoices.contains(.esri) && !BasemapSource.standardChoices.contains(.esri), "Esri picker")
        try expect(BasemapSource.esri.template(for: .standard, customStandard: "", customSatellite: "") == nil, "no street Esri")
        set(.esri, .satellite)
        let image = try require(stack.base)
        let path = MKTileOverlayPath(x: 6767, y: 2792, z: 13, contentScaleFactor: 2)
        try expect(image.url(forTilePath: path).absoluteString.hasSuffix("/tile/13/2792/6767"), "Esri y/x")
        try expect(map.preferredConfiguration is MKImageryMapConfiguration && stack.names == nil, "bare satellite")
        try expect(order() == [ObjectIdentifier(image),ObjectIdentifier(track)], "image below rail")
        for _ in 0..<3 {
            set(.esri, .hybrid, "", .mainlandGCJ)
            let names = try require(stack.names)
            try expect(stack.base === image && names.datum == .wgs84 && !names.canReplaceMapContent, "same image, WGS84 transparent names")
            try expect(order() == [ObjectIdentifier(image), ObjectIdentifier(names), ObjectIdentifier(track)], "labels below rail")
            try expect(map.preferredConfiguration is MKImageryMapConfiguration, "no Apple hybrid leak")
            set(.esri, .satellite)
            try expect(stack.base === image && stack.names == nil && order().count == 2, "remove only labels")
        }
        try expect(map.annotations.contains(where: { $0 === station }), "station annotation retained")
        set(.custom, .hybrid, saved, .mainlandOnlyGCJ)
        try expect(stack.names?.datum == .mainlandOnlyGCJ && stack.base?.url(forTilePath:path).host == "tiles.example.org", "custom datum and URL")
        set(.custom, .hybrid, BasemapSource.esriImagery, .mainlandGCJ)
        try expect(stack.names?.datum == .wgs84, "old pasted Esri link")
        set(.gaode, .hybrid)
        try expect(stack.names?.datum == .mainlandOnlyGCJ, "Gaode imagery grid")
        set(.apple, .hybrid)
        try expect(map.preferredConfiguration is MKImageryMapConfiguration && stack.names?.provider == .openFreeMap && stack.base == nil, "Apple imagery uses the same controlled labels")
        set(.apple, .satellite)
        try expect(map.preferredConfiguration is MKImageryMapConfiguration && order() == [ObjectIdentifier(track)], "native Apple satellite")
        set(.custom, .satellite)
        try expect(map.preferredConfiguration is MKImageryMapConfiguration && stack.base == nil && stack.names == nil, "empty custom falls back to bare Apple satellite")
        set(.apple, .standard)
        try expect((map.preferredConfiguration as? MKStandardMapConfiguration)?.emphasisStyle == .muted
                   && stack.names == nil && stack.base == nil && order() == [ObjectIdentifier(track)]
                   && map.annotations.contains { $0 === station }, "muted standard, rail and station restored")
        var config = AtlasConfiguration()
        config.map.satelliteBasemapSource = "esri"; config.map.customSatelliteTileTemplate = saved
        config.map.prefersChineseSatelliteLabels = true
        let decoded = try AtlasConfiguration.decode(config.encoded())
        try expect(decoded.map.prefersChineseSatelliteLabels, "Chinese preference survives export and import")
        try expect(decoded.map.satelliteBasemapSource == "esri" && decoded.map.customSatelliteTileTemplate == saved, "Esri config keeps custom URL")
        try expect(AtlasConfiguration().map.satelliteBasemapSource == "esri", "fresh candidate default")
        let retained = try AtlasConfiguration.decode(Data(#"{"map":{"satelliteBasemapSource":"apple"}}"#.utf8))
        try expect(retained.map.satelliteBasemapSource == "apple", "explicit old Apple choice retained")
        set(.esri, .satellite)
        let unchanged = try require(stack.base)
        stack.update(map, source: .esri, style: .hybrid, template: BasemapSource.esriImagery,
                     customDatum: .mainlandGCJ, dark: true, preferredLabels: .versaTiles)
        try expect(stack.base === unchanged && stack.names?.provider == .versaTiles && stack.names?.datum == .wgs84,
                   "provider change retains image and uses imagery datum")
        try expect(stack.names?.prefersChinese == true, "iOS keeps its Chinese-first default")
        for chinese in [false, true] {
            let previous = stack.names
            stack.update(map, source: .esri, style: .hybrid, template: BasemapSource.esriImagery,
                         customDatum: .mainlandGCJ, dark: true, preferredLabels: .versaTiles, prefersChinese: chinese)
            let current = try require(stack.names)
            try expect(current !== previous && current.prefersChinese == chinese && current.provider == .versaTiles
                       && stack.base === unchanged && order() == [ObjectIdentifier(unchanged), ObjectIdentifier(current), ObjectIdentifier(track)],
                       "language change replaces only the label overlay")
        }
        for factor in [1.25,1.8,0.75,1] {
            let old = stack.names
            stack.update(map, source:.esri, style:.hybrid, template:BasemapSource.esriImagery,
                         customDatum:.mainlandGCJ, dark:true, preferredLabels:.versaTiles, labelScale:factor)
            try expect(stack.base === unchanged && stack.names !== old && stack.names?.labelScale == factor
                       && map.annotations.contains(where: { $0 === station }), "scaling only changes label tiles")
        }
        let target = RailTile(z: 1, x: 1, y: 0)
        let bytes = Data(#"{"labels":[{"name":"中国","kind":"country","lo":0,"hi":18,"x":90,"y":66.51326044}],"lines":[],"protected":[],"admin":[]}"#.utf8)
        let geography = try SatelliteGeography(bytes)
        var previous = 0
        for factor in [0.75,1.0,1.25,1.8] {
         let png = try SatelliteNameTile.png(target:target,datum:.wgs84,parents:[],scale:2,geography:geography,labelScale:factor)
         let bitmap=NSBitmapImageRep(data:png)!
         try expect(bitmap.pixelsWide==512 && bitmap.pixelsHigh==512,"label size leaves tile dimensions intact")
         var left=512,right=0
         for y in 0..<512 {
            for x in 0..<512 where bitmap.colorAt(x:x,y:y)!.alphaComponent>0.2 {
                left=min(left,x);right=max(right,x)
            }
         }
         let width=right-left+1
         try expect(width>previous && abs(left+right-512)<8,"larger label with stable anchor")
         previous=width
         print("label",factor,"width",width,"px, center",(left+right)/2,"px")
        }
        set(.esri, .satellite)
        try expect(stack.base === unchanged && stack.names == nil, "pure imagery removes chosen provider")
        if CommandLine.arguments.count == 2 {
            let root=URL(fileURLWithPath:CommandLine.arguments[1])
            let data=try Data(contentsOf:root.appendingPathComponent("context.json"))
            let local=try SatelliteGeography(data,detailDirectory:root.appendingPathComponent("frontiers"))
            let fallback=try SatelliteGeography(data,detailDirectory:nil)
            for (site,lon,lat) in [("Manzhouli",117.38,49.60),("Oder",14.50,52.40),("Shanghai",121.14,31.28)] {
                let z=12,side=Double(1<<z)
                let x=Int((lon+180)/360*side),y=Int((1-asinh(tan(lat * .pi/180)) / .pi)*side/2)
                var detailed=0,paired=0
                for a in x-3...x+3 {
                    for b in y-3...y+3 {
                        let key=RailTile(z:z,x:a,y:b)
                        func draw(_ geo:SatelliteGeography)throws->Data {
                            try SatelliteNameTile.png(target:key,datum:.wgs84,parents:[],scale:1,geography:geo,labelScale:1.25)
                        }
                        let png=try draw(local)
                        if png != (try draw(fallback)){detailed+=1}
                        let bitmap=try require(NSBitmapImageRep(data:png))
                        var gold=0
                        for v in stride(from:0,to:256,by:2){
                            for u in stride(from:0,to:256,by:2) {
                                guard let c=bitmap.colorAt(x:u,y:v),c.alphaComponent>0.97,c.redComponent>0.88 else{continue}
                                if c.greenComponent>0.886 && c.greenComponent<0.94 && c.blueComponent<0.75 {gold+=1}
                            }
                        }
                        if gold>8 {paired+=1}
                    }
                }
                print(site,"of 49 tiles",detailed,"changed with detail,",paired,"with border lettering")
                try expect(detailed>0 && paired>0,"detailed boundary line and lettering")
            }
        }
        if CommandLine.arguments.count == 4 {
            let out = URL(fileURLWithPath: CommandLine.arguments[3])
            for (i, tile) in [RailTile(z:13,x:6767,y:2792),RailTile(z:13,x:6764,y:2790)].enumerated() {
                let feature = try StreetBasemapTile(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[i+1])), satelliteNamesOnly: true)
                try expect(feature.pointCount > 0, "fixture contains name geometry \(tile.path)")
                try expect(SatelliteNameTile.parents(for: tile, datum: .wgs84) == [tile], "WGS needs no reprojected neighbour")
                let png = try SatelliteNameTile.png(target: tile, datum: .wgs84, parents: [(tile,feature)], scale: 2)
                let image = try require(CGImageSourceCreateWithData(png as CFData,nil).flatMap { CGImageSourceCreateImageAtIndex($0,0,nil) })
                try expect(image.width == 512 && image.height == 512, "Retina fixture")
                try png.write(to: out.appendingPathComponent("names-\(tile.x)-\(tile.y).png"))
                // A feature on either side uses its own datum once, even within one camera viewport.
                let site = tile.coordinate(0.5,0.5,extent:1)
                let distance = MapAlignment.distance(site,MapAlignment.mainlandOnlyGCJ.display(site))
                try expect(i == 0 ? distance > 250 : distance < 1, "border domain \(i): \(distance)m")
                print("\(tile.path) datum delta \(String(format: "%.1f", distance)) m")
            }
        }
        print("\(checked) satellite layer, configuration and border checks passed")
    }

    static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw DataError.invalid("missing test value") }; return value
    }
}
