import MapKit
import RailwayCore
import SwiftUI

private struct MapControlFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct StatusContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

#if os(iOS)
private struct MobileMapFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
    static func measure(_ key: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: Self.self, value: [key: proxy.frame(in: .named("mobile-map-window"))])
        }.allowsHitTesting(false)
    }
}
#endif

private struct AtlasMapButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.railwayAccent.opacity(configuration.isPressed ? 0.18 : 0),
                        in:RoundedRectangle(cornerRadius:10,style:.continuous))
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.94 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration:0.11),value:configuration.isPressed)
    }
}

struct MapScreen: View {
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    var desktopPanels: DesktopPanelLayout.Resolved?
    var onToggleDesktopPanel: ((DesktopPanelSide) -> Void)?
    var onActivateDesktopPanel: ((DesktopPanelSide) -> Void)?
    #else
    var openExplorer: () -> Void
    var openSettings: () -> Void
    #endif
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var connectivity: Connectivity
    @EnvironmentObject private var configuration: ConfigurationStore
    @GestureState private var statusDrag = CGSize.zero
    @State private var controlFrames: [String: CGRect] = [:]
    @State private var statusContentHeight: CGFloat = 120
    @State private var visibility = MapControlVisibility()
    var body: some View {
        #if os(iOS)
        ZStack {
            GeometryReader { screen in
                mapCanvas.frame(width: screen.size.width, height: screen.size.height)
                    .background { MobileMapFrames.measure("canvas") }
            }
            .ignoresSafeArea()
            workspace
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    MobileMapLauncher(selectedMark: store.selection.flatMap { item in
                        let line = store.line(withID: item.id)
                        let model = FeatureInspectorModel(item: item, line: line, station: nil)
                        return model.lineMark ?? model.systemName
                    }, title: store.selection?.name ?? "探索铁道漫游", open: openExplorer)
                        // Leave MapKit's attribution accessible without shifting its camera center.
                        .padding(.bottom, store.mapMode == .apple ? 18 : 0)
                }
        }
        .coordinateSpace(name: "mobile-map-window")
        .onPreferenceChange(MobileMapFrames.self) { frames in
            guard let canvas = frames["canvas"], let controls = frames["controls"],
                  !canvas.isEmpty, !controls.isEmpty else { return }
            let safe = controls.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
            let right = max(0, canvas.width - safe.maxX)
            store.updateLineFitViewport(LineFitViewport(size: canvas.size,
                leftFloat: CGRect(x: 0, y: 0, width: max(0, safe.minX), height: canvas.height),
                rightFloat: CGRect(x: safe.maxX, y: 0, width: right, height: canvas.height),
                topInset: max(0, safe.minY), bottomInset: max(0, canvas.height - safe.maxY)))
        }
        #else
        workspace
        #endif
    }

    @ViewBuilder private var mapCanvas: some View {
        if store.mapMode == .apple {
            AppleRailwayMap(store: store)
        }
        else { OfflineRailwayMap() }
    }

    private var workspace: some View {
      GeometryReader { geometry in
        let statusFrame = isShowing(.status) ? statusLayout(size: geometry.size).frame : CGRect.zero
        let drawnStatus = statusFrame.height >= 68 * uiScale ? statusFrame : .zero
        #if os(macOS)
        let lineViewport = LineFitViewport(size: geometry.size,
            leftFloat: desktopPanels?.leftFloatingFrame ?? .zero, rightFloat: desktopPanels?.rightFloatingFrame ?? .zero,
            statusFrame: drawnStatus)
        #endif
        ZStack {
            #if os(macOS)
            mapCanvas
                .frame(width: geometry.size.width, height: geometry.size.height)
                .modifier(PanelLayoutProbe(id: "line-map-surface"))
                .background { if CommandLine.arguments.contains("--line-framing-check") { FramingEventSurface() } }
            #endif

            VStack {
                if isShowing(.toolbar) {
                    // Each plate draws its own glass behind these controls. A glass
                    // container around this row also composites the foreground symbols.
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 12 * uiScale) {
                            HStack(spacing: 4 * uiScale) {
                                #if os(macOS)
                                desktopPanelButton(.left)
                                mapButton("gearshape", title: "设置") { store.showSettings = true }
                                #else
                                mapButton("gearshape", title: "设置", action: openSettings)
                                    .accessibilityIdentifier("map-toolbar-settings")
                                #endif
                                mapButton("sparkles", title: "询问地图") {
                                    if assistant.context.isEmpty {
                                        assistant.focus(map: store, scope: store.selection == nil ? .region : .feature)
                                    }
                                    #if os(macOS)
                                    assistant.show(map: store)
                                    if assistant.settings.presentation == .window { openWindow(id: "railway-assistant") }
                                    #else
                                    store.showAssistant = true
                                    #endif
                                }.atlasMapActionID("ask-map")
                                #if os(macOS)
                                desktopPanelButton(.right)
                                #endif
                                visibilityMenu
                                mapButton("chevron.up", title: "收起顶部地图控件") {
                                    visibility.set(.toolbar, false)
                                }.atlasMapActionID("collapse-map-top")
                            }
                            .atlasMapControl(.toolbar, radius: 12 * uiScale)
                            if let focus = store.lineFocus, isShowing(.focus) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(focus.title).atlasFont(.caption.weight(.semibold)).lineLimit(2)
                                        if focus.directory && focus.offlineRow == nil { LoadDirectorySectionsButton(map: store).inspectionProbe("load-sections-open") }
                                        Button("恢复全图") { store.clearLineFocus() }
                                        Button { visibility.set(.focus, false) } label: { Image(systemName: "chevron.up") }
                                            .buttonStyle(.plain).accessibilityLabel("收起全线站序卡")
                                            .inspectionProbe("collapse-section-card")
                                    }
                                    if let status = focus.overviewStatus {
                                        Text(status).atlasFont(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    if let d=focus.offlineDrawing { ChinaRailOfflineStops(drawing:d,map:store) }
                                    #if !os(macOS)
                                    if let line = focus.inspectionDirectory {
                                        InspectionStationSequence(line: line, map: store, showsLoadButton: false).id(focus.revision)
                                    }
                                    if let note = focus.inspectionSummary, note != focus.overviewStatus {
                                        Text(note).atlasFont(.caption).fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: 236, alignment: .leading)
                                    }
                                    #endif
                                }
                                .padding(7)
                                .atlasMapControl(.focus, radius: 8)
                            } else if store.lineFocus != nil {
                                HStack(spacing: 8) {
                                    Button("显示全线站序卡") { visibility.set(.focus, true) }.buttonStyle(.plain)
                                    if store.lineFocus?.directory == true { LoadDirectorySectionsButton(map: store).inspectionProbe("load-sections-closed") }
                                }.padding(6).atlasMapControl(.focus, radius: 8)
                            }
                            #if !os(macOS)
                            if isShowing(.scale) { MapScaleView(width: geometry.size.width, height: geometry.size.height) }
                            #endif
                            if isShowing(.notice), store.activeBasemapNeedsNetwork && !connectivity.available {
                                Text(store.activeBasemapOfflineStatus).atlasFont(.caption).atlasPadding(8)
                                    .atlasMapControl(.notice, radius: 8 * uiScale).allowsHitTesting(false)
                            }
                        }
                        .background(measureControl("scale"))
                        Spacer(minLength: 8)
                        // 模式、缩放、全图合成一条竖向工具条，只留一层玻璃。
                        VStack(spacing: 0) {
                          if isShowing(.mode) {
                            mapMenu("map", title: "切换地图模式") {
                                ForEach(MapMode.allCases) { mode in
                                    Button { store.changeMode(mode) } label: {
                                        Label(mode.title, systemImage: store.mapMode == mode ? "checkmark" : mode.icon)
                                    }
                                }
                                Divider()
                                ForEach(BasemapStyle.allCases) { style in
                                    Button(style.title) {
                                        store.basemapStyle = style
                                        if store.mapMode != .apple { store.changeMode(.apple) }
                                    }
                                }
                                Divider()
                                Button(isShowing(.status) ? "隐藏状态卡" : "显示状态卡") {
                                    visibility.set(.status, !isShowing(.status))
                                }

                                Button("状态卡回到右上角") { store.statusOffset = .zero; visibility.set(.status, true) }
                            }
                            .atlasMapActionID("map-mode")
                            .help("全国在线 / 缓存 / 本地地图包")
                          }
                          if isShowing(.zoom) {
                            if isShowing(.mode) { Divider().atlasFrame(width: 20) }
                            mapButton("plus", title: "放大") { store.zoom(0.65) }.atlasMapActionID("map-zoom-in")
                            Divider().atlasFrame(width: 20)
                            mapButton("minus", title: "缩小") { store.zoom(1.55) }.atlasMapActionID("map-zoom-out")
                          }
                          if isShowing(.fit) {
                            if isShowing(.mode) || isShowing(.zoom) { Divider().atlasFrame(width: 20) }
                            mapButton("arrow.up.left.and.arrow.down.right", title: "显示全国 / 整个地图包") { store.fitDataset() }
                                .atlasMapActionID("map-fit")
                          }
                        }
                        .atlasMapControl(.mode, radius: 12 * uiScale)
                        .background(measureControl("navigation"))
                    }
                } else {
                    HStack {
                        mapButton("chevron.down", title: "显示顶部地图控件") {
                            visibility.set(.toolbar, true)
                        }
                        .atlasMapControl(.toolbar, radius: 12 * uiScale)
                        .atlasMapActionID("restore-map-top")
                        Spacer()
                    }
                }
                Spacer()
                if isShowing(.footer) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 9 * uiScale) {
                            #if os(macOS)
                            if isShowing(.scale) { MapScaleView(width: geometry.size.width, height: geometry.size.height) }
                            #endif
                        }
                        Spacer()
                        mapButton("chevron.down", title: "收起底部地图控件") {
                            visibility.set(.footer, false)
                        }
                        .atlasMapControl(.footer, radius: 12 * uiScale)
                        .atlasMapActionID("collapse-map-footer")
                    }
                    .background(measureControl("footer"))
                } else {
                    HStack {
                        Spacer()
                        mapButton("chevron.up", title: "显示底部地图控件") {
                            visibility.set(.footer, true)
                        }
                        .atlasMapControl(.footer, radius: 12 * uiScale)
                        .atlasMapActionID("restore-map-footer")
                    }
                }
            }
            #if os(iOS)
            .padding(.horizontal, 14).padding(.vertical, 6)
            #else
            .atlasPadding(20).atlasPadding(.bottom, store.mapMode == .apple ? 24 : 0)
            #endif
            #if os(macOS)
            if let panels = desktopPanels {
                if !panels.leftFloatingFrame.isEmpty {
                    let frame = panels.leftFloatingFrame
                    DesktopSidebarPanel(onRequestClose: { onToggleDesktopPanel?(.left) })
                        .frame(width: frame.width, height: frame.height)
                        .modifier(DesktopFloatingPanelSurface(
                            opacity: configuration.interfaceSettings.backgroundOpacity(store.panelBackgroundOpacity),
                            surfaceMode: configuration.interfaceSettings.surfaceMode))
                        .overlay(alignment: .trailing) {
                            DesktopPanelResizeHandle(side: .left, displayedWidth: frame.width) {
                                onActivateDesktopPanel?(.left)
                            }
                        }
                        .position(x: frame.midX, y: frame.midY)
                }
                if !panels.rightFloatingFrame.isEmpty {
                    let frame = panels.rightFloatingFrame
                    AtlasInspectorView(onRequestClose: {
                        if let onToggleDesktopPanel { onToggleDesktopPanel(.right) }
                        else { store.inspectorVisible = false }
                    })
                        .frame(width: frame.width, height: frame.height)
                        .modifier(DesktopFloatingPanelSurface(
                            opacity: configuration.interfaceSettings.backgroundOpacity(store.inspectorBackgroundOpacity),
                            surfaceMode: configuration.interfaceSettings.surfaceMode))
                        .overlay(alignment: .leading) {
                            DesktopPanelResizeHandle(side: .right, displayedWidth: frame.width) {
                                onActivateDesktopPanel?(.right)
                            }
                        }
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            #endif
            if !drawnStatus.isEmpty {
                statusCard(height: drawnStatus.height, viewport: geometry.size)
                    .frame(width: drawnStatus.width, height: drawnStatus.height)
                    #if os(macOS)
                    .atlasPanelDecoration(Color(nsColor:.windowBackgroundColor).opacity(0.88),
                        in: RoundedRectangle(cornerRadius:15 * uiScale,style:.continuous),
                        border:Color.primary.opacity(0.12))
                    #endif
                    .atlasMapControl(.status, radius: 15 * uiScale)
                    #if os(macOS)
                    .modifier(PanelLayoutProbe(id: "line-status-card"))
                    #endif
                    .position(x: drawnStatus.midX, y: drawnStatus.midY)
            }
            VStack {
                Spacer()
                if store.journeyPlayer.mode != nil {
                    if isShowing(.playback) {
                        #if os(iOS)
                        if store.journeyPlayer.mode == .train {
                            MobileRideBar(player: store.journeyPlayer, height: geometry.size.height * 0.30) {
                                visibility.set(.playback, false)
                            }.padding(.horizontal, 10).padding(.bottom, 6)
                        } else {
                            MapExperienceControls(player: store.journeyPlayer, onCollapse: { visibility.set(.playback,false) })
                                .frame(maxWidth:430).padding(.horizontal,10).padding(.bottom,6)
                        }
                        #else
                        MapExperienceControls(player: store.journeyPlayer, onCollapse: { visibility.set(.playback, false) })
                            .frame(maxWidth: max(380,490*store.windowScale)).padding(.horizontal, 12).padding(.bottom, 66)
                        #endif
                    } else {
                        Button {
                            visibility.set(.playback, true)
                        } label: {
                            Label("显示播放栏", systemImage: "chevron.up")
                                .atlasPadding(.horizontal, 12).atlasPadding(.vertical, 8).frame(minHeight:44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .atlasMapControl(.playback, radius: 12 * uiScale)
                        .atlasMapActionID("restore-map-player")
                        .padding(.bottom, 8)
                    }
                }
            }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        .coordinateSpace(name: "railwayMapControls")
        #if os(macOS)
        .onChange(of: lineViewport, initial: true) { _, value in store.updateLineFitViewport(value) }
        #else
        .background { MobileMapFrames.measure("controls") }
        #endif
        .onPreferenceChange(MapControlFrames.self) { if controlFrames != $0 { controlFrames = $0 } }
        .onPreferenceChange(StatusContentHeight.self) {
            // Keep a point-size baseline so increasing UI scale cannot hide
            // a short card using its previous, smaller measurement.
            let height = $0 / uiScale
            if height > 0 && statusContentHeight != height { statusContentHeight = height }
        }
      }
        #if os(macOS)
        .clipped()
        #endif
        .onChange(of: configuration.interfaceSettings.topControlsVisible) { _, _ in visibility.set(.toolbar, nil) }
        .onChange(of: configuration.interfaceSettings.bottomControlsVisible) { _, _ in visibility.set(.footer, nil) }
        .onChange(of: configuration.interfaceSettings.experienceControlsVisible) { _, _ in visibility.set(.playback, nil) }
        .onChange(of: store.statusVisible) { _, _ in visibility.set(.status, nil) }
    }

    private func isShowing(_ control: MapControl) -> Bool {
        let defaults = configuration.interfaceSettings
        let preferred = switch control {
        case .toolbar: defaults.topControlsVisible
        case .footer: defaults.bottomControlsVisible
        case .playback: defaults.experienceControlsVisible
        case .status: store.statusVisible
        default: true
        }
        return visibility.shows(control, byDefault: preferred)
    }

    private var visibilityMenu: some View {
        mapMenu("rectangle.3.group", title: "地图浮窗") {
            ForEach([MapControl.mode, .zoom, .fit, .scale, .counter, .legend, .focus, .notice, .status]) { control in
                Toggle(control.title, isOn: Binding(get: { isShowing(control) },
                                                    set: { visibility.set(control, $0) }))
            }
        }.help("暂时收起或恢复地图浮窗")
    }

    private func mapMenu<Items: View>(_ symbol: String, title: String, @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) { mapGlyph(symbol) }
            .menuStyle(.borderlessButton)
            .tint(.primary)
            .fixedSize()
            .accessibilityLabel(title)
    }

    private func statusLayout(size: CGSize, drag: CGSize? = nil) -> MapStatusLayout {
        let delta = drag ?? statusDrag
        var obstacles = Array(controlFrames.values)
        #if os(macOS)
        // Use the current resolved frames, not measurements from the previous
        // layout pass, when either panel changes between floating and docked.
        obstacles.append(contentsOf: desktopPanels?.floatingFrames ?? [])
        #endif
        return MapStatusLayout(viewport: size, desired: CGSize(width: 260 * uiScale, height: (statusContentHeight + 77) * uiScale),
                               scale: uiScale, offset: CGSize(width: store.statusOffset.width + delta.width,
                                                             height: store.statusOffset.height + delta.height),
                               obstacles: obstacles)
    }

    #if os(macOS)
    private func desktopPanelButton(_ side: DesktopPanelSide) -> some View {
        let requested = side == .left ? store.panelVisible : store.inspectorVisible
        let visible = side == .left ? (desktopPanels?.leftVisible ?? false) : (desktopPanels?.rightVisible ?? false)
        let title = requested && !visible
            ? "优先显示" + side.title + "（当前窗口空间不足）"
            : (visible ? "隐藏" : "显示") + side.title
        return mapButton(side == .left ? "sidebar.left" : "sidebar.right", title: title) {
            if let onToggleDesktopPanel { onToggleDesktopPanel(side) }
            else if side == .left { store.panelVisible.toggle() }
            else { store.inspectorVisible.toggle() }
        }
        .accessibilityValue(visible ? "已显示" : (requested ? "空间不足，暂时收起" : "已隐藏"))
        .atlasMapActionID(side == .left ? "toggle-left-panel" : "toggle-right-panel")
    }
    #endif

    private func measureControl(_ key: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: MapControlFrames.self, value: [key: proxy.frame(in: .named("railwayMapControls"))])
        }
    }

    private func statusCard(height: Double, viewport: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 7 * uiScale) {
            HStack {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                Text(store.activeName).atlasFont(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Button { visibility.set(.status, false) } label: {
                    Image(systemName: "xmark").atlasFont(.caption2).frame(width: 20, height: 20).contentShape(Rectangle())
                }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle()).buttonStyle(.plain)
                    .help("隐藏状态卡").accessibilityLabel("隐藏状态卡")
                    .accessibilityIdentifier("map-status-dismiss")
            }
            .frame(height: 44 * uiScale)
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($statusDrag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    let layout = statusLayout(size: viewport, drag: value.translation)
                    store.statusOffset = CGSize(width: layout.frame.minX - layout.anchor.x, height: layout.frame.minY - layout.anchor.y)
                })
            ScrollView(.vertical) {
                statusDetails
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: StatusContentHeight.self, value: proxy.size.height)
                    })
            }
            .frame(height: max(0, height - 77 * uiScale))
        }.atlasPadding(13)
    }

    private var statusDetails: some View {
        VStack(alignment: .leading, spacing: 7 * uiScale) {
            Text(store.mapMode == .offline ? "本地矢量地图" : store.onlineStatus).atlasFont(.caption2).foregroundStyle(.secondary)
            if isShowing(.counter) {
                HStack(spacing: 5 * uiScale) {
                    Image(systemName: store.mapMode.icon)
                    if store.displayZoom<10 && store.visibleStations.isEmpty && store.automaticDetail && store.mapMode != .offline {
                        Text("\(store.visibleLines.count + store.overviewSegments) 区段 · 放大查看车站").monospacedDigit()
                    } else {
                        Text("\(store.visibleLines.count + store.overviewSegments) 区段 · \(store.visibleStations.count) 车站").monospacedDigit()
                    }
                    if store.mapMode != .apple {
                        Text(store.mapMode == .cached ? "· 缓存铁路" : "· 本地地图包").foregroundStyle(.secondary)
                    }
                }.atlasFont(.caption2)
            }
            if store.mapMode != .offline && (store.overviewSegments>0 || store.stationSnapshotCount>0) {
                Text(store.overviewSegments>0 ? (store.stationSnapshotCount>0 ? "含铁路概览和本地车站" : "含本地铁路概览") : "含本地车站快照").atlasFont(.caption2).foregroundStyle(.secondary)
            }
            if store.mapMode != .offline && store.showsNationalMetroOverview
                && store.displayZoom < 8 && store.categories.contains(.urban) {
                Text(store.nationalMetroStatus).atlasFont(.caption2).foregroundStyle(.secondary)
            }
            if store.mapMode != .offline && store.tileZoom >= 10 {
                HStack(spacing: 5 * uiScale) {
                    if store.metroLoading { ProgressView().atlasControlSize(.mini) }
                    Text(store.metroStatus).atlasFont(.caption2).foregroundStyle(.secondary)
                }
            }
            if store.onlineLoading && store.mapMode == .apple {
                ProgressView(value: Double(store.tilesReady), total: Double(max(1, store.tilesExpected)))
            }
            if store.mapMode != .offline && (store.failedTiles > 0 || store.onlineError != nil || store.metroNeedsRetry) {
                HStack {
                    Label(store.mapMode == .cached ? "部分层级未缓存" : store.railAccessPaused ? "主图源拒绝访问 · 已保留可用资料" : "部分数据待补齐", systemImage: "exclamationmark.circle")
                        .atlasFont(.caption2).foregroundStyle(.orange)
                    Spacer()
                    if store.mapMode == .apple && (!store.railAccessPaused || store.metroNeedsRetry) { Button("重试") { store.retryViewport() }.atlasFont(.caption2) }
                }
            }
            if store.showsMetroPreview { Text("南昌整线预览 · 联网后更新").atlasFont(.caption2).foregroundStyle(.secondary) }
            if store.fallbackTiles > 0 { Text("备用源已启用，保留已知线路属性").atlasFont(.caption2).foregroundStyle(.secondary) }
        }
    }

    private func mapButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { mapGlyph(symbol) }
            .buttonStyle(AtlasMapButtonStyle())
            .accessibilityLabel(title)
            .help(title)
    }

    private func mapGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            #if os(iOS)
            .font(.system(size: 17 * min(store.controlScale, 1.3), weight: .medium))
            .foregroundStyle(Color(uiColor: .label))
            .shadow(color: Color(uiColor: .systemBackground).opacity(0.85), radius: 1)
            .frame(width: max(44, 36 * store.controlScale), height: max(44, 36 * store.controlScale))
            #else
            .font(.system(size:15*store.controlScale,weight:.medium))
            .foregroundStyle(.primary).frame(width:max(24,32*store.controlScale),height:max(24,32*store.controlScale))
            #endif
            .contentShape(Rectangle())
    }
}

struct OfflineRailwayMap: View {
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    @Environment(\.colorScheme) private var scheme
    @GestureState private var drag = CGSize.zero
    @GestureState private var magnification = 1.0
    @State private var painted = PaintedFeatures()

    private final class PaintedFeatures {
        struct Dot {
            let station: RailStation
            let center: CGPoint
            let style: StationAppearance
            let member, dimmed: Bool
            var label: CGRect?
        }
        var dots: [Dot] = []
        var layouts: [StationLayout] = []
        var projection: RailProjection?
        var revision = -1
    }

    var body: some View {
        GeometryReader { geometry in
            let projection = RailProjection(region: store.region, size: geometry.size, drag: drag, magnification: magnification)
            Canvas { context, size in
                let background = scheme == .dark ? Color(red: 0.09, green: 0.12, blue: 0.15) : Color.railwayCanvas
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(background))
                drawGrid(context: &context, size: size, projection: projection)
                if store.mapMode == .cached && store.region.span.longitudeDelta > 2 && store.showsLabels {
                    for city in AtlasPlace.presets {
                        let point = projection.screen(city.coordinate)
                        guard CGRect(origin: .zero, size: size).contains(point) else { continue }
                        context.draw(Text(city.name).atlasFont(.system(size: 11), scale: uiScale).foregroundStyle(.secondary),
                                     at: CGPoint(x: point.x + 5, y: point.y - 10), anchor: .leading)
                    }
                }
                let zoom = RailDisplayPolicy.zoom(longitudeSpan: projection.visibleRegion.span.longitudeDelta, width: size.width)
                if store.basemapDarkness > 0 {
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(store.basemapDarkness)))
                }
                let details = store.stationLayouts(in: projection.visibleBounds, zoom: zoom)
                for kind in [StationLayoutKind.outline, .concourse] {
                    for feature in details where feature.kind == kind {
                        feature.draw(&context, projection: projection, dark: scheme == .dark)
                    }
                }
                for group in store.historyMapActive ? [] : store.renderGroups {
                    let path = Path(group.path).applying(projection.transform)
                    draw(path, appearance: group.appearance, context: &context)
                }
                for feature in details where feature.kind == .platform || feature.kind == .passage || feature.kind == .entrance {
                    feature.draw(&context, projection: projection, dark: scheme == .dark)
                }
                let focus = store.historyMapActive ? nil : store.lineFocus
                if let focus {
                    context.fill(Path(CGRect(origin:.zero,size:size)), with:.color(background.opacity(0.75)))
                    var path = Path()
                    for part in focus.paths {
                        guard let first = part.first else { continue }
                        path.move(to: projection.screen(first))
                        for p in part.dropFirst() { path.addLine(to: projection.screen(p)) }
                    }
                    context.stroke(path, with:.color(.white), style:StrokeStyle(lineWidth:7,lineCap:.round,lineJoin:.round))
                    context.stroke(path, with:.color((focus.pathColor ?? store.renderSettings.focusInk).tint), style:StrokeStyle(lineWidth:4.4,lineCap:.round,lineJoin:.round))
                    for layer in focus.inspectionLayers {
                        var ink = Path()
                        for part in layer.parts {
                            guard let first = part.first else { continue }
                            ink.move(to: projection.screen(first))
                            for point in part.dropFirst() { ink.addLine(to: projection.screen(point)) }
                        }
                        let style = layer.stroke
                        context.stroke(ink, with: .color(.white), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        context.stroke(ink, with: .color(style.color.tint), style: StrokeStyle(lineWidth: style.width,
                                       lineCap: style.dash.isEmpty ? .round : .butt, lineJoin: .round, dash: style.dash.map { CGFloat($0) }))
                    }
                    let groups = Dictionary(grouping: store.focusedLines(focus), by: store.appearance)
                    let styled = groups.map { appearance, lines in
                        var track = Path()
                        for line in lines { addLine(line, to: &track, projection: projection) }
                        return (appearance, track)
                    }
                    for (_, track) in styled {
                        context.stroke(track, with:.color(.white), style:StrokeStyle(lineWidth:7,lineCap:.round,lineJoin:.round))
                    }
                    for (appearance, track) in styled {
                        draw(track, appearance: appearance, context: &context, focused: true)
                    }
                }
                let numbers = store.layoutLabels(in: projection.visibleBounds, zoom: zoom,
                    screen: CGRect(origin: .zero, size: size), project: projection.screen)
                for number in numbers {
                    var context = context
                    if focus != nil { context.opacity = 0.25 }
                    if number.kind != .platform {
                        let ink = number.kind.ink(dark: scheme == .dark)
                        if let start = number.leaderStart {
                            var leader = Path()
                            leader.move(to: start)
                            leader.addLine(to: number.point)
                            context.stroke(leader, with: .color(ink), lineWidth: uiScale)
                        }
                        let circle = Path(ellipseIn: number.frame)
                        context.fill(circle, with: .color(scheme == .dark ? Color(red: 0.10, green: 0.13, blue: 0.18) : .white))
                        context.stroke(circle, with: .color(ink), lineWidth: 1.5 * uiScale)
                        let text = Text(verbatim: number.text).font(.system(size: 10 * uiScale, weight: .bold).monospacedDigit()).foregroundStyle(ink)
                        context.draw(context.resolve(text), at: number.point)
                        continue
                    }
                    let ink: Color = scheme == .dark ? .white : Color(red: 0.05, green: 0.20, blue: 0.19)
                    let glyph = Text(verbatim: number.text).font(.system(size: 11 * uiScale, weight: .semibold).monospacedDigit())
                    let edge = context.resolve(glyph.foregroundStyle(scheme == .dark ? Color.black : Color.white))
                    for offset in [CGPoint(x: 0, y: 1), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0)] {
                        context.draw(edge, at: CGPoint(x: number.point.x + offset.x, y: number.point.y + offset.y))
                    }
                    context.draw(context.resolve(glyph.foregroundStyle(ink)), at: number.point)
                }
                var labels = numbers.map(\.frame)
                var dots: [PaintedFeatures.Dot] = []
                let stations = (store.historyMapActive ? [] : store.visibleStations).sorted {
                    if let focus, focus.includes($0) != focus.includes($1) { return focus.includes($0) }
                    return ($0.id == store.selection?.id ? 0 : 1) < ($1.id == store.selection?.id ? 0 : 1)
                }
                for station in stations {
                    var context = context
                    let member = focus?.includes(station) == true
                    if focus != nil && !member { context.opacity = 0.25 }
                    let point = projection.screen(station.coordinate)
                    guard CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20).contains(point) else { continue }
                    let selected = station.id == store.selection?.id
                    let style = store.stationAppearance(station)
                    let radius = style.radius
                    dots.append(.init(station: station, center: point, style: style, member: member, dimmed: focus != nil && !member))
                    let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                    context.fill(dot, with: .color(style.filled ? style.colors[0].tint : background))
                    for (index, color) in style.colors.enumerated() {
                        var arc = Path()
                        arc.addArc(center: point, radius: radius - style.ringWidth / 2,
                                   startAngle: .degrees(Double(index) / Double(style.colors.count) * 360),
                                   endAngle: .degrees(Double(index + 1) / Double(style.colors.count) * 360), clockwise: false)
                        context.stroke(arc, with: .color(color.tint), lineWidth: style.ringWidth)
                    }
                    if style.doubleRing {
                        let inner = Path(ellipseIn: CGRect(x: point.x - radius * 0.45, y: point.y - radius * 0.45,
                                                         width: radius * 0.9, height: radius * 0.9))
                        context.stroke(inner, with: .color(style.filled ? .white : .secondary), lineWidth: style.ringWidth * 0.5)
                    }
                    guard store.showsLabels && (member || RailDisplayPolicy.labelVisible(station, zoom: store.displayZoom) || selected) else { continue }
                    let text = context.resolve(Text(station.name)
                        .atlasFont(StationLabelStyle.font(style.kind, selected: selected), scale: uiScale)
                        .foregroundStyle(scheme == .dark ? Color.white.opacity(0.85) : Color(red: 0.21, green: 0.28, blue: 0.30)))
                    let textSize = text.measure(in: CGSize(width: 180 * uiScale, height: 24 * uiScale))
                    let width=textSize.width+8*uiScale, gap=radius+3*uiScale
                    let positions=[point.x+gap,point.x-gap-width]
                    let bounds=CGRect(origin:.zero,size:size)
                    guard let rect=positions.map({CGRect(x:$0,y:point.y-11*uiScale,width:width,height:22*uiScale)})
                        .first(where:{ candidate in bounds.contains(candidate) &&
                            !labels.contains(where:{$0.intersects(candidate.insetBy(dx:-3,dy:-2))}) }) else{continue}
                    labels.append(rect)
                    dots[dots.count-1].label = CGRect(x: rect.minX + 4*uiScale, y: rect.midY-textSize.height/2,
                                                     width: textSize.width, height: textSize.height)
                    context.draw(text, at: CGPoint(x: rect.minX + 4 * uiScale, y: rect.midY), anchor: .leading)
                }
                painted.dots = dots
                painted.layouts = details
                painted.projection = projection
                painted.revision = store.renderRevision
                for line in store.experienceLines {
                    var context = context
                    if focus != nil { context.opacity = 0.25 }
                    guard let first = line.coordinates.first else { continue }
                    var path = Path()
                    path.move(to: projection.screen(first))
                    for p in line.coordinates.dropFirst() { path.addLine(to: projection.screen(p)) }
                    let color = (line.colour.flatMap(RailColor.init) ?? store.renderSettings.focusInk).tint
                    context.stroke(path, with: .color(color.opacity(line.reference ? 0.5 : 1)), style: StrokeStyle(lineWidth: line.reference || line.uncertain ? 2 : 4,
                        lineCap: .round, dash: line.uncertain ? [4, 5] : []))
                }
                if let place = store.ridePlace {
                    let p = projection.screen(.init(place.lat,place.lon))
                    context.draw(Text(Image(systemName:"mappin.circle.fill")).foregroundColor(.teal), at:p)
                    context.draw(Text(place.name).font(.caption).foregroundColor(.primary),
                                 at:CGPoint(x:p.x+10,y:p.y), anchor:.leading)
                }
                if let point = store.experienceMarker {
                    let p = projection.screen(point)
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32)), with: .color(store.renderSettings.focusInk.tint))
                    context.draw(Text(Image(systemName: "tram.fill")).font(.system(size: 18)).foregroundColor(.white), at: p)
                }
            }
            .overlay { CanvasTapSurface { point, touch in selectNearest(point, projection: projection, touch: touch) } }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onChanged { value in
                        store.releaseLineFit()
                        store.journeyPlayer.userPanned()
                        let next = RailProjection(region: store.region, size: geometry.size, drag: value.translation)
                        store.rebuildVisible(in: next.visibleBounds)
                    }
                    .onEnded { value in
                        let next = RailProjection(region: store.region, size: geometry.size, drag: value.translation)
                        store.viewportChanged(next.visibleRegion, width: geometry.size.width, height: geometry.size.height)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($magnification) { value, state, _ in
                        if !store.journeyPlayer.holdsZoom { state = value.magnification }
                    }
                    .onChanged { value in
                        guard !store.journeyPlayer.holdsZoom else { return }
                        store.releaseLineFit()
                        let next = RailProjection(region: store.region, size: geometry.size, magnification: value.magnification)
                        store.rebuildVisible(in: next.visibleBounds)
                    }
                    .onEnded { value in store.zoom(1 / value.magnification) }
            )
            .accessibilityLabel("离线铁路地图。可以拖动、捏合缩放，也可使用放大缩小按钮。")
            .task(id: geometry.size) {
                store.viewportChanged(store.region, width: geometry.size.width, height: geometry.size.height)
            }
        }
    }

    private func draw(_ path: Path, appearance: RailAppearance, context: inout GraphicsContext, focused: Bool = false) {
        let strokes = focused ? appearance.focusStrokes(zoom: store.displayZoom, settings: store.renderSettings) :
            appearance.strokes(zoom: store.displayZoom, settings: store.renderSettings)
        for stroke in strokes {
            context.stroke(path, with: .color(stroke.color.tint),
                           style: StrokeStyle(lineWidth: stroke.width,
                                              lineCap: stroke.dash.isEmpty ? .round : .butt, lineJoin: .round,
                                              dash: stroke.dash.map { CGFloat($0) }, dashPhase: CGFloat(stroke.phase)))
        }
    }

    private func addLine(_ line: RailLine, to path: inout Path, projection: RailProjection) {
        guard let first = line.coordinates.first else { return }
        path.move(to: projection.screen(first))
        for coordinate in line.coordinates.dropFirst() { path.addLine(to: projection.screen(coordinate)) }
    }

    private func drawGrid(context: inout GraphicsContext, size: CGSize, projection: RailProjection) {
        let spacing: CGFloat = 80
        let origin = projection.screen(Coordinate(0, 0))
        var grid = Path()
        for x in stride(from: origin.x.truncatingRemainder(dividingBy: spacing), to: size.width, by: spacing) {
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for y in stride(from: origin.y.truncatingRemainder(dividingBy: spacing), to: size.height, by: spacing) {
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(.secondary.opacity(0.07)), lineWidth: 0.6)
    }

    private func selectNearest(_ point: CGPoint, projection: RailProjection, touch: Bool) {
        guard !store.historyMapActive, painted.revision == store.renderRevision, let frame = painted.projection,
              frame.size == projection.size, frame.units == projection.units,
              frame.center.x == projection.center.x, frame.center.y == projection.center.y else { return }
        let zoom = RailDisplayPolicy.zoom(longitudeSpan: projection.visibleRegion.span.longitudeDelta,
                                          width: projection.size.width)
        var hit = MapFeatureHit(point, zoom: zoom, touch: touch)
        for dot in painted.dots {
            hit.station(dot.station, at: dot.center, style: dot.style, label: dot.label, focused: dot.member, dimmed: dot.dimmed)
        }
        if case .station(let station) = hit.feature { store.select(RailwayMapStore.item(station)); return }
        do {
            for layout in painted.layouts {
                hit.layout(layout, pointRadius: layout.kind == .entrance ? 3 : 5, project: projection.screen)
            }
            for line in store.hitLines {
                for segment in store.clippedGeometry[line.id] ?? [] {
                    guard let first = segment.first else { continue }
                    var previous = projection.screen(first)
                    for coordinate in segment.dropFirst() {
                        let next = projection.screen(coordinate)
                        hit.line(line, distance: MapFeatureHit.distance(point, previous, next))
                        previous = next
                    }
                }
            }
        }
        switch hit.feature {
        case .line(let line):
            let c=MKMapPoint(x:projection.center.x+(point.x-projection.size.width/2)*projection.units,
                             y:projection.center.y+(point.y-projection.size.height/2)*projection.units).coordinate
            store.inspectTrack(line,at:Coordinate(c.latitude,c.longitude))
        case .layout(let layout): store.selection = layout.selection
        default: store.clearLineFocus()
        }
    }
}

struct RailProjection {
    let center: MKMapPoint
    let size: CGSize
    let units: Double

    init(region: MKCoordinateRegion, size: CGSize, drag: CGSize = .zero, magnification: Double = 1) {
        self.size = size
        let bounds = MapBounds(region: region)
        let nw = Coordinate(bounds.north, bounds.west).mapPoint
        let se = Coordinate(bounds.south, bounds.east).mapPoint
        units = max(se.x - nw.x, 1) / max(size.width, 1) > max(se.y - nw.y, 1) / max(size.height, 1)
            ? max(se.x - nw.x, 1) / max(size.width, 1) / magnification
            : max(se.y - nw.y, 1) / max(size.height, 1) / magnification
        let origin = MKMapPoint(region.center)
        center = MKMapPoint(x: origin.x - drag.width * units, y: origin.y - drag.height * units)
    }

    func screen(_ coordinate: Coordinate) -> CGPoint {
        let point = coordinate.mapPoint
        return CGPoint(x: (point.x - center.x) / units + size.width / 2,
                       y: (point.y - center.y) / units + size.height / 2)
    }

    var transform: CGAffineTransform {
        CGAffineTransform(a: 1 / units, b: 0, c: 0, d: 1 / units,
                          tx: size.width / 2 - center.x / units, ty: size.height / 2 - center.y / units)
    }

    var visibleBounds: MapBounds {
        let nw = MKMapPoint(x: max(0, center.x - size.width * units / 2),
                            y: max(0, center.y - size.height * units / 2)).coordinate
        let se = MKMapPoint(x: min(MKMapSize.world.width, center.x + size.width * units / 2),
                            y: min(MKMapSize.world.height, center.y + size.height * units / 2)).coordinate
        return MapBounds(south: max(-85, se.latitude), west: nw.longitude, north: min(85, nw.latitude), east: se.longitude)
    }

    var visibleRegion: MKCoordinateRegion {
        let nw = MKMapPoint(x: center.x - size.width * units / 2, y: center.y - size.height * units / 2).coordinate
        let se = MKMapPoint(x: center.x + size.width * units / 2, y: center.y + size.height * units / 2).coordinate
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: max(-80, min(80, center.coordinate.latitude)),
                                           longitude: center.coordinate.longitude),
            span: MKCoordinateSpan(latitudeDelta: min(100, abs(nw.latitude - se.latitude)),
                                   longitudeDelta: min(200, abs(nw.longitude - se.longitude)))
        )
    }
}
