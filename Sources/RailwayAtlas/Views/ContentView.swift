import MapKit
import RailwayCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var syncConnectivity:Connectivity
    @Environment(\.scenePhase) private var syncPhase
    @AppStorage(RailwayMapStore.railAutoKey) private var railAuto=false
    @AppStorage(RailwayMapStore.metroAutoKey) private var metroAuto=false
    @AppStorage(RailwayMapStore.luluAutoKey) private var luluAuto=false
    #if os(macOS)
    @AppStorage(DesktopUpdateState.autoKey) private var appAuto=false
    #else
    private let appAuto=false
    #endif
    private var syncState:String {
        [String(syncPhase == .active),String(syncConnectivity.checkedPath && syncConnectivity.available),store.mapMode.rawValue,String(railAuto),String(metroAuto),String(luluAuto),String(appAuto)].joined(separator:"/")
    }
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    private var uiScale: Double { store.uiScale }
    @EnvironmentObject private var store: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var configuration: ConfigurationStore
    @State private var showPanel = false
    #if os(macOS)
    @AppStorage(AtlasWorkspaceMode.key) private var workspaceMode = AtlasWorkspaceMode.map
    #endif
    #if os(iOS)
    @State private var showPanelSettings = false
    // A docked sidebar changes the map viewport. Refitting the same line
    // must not dismiss the panel the user just explicitly opened.
    @State private var openedLineID: String?
    private var explorerPresentation: Binding<Bool> {
        Binding(get: { showPanel }, set: { visible in
            openedLineID = visible ? store.selection?.id : nil
            showPanel = visible
        })
    }
    #endif

    var body: some View {
        Group {
            #if os(macOS)
            AtlasInterface(scale: store.uiScale,sizing:store.sizing) {
                ZStack {
                    if workspaceMode == AtlasWorkspaceMode.experiences {
                        ExperienceRootView(model: store.journeyWorkspace, map: store)
                    } else {
                        DesktopMapWorkspace()
                    }
                }
                .overlay(alignment: .top) {
                    Picker("工作区", selection: Binding(
                        get: { workspaceMode == AtlasWorkspaceMode.experiences ? 1 : 0 },
                        set: { workspaceMode = $0 == 1 ? AtlasWorkspaceMode.experiences : AtlasWorkspaceMode.map })) {
                        Text("地图").tag(0)
                        Text("漫游").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 148)
                    .padding(5)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .accessibilityIdentifier("workspace-mode-switch")
                }
            }
            .frame(minWidth: 960, minHeight: 650)
            #else
            AtlasInterface(scale: store.uiScale,sizing:store.sizing) {
                TabletMapWorkspace(showPanel: explorerPresentation, showPanelSettings: $showPanelSettings)
            }
                .onChange(of: store.selection?.id) { _, value in
                    openedLineID = nil
                    if value != nil { showPanel = !store.isFramingLine }
                }
                .onChange(of: store.cameraRevision) { _, _ in
                    if store.isFramingLine && (openedLineID == nil || openedLineID != store.selection?.id) {
                        showPanel = false
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .railGameDidOpenMap)) { _ in showPanel = false }
            #endif
        }
        #if targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
            if CommandLine.arguments.contains("--viewport-gesture-check") { ViewportGestureProbe(store: store) }
        }
        #endif
        .tint(.railwayAccent)
        .sheet(isPresented: $store.showSettings, onDismiss: {store.updateSettingsRequest=nil}) { AtlasSettingsView() }
        .task(id:syncState) {
            let ready=syncPhase == .active && syncConnectivity.checkedPath && syncConnectivity.available
            store.syncAvailability(ready)
            guard ready else{return}
            while !Task.isCancelled {
                do{try await Task.sleep(for:.seconds(900))}catch{return}
                store.runAutomaticUpdates()
            }
        }
        #if os(macOS)
        .onChange(of: assistant.settings.presentation) { _, position in
            assistant.setPresentation(position, map: store)
            if position == .window { openWindow(id: "railway-assistant") }
            else { dismissWindow(id: "railway-assistant") }
        }
        #endif
        .task {
            #if targetEnvironment(simulator)
            let launch = CommandLine.arguments
            if launch.contains("--ui-smoke"), let index = launch.firstIndex(of: "--tablet-line-check"),
               launch.indices.contains(index + 1) {
                let relation = launch[index + 1]
                store.mapMode = .offline
                guard let snapshot = try? await store.nationalMetroRepository.load(),
                      let line = snapshot.lines.first(where: { $0.tags["atlas:osm"] == relation }),
                      let point = line.coordinates.first else { return }
                store.nationalMetroSnapshot = snapshot
                store.inspectTrack(line, at: point)
                return
            }
            if launch.contains("--ui-smoke"), launch.contains("--compact-ride") {
                store.mapMode = .offline
                await store.journeyWorkspace.load()
                if let train=store.journeyWorkspace.timetables.first,let route=store.journeyWorkspace.trackJourneys.first {
                    try? store.journeyPlayer.start(train,route:route)
                    store.journeyPlayer.pause()
                }
                return
            }
            if launch.contains("--ui-smoke"),launch.contains("--hybrid-guide-check") {
                store.satelliteBasemapSource = .esri
                store.satelliteLabelSource = .openFreeMap
                store.basemapStyle = .hybrid
                store.mapMode = .apple
            }
            if launch.contains(PostcardDeliveryValidation.simulatorFlag),
               let index = launch.firstIndex(of:"--ui-smoke"), launch.indices.contains(index + 1) {
                await PostcardDeliveryValidation.runWithReceipt(in:URL(fileURLWithPath:launch[index + 1]))
                return
            }
            if launch.contains("--ui-smoke"), launch.contains("--station-board-ui"),
               let station = NationalDirectoryPins.byName["广元"] {
                store.mapMode = .offline
                store.select(RailwayMapStore.item(station))
                showPanel = true
                return
            }
            #endif
            #if os(macOS)
            if CommandLine.arguments.contains("--ui-smoke") && CommandLine.arguments.contains("--rail-speed-check") {
                await OnlineUIValidation.runIfRequested(store:store,assistant:assistant)
                return
            }
            #endif
            await store.start()
            let args = CommandLine.arguments
            if args.contains(JourneyInspectionValidation.flag),
               let i = args.firstIndex(of: "--ui-smoke"), args.indices.contains(i + 1) {
                await JourneyInspectionValidation.run(map: store, directory: URL(fileURLWithPath: args[i + 1]))
                #if os(macOS)
                NSApp.terminate(nil)
                #endif
                return
            }
            if RailGamesAcceptance.requested {
                await RailGamesAcceptance.run(store: store, showDiscovery: {
                    store.selectedTab = 0
                    showPanel = true
                })
                return
            }
            #if os(macOS)
            await OnlineUIValidation.runIfRequested(store: store, assistant: assistant)
            #endif
        }
        .fileImporter(isPresented: $store.showImporter, allowedContentTypes: [.json, .data]) { result in
            switch result {
            case .success(let url): store.importFile(url)
            case .failure(let error): store.showMessage(error.localizedDescription, error: true)
            }
        }
        .fileExporter(isPresented: $store.showExporter, document: store.exportFile,
                      contentType: .json, defaultFilename: "RailwayAtlas-区域地图") { result in
            switch result {
            case .success: store.showMessage("地图包已导出，可在另一台设备导入。")
            case .failure(let error): store.showMessage(error.localizedDescription, error: true)
            }
        }
        .fileImporter(isPresented: $store.showCacheImporter, allowedContentTypes: [.railwayCache, .database, .data]) { result in
            switch result {
            case .success(let url): store.importCache(url)
            case .failure(let error): store.showMessage(error.localizedDescription, error: true)
            }
        }
        .fileExporter(isPresented: $store.showCacheExporter, document: store.cacheFile,
                      contentType: .railwayCache, defaultFilename: "RailwayAtlas-浏览缓存") { result in
            switch result {
            case .success: store.showMessage("缓存数据库已导出，可在另一台设备导入。")
            case .failure(let error): store.showMessage(error.localizedDescription, error: true)
            }
        }
        .onOpenURL { url in
            if url.scheme == "railwayatlas", url.host == "map" { store.changeMode(.apple) }
            #if os(macOS)
            if url.scheme=="railwayatlas",url.host=="timetable-sync",let id=UUID(uuidString:url.lastPathComponent) {
                Task {
                    do {try await BrowserTimetableShare.shared.start(id:id,library:store.journeyWorkspace.library)}
                    catch {store.showMessage(error.localizedDescription,error:true)}
                }
            }
            #endif
        }
    }
}

struct MobileMapLauncher: View {
    var selectedMark: String? = nil
    let title: String
    let open: () -> Void
    @State private var collapsed = false
    @Environment(\.atlasUIScale) private var scale
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var compact: Bool { verticalSizeClass == .compact }
    #else
    private let compact = false
    #endif

    var body: some View {
        HStack {
            if collapsed {
                Spacer()
                Button { collapsed = false } label: {
                    Image(systemName: "sidebar.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("恢复探索入口").atlasMapActionID("restore-map-launcher")
                #if os(iOS)
                .contextMenu {
                    Button("展开功能框", systemImage: "sidebar.left") { collapsed = false }
                    Button("打开探索面板", systemImage: "map") { open() }
                }
                #endif
                .atlasMapControl(.launcher, radius: 16 * scale)
            } else {
                HStack(spacing: 4) {
                    Button(action: open) {
                        HStack(spacing: 10 * scale) {
                            if let label = selectedMark, OperatorMarks.byName[OperatorMarks.normalized(label)] != nil {
                                OperatorGlyph(name: label, prominent: true)
                            } else {
                                RailwayAtlasMark(size: (compact ? 27 : 34) * scale)
                            }
                            VStack(alignment: .leading, spacing: 3 * scale) {
                                Text(title).atlasFont(.headline).lineLimit(1)
                                if !compact {
                                    Label("车站、线路与图层", systemImage:"magnifyingglass")
                                        .atlasFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.up").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.railwayAccent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .atlasMapActionID("map-open-sidebar")
                    .accessibilityAction(named:"收起探索入口") {collapsed=true}
                    #if os(iOS)
                    .contextMenu {
                        Button("打开探索面板", systemImage: "map") { open() }
                        Button("收起功能框", systemImage: "chevron.down") { collapsed = true }
                    }
                    .accessibilityHint("长按可打开或收起功能框")
                    #endif
                    Divider().frame(height: 20 * scale)
                    Button { collapsed = true } label: {
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("收起探索入口").atlasMapActionID("collapse-map-launcher")
                }
                .atlasPadding(.leading, 12).atlasPadding(.vertical, compact ? 0 : 2)
                .atlasMapControl(.launcher, radius: 22 * scale)
                .frame(maxWidth: compact ? 300 : 350)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
        .atlasPadding(.horizontal, 14).padding(.bottom, 4)
    }
}

struct SidebarView: View {
    var floating = false
    var onRequestClose: (() -> Void)?
    var onSettings: (() -> Void)?
    /// Mac 浮窗把布局菜单放进标题行。
    var layoutMenu = false
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0 * uiScale) {
            HStack(spacing: (floating ? 8 : 10) * uiScale) {
                RailwayAtlasMark(size: (floating ? 26 : 51) * uiScale)
                VStack(alignment: .leading, spacing: 3 * uiScale) {
                    Text("铁道漫游").atlasFont(.system(size: floating ? 15 : 22, weight: .semibold))
                    if !floating {
                        Text("RAILWAY ATLAS").tracking(2.5 * uiScale).atlasFont(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if floating {
                    Menu {
                        Picker("浮窗大小", selection: $store.panelSize) {
                            ForEach(MapPanelSize.allCases) { Text($0.title + "浮窗").tag($0) }
                        }
                        Divider()
                        Button("隐藏左侧浮窗", action: hidePanel)
                } label: {
                        Label(store.panelSize.title, systemImage: "rectangle.expand.vertical")
                            .atlasFont(.caption)
                    }.menuStyle(.borderlessButton).fixedSize()
                        .help("调整左侧浮窗大小")
                        .accessibilityIdentifier("left-panel-size")
                    #if os(macOS)
                    if layoutMenu { DesktopPanelMenu(side: .left, onRequestHide: onRequestClose) }
                    #endif
                    Button(action: hidePanel) { Image(systemName: "xmark") }
                        .buttonStyle(.plain).atlasFont(.caption)
                        .help("隐藏左侧浮窗").accessibilityLabel("隐藏左侧浮窗").atlasMapActionID("collapse-left-panel")
                } else {
                    Button { if let onSettings { onSettings() } else { store.showSettings = true } } label: {
                        Image(systemName: "gearshape").frame(minWidth: 44, minHeight: 44)
                            #if os(iOS)
                            .contentShape(Rectangle())
                            #endif
                    }
                    .buttonStyle(.plain).accessibilityLabel("设置")
                    #if os(iOS)
                    .accessibilityIdentifier("sidebar-open-settings")
                    #endif
                    if let onRequestClose {
                        Button(action: onRequestClose) {
                            Image(systemName: "chevron.down").frame(minWidth: 44, minHeight: 44)
                                #if os(iOS)
                                .contentShape(Rectangle())
                                #endif
                        }
                        .buttonStyle(.plain).accessibilityLabel("收起探索面板")
                        #if os(iOS)
                        .accessibilityIdentifier("sidebar-close")
                        #endif
                    }
                }
            }
            .atlasPadding(.top, floating ? 14 : 36)
            .atlasPadding(.bottom, floating ? 12 : 20)

            HStack(spacing: 8 * uiScale) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索城市、车站、线路", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        if let city = store.matchingPlaces.first { store.goTo(city) }
                        else if let first = store.results.first { store.select(first) }
                        else { store.searchPlaces() }
                    }
                    .onChange(of: store.searchText) { _, _ in store.placeResults = [] }
                    .inspectionProbe("rail-entry-search")
                if !store.searchText.isEmpty {
                    Button { store.searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }
            .atlasPadding(11)
            .atlasPanelDecoration(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11 * uiScale))
            .atlasPadding(.bottom, floating ? 10 : 16)

            Picker("面板", selection: $store.selectedTab) {
                Text("探索").tag(0)
                Text("图层").tag(1)
                Text("缓存").tag(2)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .atlasPadding(.bottom, floating ? 10 : 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 20 * uiScale) {
                    #if !os(macOS)
                    if let selection = store.selection { FeatureDetails(item: selection) }
                    #endif
                    if !store.searchText.isEmpty {
                        searchResults
                    } else {
                        switch store.selectedTab {
                        case 1: LayerControls()
                        case 2: DataControls()
                        default: DiscoveryView()
                        }
                    }
                    if let message = store.message {
                        HStack(alignment: .top, spacing: 8 * uiScale) {
                            Image(systemName: store.isError ? "exclamationmark.circle" : "checkmark.circle")
                                .foregroundStyle(store.isError ? .orange : .green)
                            Text(message).atlasFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button { store.message = nil } label: { Image(systemName: "xmark").atlasFont(.caption2) }
                                .buttonStyle(.plain).accessibilityLabel("关闭提示")
                        }
                        .atlasPadding(12)
                        .atlasPanelDecoration(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12 * uiScale))
                    }
                }
                .atlasPadding(.vertical, 4)
            }
            .scrollIndicators(.hidden)

            if !floating {
              VStack(alignment: .leading, spacing: 6 * uiScale) {
                Divider().atlasPadding(.bottom, 6)
                HStack(spacing: 6 * uiScale) {
                    Image(systemName: store.mapMode.icon)
                    Text(store.mapMode.title)
                    Spacer()
                }
                .atlasFont(.caption2).foregroundStyle(.secondary)
            }
              .atlasPadding(.vertical, 12)
            }
        }
        .atlasPadding(.horizontal, floating ? 14 : 18)
        .atlasPadding(.bottom, floating ? 10 : 0)
        #if os(macOS)
        .accessibilityIdentifier("left-map-panel")
        #endif
    }

    private func hidePanel() {
        if let onRequestClose { onRequestClose() } else { store.panelVisible = false }
    }

    private var searchResults: some View {
        VStack(alignment: .leading, spacing: 8 * uiScale) {
            if !store.matchingPlaces.isEmpty {
                SectionCaption(title: "城市", detail: "点击查看轨道网络")
                ForEach(store.matchingPlaces) { place in
                    Button { store.goTo(place) } label: {
                        Label(place.name, systemImage: "building.2").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
            }
            SectionCaption(title: "车站与线路", detail: store.mapMode == .offline ? "当前地图包" : "当前视野 · 全国站名可精确搜索")
            if store.results.isEmpty {
                Text("没有找到匹配项。\n可尝试中文、拼音或线路编号。")
                    .atlasFont(.subheadline).foregroundStyle(.secondary).atlasPadding(.vertical, 12)
            }
            ForEach(store.results) { item in
                FeatureRow(item: item)
                    .inspectionProbe("rail-entry-result/\(item.id)")
            }
            if store.mapMode == .apple {
                Button { store.searchPlaces() } label: {
                    Label(store.isSearchingPlaces ? "正在搜索…" : "联网搜索其他地点", systemImage: "magnifyingglass")
                }.disabled(store.isSearchingPlaces)
                ForEach(store.placeResults) { FeatureRow(item: $0) }
            }
        }
    }

}

struct SectionCaption: View {
    @Environment(\.atlasUIScale) private var uiScale
    let title: String
    var detail: String = ""
    var body: some View {
        HStack {
            Text(title).atlasFont(.system(size: 12, weight: .semibold))
            Spacer()
            Text(detail).atlasFont(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

private struct FeatureRow: View {
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    let item: RailwaySelection
    var body: some View {
        Button { store.select(item) } label: {
            HStack(spacing: 10 * uiScale) {
                Image(systemName: item.isStation ? "tram" : "point.topleft.down.to.point.bottomright.curvepath")
                    .atlasFont(.system(size: 15)).foregroundStyle(Color.railwayAccent)
                    .atlasFrame(width: 34, height: 34)
                    .atlasPanelDecoration(Color.railwayAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10 * uiScale))
                VStack(alignment: .leading, spacing: 3 * uiScale) {
                    Text(item.name).atlasFont(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(item.subtitle).atlasFont(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 1)
                if store.isFavorite(item) {
                    Image(systemName: "star.fill").atlasFont(.caption2).foregroundStyle(.orange)
                }
                Image(systemName: "chevron.right").atlasFont(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .atlasPadding(.vertical, 7).atlasPadding(.horizontal, 4)
            .atlasPanelDecoration(store.selection?.id == item.id ? Color.railwayAccent.opacity(0.08) : .clear,
                        in: RoundedRectangle(cornerRadius: 10 * uiScale))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LayerControls: View {
    var body: some View { LayerControlsContent(compactLabels: true) }
}

struct DataControls: View {
    @AppStorage(RailwayMapStore.metroAutoKey) private var metroAuto=false
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    var body: some View {
        VStack(alignment: .leading, spacing: 16 * uiScale) {
            SectionCaption(title: "浏览方式", detail: "联网 / 本地")
            Picker("浏览方式", selection: Binding(get: { store.mapMode }, set: { store.changeMode($0) })) {
                ForEach(MapMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Text("在线浏览时自动保存铁路矢量数据。缓存模式完全不发起地图网络请求；Apple 街道底图不包含在铁路缓存中。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            Divider()
            ChinaRailOfflineControls(map:store)
            Divider()
            SectionCaption(title: "全国地铁概览", detail: "本地可用")
            Toggle("显示全国城市轨道概览", isOn: $store.showsNationalMetroOverview)
                .toggleStyle(.switch).atlasControlSize(.small)
                .help("独立控制全国地铁、轻轨、单轨和有轨电车的简化线路；详细城市轨道仍由图层开关控制")
            Text(store.nationalMetroStatus)
                .atlasFont(.caption).foregroundStyle(.secondary)
            if store.showsNationalMetroOverview, let snapshot = store.nationalMetroSnapshot {
                Text("已取得配色 \(snapshot.colouredRouteCount)/\(snapshot.routeCount) · 未知颜色保留中性色")
                    .atlasFont(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                if store.nationalMetroLoading { ProgressView().atlasControlSize(.small) }
                Button("检查城轨增量更新") { store.refreshNationalMetroOverview() }
                    .disabled(store.nationalMetroLoading || store.nationalMetroWork != nil)
            }
            Toggle("在线时每日自动更新城轨",isOn:$metroAuto).atlasControlSize(.small)
            Text("来源为 OpenStreetMap。按铁道漫游发布的资料日期，只下载有变化的城市或网络。")
                .atlasFont(.caption2).foregroundStyle(.secondary)
            MetroCityBrowser()
            Divider()
            SectionCaption(title: "本地缓存数据库", detail: "自动保存")
            HStack(alignment: .firstTextBaseline) {
                Text(ByteCountFormatter.string(fromByteCount: Int64(store.cacheStats.allocatedBytes), countStyle: .file))
                    .atlasFont(.title2.weight(.semibold))
                Spacer()
                Text("\(store.cacheStats.count) 块").atlasFont(.caption).foregroundStyle(.secondary)
            }
            if store.cacheStats.count > 0 {
                Text("已保存缩放层级 Z\(store.cacheStats.minimumZoom)–Z\(store.cacheStats.maximumZoom)")
                    .atlasFont(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button { store.showCacheImporter = true } label: { Label("导入数据库", systemImage: "square.and.arrow.down") }
                Button { store.prepareCacheExport() } label: { Image(systemName: "square.and.arrow.up") }
                    .help("导出缓存数据库").accessibilityLabel("导出缓存数据库")
                    .disabled(store.cacheStats.count == 0)
            }.disabled(store.isLoading)
            Text("缓存数据库上限 8 GiB（含索引和可复用空间），只保存浏览过的范围和层级。导入合并数据库，达到上限时清理最旧条目。")
                .atlasFont(.caption2).foregroundStyle(.secondary)
            if store.mapMode != .offline {
                Text(store.onlineStatus).atlasFont(.caption)
                if store.fallbackTiles > 0 {
                    Text("已自动使用备用源。基础瓦片不包含完整速度、用途与历史状态；灰色代表未知，不能据此判断线路等级。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                }
                if let error = store.onlineError {
                    Text(error).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                Button { store.refreshViewport(force: true) } label: {
                    Label("更新当前视野", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).disabled(store.mapMode != .apple)
            }
            DisclosureGroup("地图数据与备用来源") {
                VStack(alignment: .leading, spacing: 10 * uiScale) {
                    if store.mapMode == .apple {
                        Label("当前 Z\(store.tileZoom) · 备用瓦片 \(store.fallbackTiles) 块",systemImage:"map")
                            .atlasFont(.caption.weight(.semibold))
                        if store.tileZoom < 12 {
                            Text(store.tileZoom < 8 ? "继续放大到 Z8 查看备用轨道，到 Z12 查看车站。" : "继续放大到 Z12 查看备用车站。")
                                .atlasFont(.caption).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    ForEach(store.sourceStates) { source in
                        VStack(alignment: .leading, spacing: 3 * uiScale) {
                            Text(source.name).atlasFont(.caption.weight(.medium))
                            Text(source.status).atlasFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    Text("地铁整线另查 Overpass。\n配色：官方表、Wikidata / Wikipedia、RMG 中文服务与 GitHub Pages、OSM。")
                        .atlasFont(.caption2).foregroundStyle(.secondary)
                    Text("远景可打开全国地铁概览或使用铁路离线包。备用源可能缺少速度等属性。")
                        .atlasFont(.caption2).foregroundStyle(.secondary)
                    Divider()
                    Text("OpenRailwayMap 兼容矢量服务").atlasFont(.caption)
                    TextField("https://…", text: $store.sourceDraft).textFieldStyle(.roundedBorder)
                    Button("填入默认地址（不改变暂停状态）") { store.sourceDraft = RailwayTileRepository.defaultSource }
                    Button("使用此服务") { store.applySource() }
                    Link("服务与缓存使用说明", destination: URL(string: "https://github.com/hiddewie/OpenRailwayMap-vector/blob/master/USAGE.md")!)
                        .atlasFont(.caption2)
                }.atlasPadding(.top, 8)
            }
            Divider()
            DisclosureGroup("兼容本地区域地图包") {
                VStack(alignment: .leading, spacing: 10 * uiScale) {
                    Text(store.dataset?.name ?? "尚无地图包").atlasFont(.caption)
                    HStack {
                        Button("导入 .railmap") { store.showImporter = true }
                        Button("导出") { store.prepareExport() }.disabled(store.dataset == nil)
                    }.disabled(store.isLoading)
                    Text("旧版上海区域包仍可使用；全国在线浏览独立加载数据。").atlasFont(.caption2).foregroundStyle(.secondary)
                }.atlasPadding(.top, 8)
            }
            if store.isLoading { ProgressView().atlasControlSize(.small) }
        }
    }
}

struct FeatureDetails: View {
    let item: RailwaySelection
    var body: some View { FeatureInspectorContent(item: item).id(item.id) }
}
