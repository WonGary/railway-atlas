#if os(macOS)
import AppKit
import MapKit
import RailwayCore
import SwiftUI

@MainActor
enum SettingsValidation {
    private static func applyBasemap(_ store: RailwayMapStore, _ renderer: AppleRailwayMap.Coordinator,
                                     _ map: MKMapView, _ style: BasemapStyle) {
        store.basemapStyle = style
        renderer.updateBasemap(map, source: store.displayedBasemapSource, style: style,
                               template: store.activeBasemapTemplate, labelSource: store.vectorLabelSource, dark: false)
    }

    static func checkSatelliteBasemap(_ directory: URL) throws {
        let store = RailwayMapStore(), map = MKMapView()
        let renderer = AppleRailwayMap.Coordinator(store: store, onMapAction: nil)
        let rail = AppleRailwayMap.Coordinator.shadePolygon("test-rail-layer")
        map.addOverlay(rail, level: .aboveLabels)
        let tile = MKTileOverlayPath(x: 107883, y: 49630, z: 17, contentScaleFactor: 2)
        for choice in [true, false] {
            let migrated = try AtlasConfiguration.decode(Data("""
            {"map":{"usesAppleHybrid":\(choice),"satelliteBasemapSource":"custom","customSatelliteTileTemplate":"\(BasemapSource.esriImagery)","automaticAlignment":false,"alignment":"mainlandOnlyGCJ"}}
            """.utf8))
            guard !migrated.map.prefersChineseSatelliteLabels,
                  migrated.map.satelliteLabelSource == (choice ? .automatic : .openFreeMap),
                  migrated.map.customSatelliteTileTemplate == BasemapSource.esriImagery,
                  migrated.map.satelliteBasemapSource == "custom", !migrated.map.automaticAlignment,
                  migrated.map.alignment == "mainlandOnlyGCJ" else { throw DataError.invalid("旧配置迁移丢失来源或坐标") }
        }
        for source in [BasemapSource.esri, .custom, .gaode, .apple] {
            store.satelliteBasemapSource = source
            store.customSatelliteTileTemplate = "https://example.org/{z}/{x}/{y}.jpg"
            store.automaticAlignment = true
            applyBasemap(store, renderer, map, .satellite)
            let original = renderer.basemapOverlay
            let url = original?.url(forTilePath: tile)
            if source == .esri && url?.path.hasSuffix("/17/49630/107883") != true { throw DataError.invalid("Esri 瓦片行列错误") }
            for choice in SatelliteLabelSource.allCases {
                store.satelliteLabelSource = choice
                applyBasemap(store, renderer, map, .hybrid)
                guard renderer.basemapOverlay === original, original?.url(forTilePath: tile) == url,
                      store.displayedBasemapSource == source, store.alignment == source.defaultAlignment,
                      map.mapType == .satellite,
                      renderer.satelliteLabels.source == (choice == .automatic ? .openFreeMap : choice)
                else { throw DataError.invalid("叠加 \(choice) 改变了 \(source) 影像或坐标") }
            }
            applyBasemap(store, renderer, map, .satellite)
            guard renderer.satelliteLabels.source == nil, renderer.satelliteLabels.frame == nil,
                  map.mapType == .satellite, renderer.basemapOverlay === original,
                  map.overlays.contains(where: { $0 === rail }) else { throw DataError.invalid("纯影像或铁路图层错误") }
        }
        store.satelliteBasemapSource = .custom
        store.customSatelliteTileTemplate = BasemapSource.esriImagery
        store.automaticAlignment = false
        store.satelliteLabelSource = .versaTiles
        store.alignment = .mainlandOnlyGCJ
        applyBasemap(store, renderer, map, .hybrid)
        guard store.displayedBasemapSource == .esri, store.satelliteBasemapSource == .custom,
              store.alignment == .mainlandOnlyGCJ else { throw DataError.invalid("已粘贴的 Esri 地址或手动坐标发生变化") }
        guard let imagery = renderer.basemapOverlay else { throw DataError.invalid("切换地名语言前缺少卫星影像") }
        for enabled in [true, false] {
            store.prefersChineseSatelliteLabels = enabled
            applyBasemap(store, renderer, map, .hybrid)
            guard renderer.satelliteLabels.prefersChinese == enabled, renderer.satelliteLabels.source == .versaTiles,
                  renderer.basemapOverlay === imagery, store.alignment == .mainlandOnlyGCJ else {
                throw DataError.invalid("切换地名语言时影像、地名来源或坐标发生变化")
            }
        }
        store.standardBasemapSource = .apple
        applyBasemap(store, renderer, map, .standard)
        guard (map.preferredConfiguration as? MKStandardMapConfiguration)?.emphasisStyle == .muted,
              renderer.satelliteLabels.source == nil, renderer.satelliteLabels.frame == nil,
              renderer.basemapOverlay == nil, map.overlays.contains(where: { $0 === rail }),
              !map.overlays.contains(where: { $0 is SatelliteLabelFrame || $0 is BasemapTileOverlay }) else {
            throw DataError.invalid("标准地图遗留卫星图层")
        }
        try "地名开关保留卫星源、URL、瓦片实例和坐标设置。自动、两套矢量样式、旧配置迁移和铁路叠加通过。\n"
            .write(to: directory.appendingPathComponent("satellite-basemap.ok"), atomically: true, encoding: .utf8)
    }

    static func checkSatelliteViews(_ directory: URL) async throws {
        let store = RailwayMapStore()
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 760, height: 500))
        let renderer = AppleRailwayMap.Coordinator(store: store, onMapAction: nil)
        map.delegate = renderer
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.pointOfInterestFilter = .excludingAll
        renderer.lightStationLabels = true
        let window = NSWindow(contentRect: map.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = map
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        if CommandLine.arguments.contains("--frontiers-check") {
            let sites:[(String,Coordinate,Double,[String])] = [
                ("world", Coordinate(36,103),3,[]),("manzhouli",Coordinate(49.60,117.38),11,["俄罗斯","内蒙古"]),
                ("dandong",Coordinate(40.112,124.395),12,["辽宁","朝鲜"]),("oder",Coordinate(52.40,14.50),9,["德国","波兰"]),
                ("shanghai",Coordinate(31.28,121.14),10,["上海","江苏"])
            ]
            store.satelliteBasemapSource = .esri
            store.satelliteLabelSource = .openFreeMap
            store.prefersChineseSatelliteLabels=true
            store.applySizePreset(5)
            var notes=[String]()
            for (name,center,z,expected) in sites {
                let scale=MKMapRect.world.width/(512*pow(2,z))
                let w=map.bounds.width*scale,h=map.bounds.height*scale
                applyBasemap(store,renderer,map,.hybrid)
                map.setVisibleMapRect(MKMapRect(x:center.mapPoint.x-w/2,y:center.mapPoint.y-h/2,width:w,height:h),animated:false)
                let labels=renderer.satelliteLabels
                labels.visibleRegionChanged(map)
                for _ in 0..<130 {
                    try await Task.sleep(for:.milliseconds(200))
                    if labels.hasFrame(for:map),labels.namesCount>0 {break}
                }
                try await Task.sleep(for:.seconds(2))
                let ok = labels.hasFrame(for:map) && (expected.isEmpty ?
                  labels.namesCount>0 && labels.countryCount==labels.namesCount :
                  labels.borderNames.contains { title in expected.allSatisfy{title.contains($0)} })
                notes.append("\(ok ? "PASS":"FAIL") \(name) count=\(labels.namesCount) countries=\(labels.countryCount) pairs=\(labels.borderNames) error=\(labels.lastError ?? "-")")
                try notes.joined(separator:"\n").write(to:directory.appendingPathComponent("frontiers.txt"),atomically:true,encoding:.utf8)
                _=try await OnlineUIValidation.capture(name,directory:directory,window:window)
            }
            if notes.contains(where:{$0.hasPrefix("FAIL")}) {throw DataError.invalid("卫星标注未通过，见 frontiers.txt")}
            return
        }
        let sites = [("haidian", Coordinate(39.982, 116.311), "中关村", Coordinate(39.9826574, 116.3103787)),
                     ("paris", Coordinate(48.8738, 2.2950), "Charles de Gaulle – Étoile", Coordinate(48.8738, 2.2950))]
        var notes = [String]()
        for (site, center, name, stopPoint) in sites {
            let scale = MKMapRect.world.width / (256 * pow(2, 15.35))
            let w = map.bounds.width * scale, h = map.bounds.height * scale
            store.satelliteBasemapSource = site == "haidian" ? .custom : .esri
            store.customSatelliteTileTemplate = BasemapSource.esriImagery
            applyBasemap(store, renderer, map, .satellite)
            map.setVisibleMapRect(MKMapRect(x: center.mapPoint.x - w / 2, y: center.mapPoint.y - h / 2,
                                            width: w, height: h), animated: false)
            let station = RailStation(id: site, name: name, coordinate: stopPoint, tags: ["railway": "station", "station": "subway"])
            let stop = StationAnnotation(station, alignment: store.alignment)
            map.addAnnotation(stop)
            try await Task.sleep(for: .seconds(5))
            guard let base = renderer.basemapOverlay else { throw DataError.invalid("缺少 \(site) 卫星图层") }
            for choice in [SatelliteLabelSource.openFreeMap, .versaTiles] {
                store.satelliteLabelSource = choice
                applyBasemap(store, renderer, map, .hybrid)
                for _ in 0..<180 {
                    if renderer.satelliteLabels.hasFrame(for: map), !renderer.satelliteLabels.roadNames.isEmpty { break }
                    try await Task.sleep(for: .milliseconds(200))
                }
                let labels = renderer.satelliteLabels
                guard labels.hasFrame(for: map), !labels.roadNames.isEmpty, labels.namesCount > 0,
                      let frame = labels.frame, map.renderer(for: frame) is SatelliteLabelRenderer,
                      renderer.basemapOverlay === base, map.mapType == .satellite else {
                    throw DataError.invalid("\(site) \(choice) 未绘出道路名称，\(labels.namesCount) 条；\(labels.lastError ?? "未返回文字画面")")
                }
                notes.append("\(site) \(choice.rawValue) · \(labels.namesCount) 个可见要素 · \(labels.roadNames.joined(separator: "、"))")
                try await Task.sleep(for: .milliseconds(500))
                guard try await OnlineUIValidation.capture("\(site)-\(choice.rawValue)", directory: directory, window: window) == .compositor else {
                    throw DataError.invalid("地图窗口截图失败")
                }
                let original = map.visibleMapRect
                for factor in [1.25,1.8] {
                    store.sizing.satelliteLabelScale = factor
                    applyBasemap(store, renderer, map, .hybrid)
                    for _ in 0..<100 {
                        if labels.hasFrame(for:map) { break }
                        try await Task.sleep(for:.milliseconds(150))
                    }
                    guard labels.hasFrame(for:map), let resized = labels.frame, resized !== frame,
                          labels.namesCount > 0, renderer.basemapOverlay === base,
                          MKMapRectEqualToRect(original,map.visibleMapRect),
                          map.annotations.contains(where:{$0 === stop}) else {
                        throw DataError.invalid("调整地名后卫星影像、车站或视野不一致")
                    }
                    try await Task.sleep(for:.milliseconds(500))
                    let suffix = Int((factor * 100).rounded())
                    _ = try await OnlineUIValidation.capture("\(site)-\(choice.rawValue)-\(suffix)",directory:directory,window:window)
                    notes.append("\(site) \(choice.rawValue) · \(suffix)% · \(labels.namesCount) 个可见要素，视野、影像和车站保持不变")
                }
                store.sizing.satelliteLabelScale = 1
            }
            applyBasemap(store, renderer, map, .satellite)
            guard renderer.basemapOverlay === base, renderer.satelliteLabels.frame == nil, let stopView = map.view(for: stop) else {
                throw DataError.invalid("关闭地名时底图或铁路站点丢失")
            }
            store.showsLabels = false
            renderer.updateStationLabels(map)
            let hiddenName = stopView.image
            store.showsLabels = true
            renderer.updateStationLabels(map)
            guard hiddenName !== stopView.image else { throw DataError.invalid("独立站名开关未改变真实站点标记") }
            try await Task.sleep(for: .milliseconds(500))
            guard try await OnlineUIValidation.capture("\(site)-imagery", directory: directory, window: window) == .compositor else {
                throw DataError.invalid("纯影像窗口截图失败")
            }
            map.removeAnnotation(stop)
        }
        try notes.joined(separator: "\n").write(to: directory.appendingPathComponent("satellite-views.ok"), atomically: true, encoding: .utf8)
    }

    static func run(store original: RailwayMapStore, directory: URL) async throws {
        try checkSatelliteBasemap(directory)
        if CommandLine.arguments.contains("--satellite-basemap-check") {
            try await checkSatelliteViews(directory)
            return
        }
        let map = RailwayMapStore(), assistant = AssistantStore()
        map.mapMode = .offline
        map.dataset = original.dataset
        map.region = original.region
        map.rebuildIndex(); map.rebuildVisible()
        // Verify the actual store invalidates its cached visibility state, not
        // just the core predicate, when the additive priority changes.
        map.automaticDetail = false
        map.categories = []; map.networks = []
        guard map.visibleLines.isEmpty else { throw DataError.invalid("Disabled class filters still show lines") }
        map.prioritizesUrbanTransit = true
        guard !map.visibleLines.isEmpty, map.visibleLines.allSatisfy(\.isUrbanTransit),
              map.categories.isEmpty, map.networks.isEmpty else {
            throw DataError.invalid("Urban priority did not update the actual map independently of saved filters")
        }
        map.prioritizesUrbanTransit = false
        guard map.visibleLines.isEmpty else { throw DataError.invalid("Turning priority off did not restore individual filters") }
        map.automaticDetail = true
        map.categories = Set(RailCategory.allCases); map.networks = Set(RailNetwork.allCases)
        let url = directory.appendingPathComponent("settings-fixture.json")
        let config = ConfigurationStore(url: url)
        config.bind(map: map, assistant: assistant)
        map.renderSettings.stationRadiusMultiplier = 1.5
        map.prefersChineseSatelliteLabels = true
        map.categories = [.speed350, .speed300]
        map.showsNationalMetroOverview = false
        map.prioritizesUrbanTransit = true
        map.hiddenRoutes = ["metro:seoul:2"]
        assistant.settings.webSearch = true
        try await Task.sleep(for: .milliseconds(650))
        let saved = try AtlasConfiguration.decode(Data(contentsOf: url))
        guard saved.rendering.stationRadiusMultiplier == 1.5, saved.assistant.webSearch, saved.map.prefersChineseSatelliteLabels,
              saved.layers.categories.count == 2, saved.layers.hiddenRoutes == ["metro:seoul:2"],
              !saved.layers.showsNationalMetroOverview, saved.layers.prioritizesUrbanTransit else {
            throw DataError.invalid("Settings did not auto-save UI state")
        }
        var external = saved
        external.rendering.stationRadiusMultiplier = 1.25
        external.rendering.metroWidthScale = 0.8
        external.layers.categories = RailCategory.allCases.map(\.rawValue)
        external.layers.hiddenRoutes = []
        external.layers.showsNationalMetroOverview = true
        external.layers.prioritizesUrbanTransit = false
        external.assistant.webSearch = false
        try external.encoded().write(to: url, options: .atomic)
        try await Task.sleep(for: .milliseconds(650))
        guard map.renderSettings.stationRadiusMultiplier == 1.25, map.renderSettings.metroWidthScale == 0.8,
              map.categories.count == RailCategory.allCases.count, map.showsNationalMetroOverview,
              !map.prioritizesUrbanTransit, !assistant.settings.webSearch else {
            throw DataError.invalid("External atomic save did not apply via file watcher")
        }
        let invalid = Data(#"{"rendering":{"stationRadiusMultiplier":-1}}"#.utf8)
        try invalid.write(to: url, options: .atomic)
        try await Task.sleep(for: .milliseconds(500))
        map.showsLabels = false
        try await Task.sleep(for: .milliseconds(500))
        guard config.hasError, map.renderSettings.stationRadiusMultiplier == 1.25,
              try Data(contentsOf: url) == invalid else {
            throw DataError.invalid("Invalid configuration was applied or overwritten")
        }
        try external.encoded().write(to: url, options: .atomic)
        try await Task.sleep(for: .milliseconds(500))
        guard !config.hasError, map.showsLabels else { throw DataError.invalid("Configuration did not recover after repair") }
        let restored = RailwayMapStore(), restoredAssistant = AssistantStore(), reload = ConfigurationStore(url: url)
        reload.bind(map: restored, assistant: restoredAssistant)
        guard restored.renderSettings == map.renderSettings, restored.categories == map.categories, restored.prefersChineseSatelliteLabels,
              restored.showsNationalMetroOverview == map.showsNationalMetroOverview,
              restored.prioritizesUrbanTransit == map.prioritizesUrbanTransit,
              restoredAssistant.settings.webSearch == assistant.settings.webSearch else {
            throw DataError.invalid("Config launch restore failed")
        }
        map.uiScale = 1
        for page in AtlasSettingsView.Page.allCases {
            let content = NSHostingView(rootView: AtlasSettingsView(initialPage: page)
                .environmentObject(map).environmentObject(assistant).environmentObject(config)
                .background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 620, height: 680),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = content
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(350))
            content.layoutSubtreeIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw DataError.invalid("Settings snapshot failed") }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("settings-\(page.rawValue).png"))
            window.orderOut(nil)
        }
        let reply = try AtlasAssistantClient.reply(Data("""
        {"output":[{"type":"web_search_call","status":"completed"},
         {"type":"message","content":[{"type":"output_text","text":"## 铁路资料\\n这是用于界面验证的模拟回答。\\n\\n- 地图字段来自 OSM。\\n- 联网引用单独列在下方。",
         "annotations":[{"type":"url_citation","url":"https://www.openstreetmap.org","title":"OpenStreetMap · 测试来源"}]}]}]}
        """.utf8), apiProtocol: .responses)
        assistant.settings.model = "界面测试"
        assistant.settings.webSearch = true
        assistant.turns = [AssistantTurn(role: "assistant", text: reply.text, citations: reply.citations, searchRequested: true, searched: reply.searched)]
        let answerView = NSHostingView(rootView: AtlasAssistantView().environmentObject(map)
            .environmentObject(assistant).background(Color(nsColor: .windowBackgroundColor)))
        let answerWindow = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 650, height: 650),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        answerWindow.contentView = answerView
        answerWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        if let bitmap = answerView.bitmapImageRepForCachingDisplay(in: answerView.bounds) {
            answerView.cacheDisplay(in: answerView.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("gpt-search-citations.png"))
        }
        answerWindow.orderOut(nil)
        // Capture the expanded network section as part of the real controls,
        // including its position after speed/purpose and before individual modes.
        map.prioritizesUrbanTransit = true
        map.urbanRoutes = []
        let layersView = NSHostingView(rootView: AtlasInterface(scale: 1) {
            LayerControlsContent(compactLabels: true)
                .padding(16).frame(width: 380, alignment: .topLeading)
        }.environmentObject(map).environment(\.colorScheme, .light).tint(.railwayAccent).background(Color.white))
        let layersWindow = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 380, height: 2300),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        layersWindow.isReleasedWhenClosed = false
        layersWindow.contentView = layersView
        layersWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        layersView.layoutSubtreeIfNeeded()
        _ = try RetinaUIValidation.capture(layersView, name: "urban-priority-controls", directory: directory)
        layersWindow.close()
        let report = """
        Actual map store: urban priority changes cached visibility without mutating individual filters; off restores them.
        UI settings persist to JSON, including drawing ratio, category filters, hidden line and web search.
        Atomic external edits apply automatically; invalid config keeps runtime state and is never overwritten.
        Fixing the file restores automatic sync. New stores restore the saved configuration.
        Five native settings pages captured at the screen's backing resolution; visual review required.
        GPT search switch, completed-search indicator and source link captured with a synthetic API response.
        No paid API request; user config/cache untouched.
        """
        try Data(report.utf8).write(to: directory.appendingPathComponent("settings-qa.txt"))
    }
}
#endif
