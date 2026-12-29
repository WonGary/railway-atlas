import RailwayCore
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Drop-in content for the existing inspector's vertical ScrollView.
/// The host owns panel sizing; this view also fits a 200pt panel with its padding.
struct FeatureInspectorContent: View {
    #if os(iOS)
    @EnvironmentObject private var configuration: ConfigurationStore
    #endif
    @Environment(\.atlasUIScale) private var uiScale
    @EnvironmentObject private var store: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var showsInformation = false
    #if os(macOS)
    @State private var showsBoard = false
    #else
    @State private var showsFeatureAssistant = false
    @State private var showsStationDirectory = false
    @State private var returnToTrainMap = false
    @State private var stationPostcard: RailJourney?
    @State private var showStationPostcard = false
    private var stationBoardInitialDate: Date {
        #if os(iOS) && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--station-board-ui"), arguments.contains("--ui-smoke"),
           let date = ISO8601DateFormatter().date(from: "2026-11-26T12:00:00+08:00") {
            return date
        }
        #endif
        return .now
    }
    #endif
    @State private var showsRawFields = false
    let item: RailwaySelection

    var body: some View {
        let model = FeatureInspectorModel(
            item: item,
            line: store.line(withID: item.id),
            station: store.station(withID: item.id),
            interchange: store.interchange(forStationID: item.id)
        )
        VStack(alignment: .leading, spacing: 12 * uiScale) {
            heading(model)
                .padding(10)
                .background(Color.railwayAccent.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
            if model.isStation {
                CorridorStationView(item:item).id(item.id)
                StationOperationsPanel(item:item).id(item.id)
                StationActionLayout(spacing: 6 * uiScale) { stationActions }
                    .buttonStyle(.bordered)
                if !["subway", "tram", "light_rail", "monorail"].contains(model.tags["station"] ?? model.tags["railway"] ?? "") {
                    let name = model.tags["name:zh-Hans"] ?? model.tags["name:zh"] ?? model.name
                    #if os(macOS)
                    Button { showsBoard.toggle() } label: {
                        HStack(spacing: 6 * uiScale) {
                            Image(systemName: showsBoard ? "chevron.down" : "chevron.right")
                                .accessibilityHidden(true)
                            Text("车站经由与车次")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3 * uiScale)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsBoard ? "已展开" : "已收起")
                    .accessibilityIdentifier("station-directory-disclosure")
                    .inspectionProbe("station-directory-disclosure/\(item.id)")
                    if showsBoard { StationInspectorBoard(name: name) }
                    #else
                    Button {
                        showsStationDirectory = true
                    } label: {
                        Label("全线站点与本站车次", systemImage: "list.bullet.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("open-station-directory")
                    .sheet(isPresented: $showsStationDirectory, onDismiss: {
                        if returnToTrainMap {
                            returnToTrainMap = false
                            NotificationCenter.default.post(name: .railGameDidOpenMap, object: nil)
                        }
                        if let draft = stationPostcard {
                            store.journeyWorkspace.makePostcard(draft)
                            stationPostcard = nil
                            showStationPostcard = true
                        }
                    }) {
                        StationTravelDirectory(name: name, initialDate: stationBoardInitialDate, showLine: { line in
                            store.focusDirectoryLine(line.title, names: line.stops.map(\.name), fit: true, inspection: line)
                            returnToTrainMap = true
                            showsStationDirectory = false
                        }, postcard: { draft in
                            stationPostcard = draft
                            showsStationDirectory = false
                        }) { timetable, track in
                            try store.journeyPlayer.start(timetable, route: track)
                            returnToTrainMap = true
                            showsStationDirectory = false
                        }
                        .atlasMapSheet(mode: configuration.interfaceSettings.surfaceMode,
                                      opacity: configuration.interfaceSettings.backgroundOpacity(configuration.interfaceSettings.stationBoardOpacity))
                    }
                    .sheet(isPresented: $showStationPostcard) {
                        ExperienceRootView(model: store.journeyWorkspace, map: store)
                    }
                    #endif
                }
            }
            Divider()
            if let id = store.lineFocus?.directionID, let entry = store.directions.entries[id] {
                MetroDirectionInspector(entry: entry)
                Divider()
            } else if let focus = store.lineFocus, focus.routeKey != nil, !focus.paths.isEmpty {
                FeatureInspectorText(value: "已显示线路走向。这个方向暂无详细站序。", font: .caption)
            }
            essentials(model)
            if !model.isStation && !store.trackNotice.isEmpty {
                Text(store.trackNotice).font(.caption).foregroundStyle(.secondary)
                ForEach(store.nearbyTracks) { row in
                    Button {
                        store.inspectTrack(row,at:item.coordinate)
                    } label: {
                        Text(nearbyTitle(row))
                    }.buttonStyle(.bordered)
                }
                ForEach(store.discoveredRoutes) { route in
                    Button { store.focusRelation(route) } label: {
                        Text((["railway","tracks"].contains(route.tags["route"] ?? "") ? "线路 · " : "列车 · ")+route.name)
                    }.buttonStyle(.bordered)
                }
            }
            routeSection(model)
            if let route = store.routeProfileRoute, store.lineFocus?.relationID == route.id, store.lineFocus?.directionID == nil {
                GlobalRouteProfileInspector(route: route, store: store).id(route.id)
                Divider()
            }
            interchangeSection(model)
            if !model.countries.isEmpty {
                ForEach(model.countries) { country in
                    FeatureInspectorFact(title: country.title, value: country.displayValue)
                }
            }
            actions(model)
            Divider()
            rawFields(model)
        }
        .atlasPadding(10)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        .accessibilityIdentifier("feature-inspector-content")
        #else
        .sheet(isPresented: $showsFeatureAssistant) {
            AtlasAssistantView()
                .atlasMapSheet(mode: configuration.interfaceSettings.surfaceMode,
                               opacity: configuration.interfaceSettings.backgroundOpacity(store.inspectorBackgroundOpacity))
                .presentationDragIndicator(.visible)
        }
        #endif
    }

    private func heading(_ model: FeatureInspectorModel) -> some View {
        VStack(alignment: .leading, spacing: 5 * uiScale) {
            if let label = model.lineMark {
                HStack(spacing: 7) {
                    OperatorGlyph(name: label, prominent: true)
                    Text("线路 · " + label).atlasFont(.subheadline.weight(.semibold))
                }
            }
            if let network = model.systemName {
                if !model.isStation, let ref = FeatureInspectorModel.nonempty(model.tags["ref"]),
                   ref.count <= 8, let colour = model.featureColor {
                    let badge = HStack(spacing:4) {
                        FeatureInspectorSwatch(color:colour)
                        Text(ref).atlasFont(.subheadline.weight(.bold))
                    }
                    .padding(5).background(.background,in:RoundedRectangle(cornerRadius:7))
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:6) {
                            OperatorStamp(name:network).fixedSize(horizontal:true,vertical:true)
                            Spacer(minLength:0)
                            badge.fixedSize()
                        }
                        VStack(alignment:.leading,spacing:5) {
                            OperatorStamp(name:network)
                            badge
                        }
                    }
                } else {
                    OperatorStamp(name:network)
                }
            }
            FeatureInspectorText(value: model.name, font: .system(size: 17, weight: .semibold))
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            if !model.subtitle.isEmpty {
                FeatureInspectorText(value: model.subtitle, font: .caption)
                    .foregroundStyle(.secondary)
            }
            // A separate, bounded row keeps the name readable at minimum width.
            HStack(spacing: 2 * uiScale) {
                Button { store.toggleFavorite(item.id) } label: {
                    toolbarIcon(store.isFavorite(item) ? "star.fill" : "star")
                        .foregroundStyle(.orange)
                }
                .accessibilityLabel(store.isFavorite(item) ? "取消收藏" : "收藏")
                .help(store.isFavorite(item) ? "取消收藏" : "收藏")
                .accessibilityIdentifier("feature-inspector-favorite")
                Button { showsInformation.toggle() } label: {
                    toolbarIcon("questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("查看关联依据、数据说明与来源")
                .help("关联依据、数据缺失、坐标纠偏与来源")
                .accessibilityIdentifier("feature-inspector-information")
                .popover(isPresented: $showsInformation, arrowEdge: .leading) {
                    information(model)
                        .presentationCompactAdaptation(.popover)
                }
                Spacer(minLength: 0)
                Button { store.selection = nil } label: {
                    toolbarIcon("xmark")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("关闭详情")
                .help("关闭详情")
            }
            .buttonStyle(.plain)
        }
    }

    private func toolbarIcon(_ name: String) -> some View {
        Image(systemName: name)
            .atlasFont(.system(size: 13))
            .frame(width: max(24, 22 * uiScale), height: max(24, 24 * uiScale))
            .contentShape(Rectangle())
    }

    private func essentials(_ model: FeatureInspectorModel) -> some View {
        VStack(alignment: .leading, spacing: 10 * uiScale) {
            VStack(alignment: .leading, spacing: 2 * uiScale) {
                Label("最高标注速度",systemImage:"speedometer").atlasFont(.caption2)
                    .foregroundStyle(.secondary)
                // Text can wrap the unit, unlike an intrinsic-width metric HStack.
                (
                    Text(verbatim: model.speedText)
                        .atlasFont(.system(size: model.speed == nil ? 14 : 23, weight: .semibold).monospacedDigit(),
                                   scale: uiScale)
                    + Text(model.speed == nil ? "" : " km/h")
                        .atlasFont(.caption, scale: uiScale)
                )
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .padding(10).background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment: .leading, spacing: 3 * uiScale) {
                Label(model.usesRouteOperators ? "所属线路运营方" : "运营方",systemImage:"building.2.fill").atlasFont(.caption2)
                    .foregroundStyle(.secondary)
                if model.operators.isEmpty {
                    FeatureInspectorText(value:"未标注",font:.subheadline)
                } else {
                    ForEach(model.operators,id:\.self) { company in
                        OperatorStamp(name:company,prominent:false)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .textSelection(.enabled)
                    }
                }
                if let mark = model.operatorMark {
                    FeatureInspectorText(value: "标记 · \(mark)", font: .caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .padding(10).background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:10))
        }
    }

    private func nearbyTitle(_ row:RailLine)->String {
        let speed = row.tags["maxspeed"].map { "限速 "+$0 } ?? "未标限速"
        return "\(row.name) · \(speed) · \(row.id)"
    }

    private func routeSection(_ model: FeatureInspectorModel) -> some View {
        let knownRelations = Set(model.routes.map(\.id))
        let profileRelations = model.isStation ? [] : RailRouteProfileRelations.decode(tags: model.tags).filter { !knownRelations.contains($0.id) }
        return VStack(alignment: .leading, spacing: 6 * uiScale) {
            FeatureInspectorText(value: model.interchange != nil ? "换乘关联线路" : model.featureColor != nil ? "要素标注色" :
                                    (model.isStation ? "关联线路" : "所属线路"), font: .caption2)
                .foregroundStyle(.secondary)
            if let id = model.item.osmReference, model.isStation,
               let directions = store.directions.byStop[id] {
                ForEach(directions.filter { d in
                    !(model.interchange?.documentedRoutes ?? model.routes).contains { $0.id == d.id }
                }) { direction in focusButton(direction.route, compact: false) }
            }
            if model.isStation {
                ForEach(ChinaRailOffline.members(item.name,at:item.coordinate)){row in
                    Button(row.name+" · 离线全览"){store.focusOffline(row)}.font(.caption)
                }
            }
            if !model.isStation,let f=store.lineFocus,f.featureID==item.id,let row=f.offlineRow,let d=f.offlineDrawing {
                FeatureInspectorText(value:row.name,font:.subheadline.weight(.semibold))
                ChinaRailOfflineStops(drawing:d,map:store,expanded:true)
            }
            if !model.isStation, let focus = store.lineFocus, focus.featureID == item.id,
               let line = focus.inspectionDirectory {
                FeatureInspectorText(value: line.title, font: .subheadline.weight(.semibold))
                InspectionStationSequence(line: line, map: store)
            }
            if let group = model.interchange {
                ForEach(group.documentedRoutes, id: \.visibilityKey) { route in
                    focusButton(route, compact: true)
                }
                if !group.possibleRoutes.isEmpty {
                    FeatureInspectorText(value: "同名邻近站 · 换乘待核实", font: .caption2)
                        .foregroundStyle(.secondary)
                    ForEach(group.possibleRoutes, id: \.visibilityKey) { route in
                        focusButton(route, compact: true)
                    }
                }
            } else if !model.routes.isEmpty {
                // Do not truncate to the first four routes or join by route name.
                ForEach(Array(model.routes.enumerated()), id: \.offset) { _, route in
                    focusButton(route, compact: false)
                }
            } else if let color = model.featureColor {
                HStack(alignment: .top, spacing: 7 * uiScale) {
                    FeatureInspectorSwatch(color: color)
                    FeatureInspectorText(value: color.hex, font: .caption.monospaced())
                        .textSelection(.enabled)
                }
            } else if store.trackNotice.isEmpty && profileRelations.isEmpty && store.directions.byStop[model.item.osmReference ?? ""] == nil &&
                        (model.isStation ? ChinaRailOffline.members(item.name,at:item.coordinate).isEmpty : (store.lineFocus?.inspectionDirectory == nil && store.lineFocus?.offlineRow == nil)) {
                FeatureInspectorText(value: "未提供线路记录", font: .caption)
                    .foregroundStyle(.secondary)
            }
            if !profileRelations.isEmpty {
                FeatureInspectorText(value: "OSM 线路关系 · 按关系编号查询详情", font: .caption2)
                    .foregroundStyle(.secondary)
                ForEach(profileRelations, id: \.id) { route in focusButton(route, compact: false) }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func routeTitle(_ route: RailRoute) -> String {
        store.urbanRouteTitles[route.visibilityKey] ?? MetroRouteTitle.short(route)
    }

    private func focusButton(_ route: RailRoute, compact: Bool) -> some View {
        Button { store.focusRelation(route) } label: {
            VStack(alignment:.leading,spacing:5) {
                if !compact, let network = FeatureInspectorModel.systemLabel(route.tags) {
                    OperatorStamp(name:network)
                }
                FeatureInspectorRouteMarker(route: route, compactTitle: compact ? routeTitle(route) : nil)
            }
        }.buttonStyle(.plain).help("查看\(routeTitle(route))的线路走向和站点")
    }

    @ViewBuilder
    private func interchangeSection(_ model: FeatureInspectorModel) -> some View {
        if let group = model.interchange {
            VStack(alignment: .leading, spacing: 7 * uiScale) {
                FeatureInspectorText(value: "关联站点", font: .caption2)
                    .foregroundStyle(.secondary)
                ForEach(group.peers) { peer in
                    Button {
                        store.select(RailwayMapStore.item(peer.station))
                    } label: {
                        VStack(alignment: .leading, spacing: 3 * uiScale) {
                            HStack(alignment: .top, spacing: 5 * uiScale) {
                                Image(systemName: "arrow.left.arrow.right")
                                    .atlasFont(.caption)
                                FeatureInspectorText(value: peer.station.name, font: .caption.weight(.medium))
                            }
                            let titles = Array(Set((peer.station.routes ?? []).map(routeTitle)))
                                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                            if !titles.isEmpty {
                                FeatureInspectorText(value: titles.joined(separator: " · "), font: .caption)
                            }
                            let distance = MapAlignment.distance(item.coordinate, peer.station.coordinate)
                            FeatureInspectorText(
                                value: "\(Int(distance.rounded())) m · " +
                                    (peer.confidence == .possible ? "同名邻近站" :
                                        peer.evidence.contains(where: { $0.kind == .official }) ? "官方换乘资料" : "站区关联"),
                                font: .caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .atlasPadding(7)
                        .atlasPanelDecoration(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("定位此独立站点；关联依据见问号")
                }
                FeatureInspectorText(value: group.passageNotice, font: .caption2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("feature-interchange")
        }
    }

    @ViewBuilder private var stationActions: some View {
        if !store.historyMapActive {
            Button("查看站区细节", systemImage: "map") { store.focusStationLayouts(at: item.coordinate) }
                .accessibilityIdentifier("focus-station-layouts")
                .help("放大到本站，查看已收录的站厅、站台和通道")
        }
        Button("询问 GPT", systemImage: "sparkles", action: askAboutFeature)
            .accessibilityIdentifier("feature-inspector-ask-gpt")
            .inspectionProbe("feature-inspector-ask-gpt/\(item.id)")
    }

    private func askAboutFeature() {
        assistant.focus(map: store, scope: .feature)
        #if os(macOS)
        assistant.show(map: store)
        if assistant.settings.presentation == .window { openWindow(id: "railway-assistant") }
        #else
        // The iPhone inspector is already a sheet. Present on it to keep the station underneath.
        showsFeatureAssistant = true
        #endif
    }

    private func actions(_ model: FeatureInspectorModel) -> some View {
        VStack(spacing: 6 * uiScale) {
            if !model.isStation {
                Button(action: askAboutFeature) { actionLabel("询问 GPT", icon: "sparkles") }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("feature-inspector-ask-gpt")
            }
            if let url = model.osmURL {
                Link(destination: url) {
                    actionLabel("查看 OSM", icon: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("在 OpenStreetMap 查看")
            }
        }
        .atlasControlSize(.small)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5 * uiScale) {
            Image(systemName: icon)
            FeatureInspectorText(value: title, font: .caption)
        }
        .atlasFont(.caption)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func rawFields(_ model: FeatureInspectorModel) -> some View {
        DisclosureGroup(isExpanded: $showsRawFields) {
            VStack(alignment: .leading, spacing: 10 * uiScale) {
                FeatureInspectorTagList(title: "要素 OSM 标签", tags: FeatureInspectorModel.osmTags(model.tags))
                ForEach(Array(model.routes.enumerated()), id: \.offset) { _, route in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6 * uiScale) {
                            FeatureInspectorText(value: route.id, font: .caption2.monospaced())
                                .textSelection(.enabled)
                            FeatureInspectorTagList(title: "线路 OSM 标签",
                                                    tags: FeatureInspectorModel.osmTags(route.tags))
                        }
                    } label: {
                        FeatureInspectorText(value: route.name, font: .caption)
                    }
                }
            }
            .atlasPadding(.top, 6)
        } label: {
            FeatureInspectorText(value: "原始 OSM 字段", font: .caption)
        }
        .atlasFont(.caption)
        .id(item.id)
        .accessibilityIdentifier("feature-inspector-raw-fields")
    }

    private func information(_ model: FeatureInspectorModel) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14 * uiScale) {
                FeatureInspectorText(value: "要素资料说明", font: .headline)
                    .accessibilityAddTraits(.isHeader)
                if let group = model.interchange {
                    informationSection("换乘与站区关联依据") {
                        FeatureInspectorText(value: "各站点保留自己的位置、线路和收藏；此处汇总可关联的线路与站点。",
                                             font: .caption)
                        ForEach(Array(group.evidence.enumerated()), id: \.offset) { _, evidence in
                            VStack(alignment: .leading, spacing: 4 * uiScale) {
                                FeatureInspectorFact(title: evidenceTitle(evidence.kind), value: evidence.value)
                                FeatureInspectorText(value: evidence.stationIDs.joined(separator: "\n"),
                                                     font: .caption2.monospaced())
                                    .foregroundStyle(.secondary).textSelection(.enabled)
                                if let url = evidence.sourceURL {
                                    informationLink("查看官方资料", url: url)
                                } else if let url = FeatureInspectorModel.osmURL(reference: evidence.value) {
                                    informationLink("查看 OSM 站区关系", url: url)
                                }
                                ForEach(evidence.supportingURLs, id: \.absoluteString) { url in
                                    informationLink("查看补充来源", url: url)
                                }
                            }
                        }
                        FeatureInspectorText(value: group.passageNotice, font: .caption)
                    }
                }
                informationSection("线路关联依据") {
                    FeatureInspectorText(value: model.associationExplanation, font: .caption)
                    FeatureInspectorText(value: "只展示选中要素已载入的线路记录。共线、多重身份及方向关系分别保留；记录可能不完整。",
                                         font: .caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(model.routes.enumerated()), id: \.offset) { _, route in
                        VStack(alignment: .leading, spacing: 4 * uiScale) {
                            FeatureInspectorRouteMarker(route: route)
                            FeatureInspectorText(value: route.id, font: .caption2.monospaced())
                                .textSelection(.enabled)
                            if let evidence = FeatureInspectorModel.nonempty(route.tags["atlas:routeMatch"]) {
                                FeatureInspectorText(value: evidence, font: .caption)
                            }
                            if let url = FeatureInspectorModel.osmURL(reference: route.id) {
                                informationLink("查看 OSM 线路关系", url: url)
                            }
                        }
                    }
                }
                informationSection("数据缺失与字段含义") {
                    FeatureInspectorText(value: "“未标注”表示当前数据没有该字段，不表示实际不存在。名称、属性和线路关联均可能缺失或过时。",
                                         font: .caption)
                    FeatureInspectorText(value: "速度取 maxspeed、maxspeed:forward、maxspeed:backward 中可解析数值的最大值，默认 km/h，mph 换算后显示；不从地图分级或设计速度推断运营速度。",
                                         font: .caption)
                    if !model.speedFields.isEmpty {
                        FeatureInspectorTagList(title: "速度原值", tags: model.speedFields)
                    }
                    if model.usesRouteOperators {
                        FeatureInspectorText(value: "所选要素没有运营方字段，主页面显示的是其关联线路的运营方，不能据此确认该要素的运营归属。",
                                             font: .caption)
                    }
                    FeatureInspectorText(value: "国旗仅由明确国家字段中的有效两位国家代码生成。图标按已有的网络和运营方名称分别匹配。部分分公司显示所属系统或集团的标志。图标不表示当日开行状态。",
                                         font: .caption)
                    FeatureInspectorText(value: "原始字段区展示当前载入的 OSM 标签。数据处理可能补充或归一化字段；atlas: 补充记录（含可用的原始色）列在下方。",
                                         font: .caption)
                }
                informationSection("坐标纠偏") {
                    coordinateInformation
                }
                informationSection("数据与线路色来源") {
                    FeatureInspectorFact(title: "要素来源", value: model.sourceName)
                    if model.tags["atlas:nationalOverview"] == "yes" {
                        FeatureInspectorText(value: "概览为简化后的地理线路，不含车站及完整轨道标签。运营状态以最新运营方资料为准；放大可载入详细 OSM 要素。",
                                             font: .caption)
                    }
                    if let source = FeatureInspectorModel.nonempty(model.tags["source"]) {
                        FeatureInspectorFact(title: "source 字段", value: source)
                    }
                    if let url = model.osmURL {
                        informationLink("OpenStreetMap 要素", url: url)
                    } else {
                        FeatureInspectorText(value: "未提供有效 OSM 要素编号。", font: .caption)
                    }
                    if let url = FeatureInspectorModel.webURL(model.tags["atlas:snapshotURL"]) {
                        informationLink("内置快照来源", url: url)
                    }
                    if store.mapMode == .offline, let dataset = store.dataset {
                        FeatureInspectorFact(title: "本地地图包", value: dataset.name)
                        if let url = FeatureInspectorModel.webURL(dataset.sourceURL) {
                            informationLink("地图包数据来源", url: url)
                        }
                    }
                    if model.routes.isEmpty, let color = model.featureColor {
                        FeatureInspectorFact(title: "要素 colour / color 字段", value: color.hex)
                    }
                    ForEach(Array(model.routes.enumerated()), id: \.offset) { _, route in
                        VStack(alignment: .leading, spacing: 4 * uiScale) {
                            FeatureInspectorText(value: route.name, font: .caption.weight(.semibold))
                            if let color = route.color {
                                FeatureInspectorText(value: color.hex, font: .caption.monospaced())
                                    .textSelection(.enabled)
                                if let url = FeatureInspectorModel.webURL(route.colorSourceURL.absoluteString) {
                                    informationLink(route.colorSourceName, url: url)
                                } else {
                                    FeatureInspectorText(value: route.colorSourceName, font: .caption)
                                }
                            } else {
                                FeatureInspectorText(value: "线路色未提供；空心标记仅表示缺失。", font: .caption)
                            }
                        }
                    }
                }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10 * uiScale) {
                        FeatureInspectorFact(title: "要素 ID", value: item.id)
                        FeatureInspectorTagList(title: "要素补充记录",
                                                tags: FeatureInspectorModel.applicationTags(model.tags))
                        ForEach(Array(model.routes.enumerated()), id: \.offset) { _, route in
                            FeatureInspectorTagList(title: "\(route.name) · \(route.id)",
                                                    tags: FeatureInspectorModel.applicationTags(route.tags))
                        }
                    }
                } label: {
                    FeatureInspectorText(value: "应用补充字段", font: .caption)
                }
            }
            .atlasPadding(14)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .atlasFont(.caption)
        .frame(width: 300 * min(uiScale, 1.3), height: 440 * min(uiScale, 1.3))
        .accessibilityIdentifier("feature-inspector-information-popover")
    }

    private var coordinateInformation: some View {
        VStack(alignment: .leading, spacing: 6 * uiScale) {
            if item.coordinate.isValid {
                FeatureInspectorFact(title: "原始 WGS84 纬度",
                                     value: String(format: "%.6f", item.coordinate.latitude))
                FeatureInspectorFact(title: "原始 WGS84 经度",
                                     value: String(format: "%.6f", item.coordinate.longitude))
                if store.mapMode == .apple {
                    let display = store.alignment.display(item.coordinate)
                    FeatureInspectorFact(title: "显示策略", value: store.alignment.title)
                    FeatureInspectorFact(title: "显示偏移",
                                         value: String(format: "%.0f m", MapAlignment.distance(item.coordinate, display)))
                    FeatureInspectorFact(title: "底图显示坐标",
                                         value: String(format: "%.6f\n%.6f", display.latitude, display.longitude))
                    FeatureInspectorText(value: "纠偏只作用于 Apple 底图显示，原始坐标和缓存保持 WGS84。显示偏移不代表测量误差。",
                                         font: .caption)
                } else {
                    FeatureInspectorText(value: "当前地图模式使用原始 WGS84 坐标，未应用 Apple 底图纠偏。", font: .caption)
                }
            } else {
                FeatureInspectorText(value: "所选要素没有有效坐标，无法计算显示偏移。", font: .caption)
            }
        }
    }

    private func informationSection<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7 * uiScale) {
            FeatureInspectorText(value: title, font: .subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private func informationLink(_ title: String, url: URL) -> some View {
        Link(destination: url) {
            FeatureInspectorText(value: title, font: .caption)
        }
    }

    private func evidenceTitle(_ kind: StationInterchangeEvidence.Kind) -> String {
        switch kind {
        case .official: "官方换乘资料"
        case .stopArea: "OSM 站区"
        case .stopAreaGroup: "OSM 换乘站组"
        case .wikidata: "同一站点 Wikidata 条目"
        case .wikipedia: "同一站点百科条目"
        case .nameContextNearby: "同名、同城市或网络、邻近位置 · 待核实"
        }
    }
}

/// All data text accepts the parent's proposed width, including long OSM keys,
/// URLs, unspaced names and copyable values. No raster or root view scaling.
private struct FeatureInspectorText: View {
    let value: String
    let font: AtlasFont
    var body: some View {
        Text(verbatim: value)
            .atlasFont(font)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

private struct FeatureInspectorFact: View {
    @Environment(\.atlasUIScale) private var scale
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2 * scale) {
            FeatureInspectorText(value: title, font: .caption2)
                .foregroundStyle(.secondary)
            FeatureInspectorText(value: value, font: .caption)
                .textSelection(.enabled)
        }
    }
}

private struct FeatureInspectorRouteMarker: View {
    @Environment(\.atlasUIScale) private var scale
    let route: RailRoute
    var compactTitle: String? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 7 * scale) {
            FeatureInspectorSwatch(color: route.color)
            VStack(alignment: .leading, spacing: 2 * scale) {
                FeatureInspectorText(value: compactTitle ?? FeatureInspectorModel.nonempty(route.name) ?? "未命名线路",
                                     font: .caption.weight(.semibold))
                    .textSelection(.enabled)
                if compactTitle == nil, let ref = FeatureInspectorModel.nonempty(route.tags["ref"]), ref != route.name {
                    FeatureInspectorText(value: ref, font: .caption2)
                        .foregroundStyle(.secondary)
                }
                if route.color == nil {
                    FeatureInspectorText(value: "颜色未标注", font: .caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// Reflow the same buttons on a narrow inspector; a second copy would also enter the accessibility tree.
private struct StationActionLayout: Layout {
    let spacing: CGFloat

    private func fits(_ sizes: [CGSize], width: CGFloat) -> Bool {
        sizes.reduce(CGFloat.zero) { $0 + $1.width } + CGFloat(max(0, sizes.count - 1)) * spacing <= width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }, gaps = CGFloat(max(0, sizes.count - 1)) * spacing
        if fits(sizes, width: proposal.width ?? .infinity) {
            return CGSize(width: sizes.reduce(0) { $0 + $1.width } + gaps, height: sizes.map(\.height).max() ?? 0)
        }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(0) { $0 + $1.height } + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }, horizontal = fits(sizes, width: bounds.width + 0.01)
        var point = bounds.origin
        for (subview, size) in zip(subviews, sizes) {
            subview.place(at: point, anchor: .topLeading, proposal: ProposedViewSize(size))
            if horizontal { point.x += size.width + spacing } else { point.y += size.height + spacing }
        }
    }
}

private struct FeatureInspectorSwatch: View {
    let color: RailColor?
    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(color?.tint ?? .clear)
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(.secondary.opacity(color == nil ? 0.6 : 0.3), lineWidth: 0.5)
            }
            .atlasFrame(width: 10, height: 18)
            .accessibilityLabel(color.map { "线路色 \($0.hex)" } ?? "颜色未标注")
    }
}

private struct FeatureInspectorTagList: View {
    @Environment(\.atlasUIScale) private var scale
    let title: String
    let tags: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            FeatureInspectorText(value: title, font: .caption.weight(.semibold))
            if tags.isEmpty {
                FeatureInspectorText(value: "没有可用字段", font: .caption)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    FeatureInspectorClipboard.copy(FeatureInspectorModel.tagJSON(tags))
                } label: {
                    Label {
                        FeatureInspectorText(value: "复制全部", font: .caption)
                    } icon: {
                        Image(systemName: "doc.on.doc")
                    }
                }
                .buttonStyle(.borderless)
                .atlasControlSize(.small)
                .accessibilityLabel("复制\(title)的全部字段")
                .help("复制这一组完整字段，保留原始键和值")
                ForEach(tags.keys.sorted(), id: \.self) { key in
                    VStack(alignment: .leading, spacing: 2 * scale) {
                        FeatureInspectorText(value: key, font: .caption2.monospaced())
                            .foregroundStyle(.secondary)
                        FeatureInspectorText(value: tags[key] ?? "", font: .caption)
                    }
                    .textSelection(.enabled)
                    .contextMenu {
                        Button("复制字段") { FeatureInspectorClipboard.copy("\(key)=\(tags[key] ?? "")") }
                        Button("复制值") { FeatureInspectorClipboard.copy(tags[key] ?? "") }
                    }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
struct GlobalRouteProfileInspector: View {
    let route: RailRoute
    @ObservedObject var store: RailwayMapStore
    private let fields: [(String, String)] = [
        ("管理网络 · 轨道段", "network"), ("管理方 · 轨道段", "operator"),
        ("限速", "maxspeed"), ("轨距", "gauge"), ("供电", "electrified"), ("电压", "voltage"),
        ("桥梁", "bridge"), ("隧道", "tunnel"), ("用途", "usage"), ("列控","train_protection")
    ]

    @State private var expanded = true
    private func describe(_ interval: RailRouteProfileInterval) -> String {
        let attributes = fields.compactMap { title, key in interval.tags[key].map { "\(title) \($0)" } }
        return String(format:"段 %d · %.3f–%.3f km",interval.component+1,interval.startKilometres,interval.endKilometres)
            + "  " + attributes.joined(separator:" · ")
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                Text(store.routeProfile?.label ?? route.name).font(.headline)
                Button(store.routeProfileLoading ? "读取中…" : "查看沿线详情") { store.loadRouteProfile() }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(store.mapMode != .apple || store.routeProfileLoading || !route.id.hasPrefix("relation/"))
                if store.routeProfileLoading { ProgressView().controlSize(.small) }
                if !store.routeProfileStatus.isEmpty {
                    Text(store.routeProfileStatus).foregroundStyle(.secondary)
                }
                if let profile = store.routeProfile, profile.relationID == route.id {
                    HStack(spacing: 8) {
                        Text("图上轨迹 · \(profile.lengthKilometres, format: .number.precision(.fractionLength(1))) km")
                            .font(.headline.monospacedDigit())
                        Text("\(profile.parts.count) 个独立段")
                            .foregroundStyle(.secondary)
                    }
                    Link(profile.memberTracks.isEmpty ? "OpenRailwayMap API · \(route.id)" : "OSM 轨道成员 · \(route.id)", destination: URL(string: profile.sourceURL)!)
                        .font(.caption2)
                    Text("几何长度不代表某一列车的运行方向或行程里程。").foregroundStyle(.secondary)
                    let metadata = [("线路编号", route.tags["ref"]), ("网络", route.tags["network"]),
                                    ("运营方", route.tags["operator"]), ("起点", route.tags["from"]), ("终点", route.tags["to"]) ]
                    ForEach(metadata.compactMap { label, value in value.map { (label, $0) } }, id: \.0) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(item.0).foregroundStyle(.secondary)
                            if item.0 == "网络" || item.0 == "运营方" {
                                OperatorStamp(name:item.1,prominent:false).textSelection(.enabled)
                            } else {
                                Text(item.1).textSelection(.enabled)
                            }
                        }
                    }
                    if let entry = store.directions.entries[route.id], !entry.direction.stops.isEmpty {
                        Text("有序站点 · \(entry.direction.stops.count) · \(entry.city) · OSM \(entry.date)")
                            .font(.caption.weight(.medium))
                        Text("按资料原序排列，间距不代表里程。").foregroundStyle(.secondary)
                        RouteProfileStationStrip(stops: entry.direction.stops)
                    } else {
                        if !["tracks","railway"].contains(route.tags["route"] ?? "") {
                            RelationStopSequence(relation:route.id).id(route.id)
                        } else { Text("轨道关系不指定列车停站。").foregroundStyle(.secondary) }
                    }
                    let mapped = store.routeProfileIntervals.filter { item in
                        fields.contains { item.tags[$0.1]?.isEmpty == false }
                    }
                    RouteProfilePlot(profile:profile, intervals:mapped, store:store)
                    if mapped.isEmpty {
                        Text("当前地图暂无可定位的轨道属性。").foregroundStyle(.secondary)
                    } else {
                        DisclosureGroup("已载入区段 · \(mapped.count)") {
                            ForEach(mapped) { interval in
                                Button {
                                    store.locateProfile(profile,interval.component,(interval.startKilometres+interval.endKilometres)/2)
                                } label: {
                                    HStack(spacing:5) {
                                        OperatorGlyph(name:interval.tags["operator"] ?? interval.tags["network"] ?? "")
                                        Text(describe(interval))
                                    }
                                }.buttonStyle(.plain).font(.caption2)
                            }
                        }
                    }
                    Text("各段从零起算。灰色为未标注或未匹配，属性仅取自加载时的地图。").foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("OSM").foregroundStyle(.secondary)
                    Text(route.id).textSelection(.enabled)
                }
            }
            .font(.caption)
            .padding(.top, 5)
        } label: {
            HStack(spacing: 6) {
                Text("线路剖面").font(.subheadline.weight(.semibold))
                if let profile = store.routeProfile, profile.relationID == route.id {
                    Text("· \(profile.lengthKilometres, format: .number.precision(.fractionLength(1))) km")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("global-rail-route-profile")
    }
}

private struct RouteProfilePlot: View {
    let profile: RailRouteProfile
    let intervals: [RailRouteProfileInterval]
    let store: RailwayMapStore
    @State private var component = 0
    @State private var fraction = 0.0
    @State private var field = "maxspeed"
    private var index: Int { min(component,profile.parts.count-1) }
    private var length: Double { max(0.00001,profile.partLengthsKilometres[index]) }
    private var current: [RailRouteProfileInterval] { intervals.filter { $0.component == index && $0.tags[field]?.isEmpty == false } }
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            if profile.parts.count > 1 {
                Picker("独立段", selection:$component) {
                    ForEach(profile.parts.indices,id:\.self) { i in
                        Text(String(format:"%d · %.2f km",i+1,profile.partLengthsKilometres[i])).tag(i)
                    }
                }
            }
            Picker("沿线",selection:$field) {
                Text("限速").tag("maxspeed")
                Text("轨距").tag("gauge")
                Text("供电").tag("electrified")
                Text("电压").tag("voltage")
                Text("桥梁").tag("bridge")
                Text("隧道").tag("tunnel")
                Text("列控").tag("train_protection")
            }
            Canvas { context,size in
                for item in current {
                    let speed = field == "maxspeed" ? RailSpeed.parse(item.tags[field] ?? "") : nil
                    let h = size.height * min(1,max(0.12,(speed ?? 210)/350))
                    let x = size.width * item.startKilometres / length
                    let width = size.width * (item.endKilometres-item.startKilometres) / length
                    context.fill(Path(CGRect(x:x,y:size.height-h,width:width,height:h)),with:.color(.teal))
                }
                context.fill(Path(CGRect(x:(size.width-2)*fraction,y:0,width:2,height:size.height)),with:.color(.orange))
            }.frame(height:34).background(Color.secondary.opacity(0.15)).clipped()
            Slider(value:$fraction,in:0...1).accessibilityLabel("沿线位置")
            let km = fraction * length
            let values = Set(current.filter { $0.startKilometres <= km && km <= $0.endKilometres }.compactMap { $0.tags[field] })
            Button(String(format:"定位 %.2f / %.2f km",km,length)) { store.locateProfile(profile,index,km) }
            Text(values.isEmpty ? "该处暂无标注" : values.sorted().joined(separator:" / ")).monospacedDigit()
        }.controlSize(.small)
    }
}

private struct RouteProfileStationStrip: View {
    let stops: [MetroDirection.Stop]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 3) {
                            Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                            Text(String(index + 1)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Text(stop.name).lineLimit(1).fixedSize().font(.caption2)
                    }
                    .padding(.trailing, index == stops.count - 1 ? 0 : 8)
                    if index < stops.count - 1 {
                        Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 10, height: 1).padding(.trailing, 8)
                    }
                }
            }
            .padding(.vertical, 3)
        }
        .accessibilityIdentifier("global-rail-route-stops")
    }
}

@MainActor
private enum FeatureInspectorClipboard {
    static func copy(_ value: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = value
        #endif
    }
}

import JavaScriptCore

// The same bundled parser handles GTFS service dates and OSM stop_area membership on Web and Apple.
struct StationOperationResult:Decodable,Sendable {
    struct Service:Decodable,Identifiable,Sendable {
        let id,name,ref,network,mode,from,to,via,period,interval:String
        let agency:String
        enum CodingKeys:String,CodingKey {case id,name,ref,network,mode,from,to,via,period,interval,agency="operator"}
        var route:RailRoute {RailRoute(id:id,name:name,tags:["route":mode,"ref":ref,"operator":agency,"network":network,"from":from,"to":to,"atlas:routeSource":"OSM · QLever"].filter{!$0.value.isEmpty})}
    }
    struct Departure:Decodable,Sendable {
        let when,service,to,detail:String
        let agency:String
        enum CodingKeys:String,CodingKey {case when,service,to,detail,agency="operator"}
    }
    struct Candidate:Decodable,Identifiable,Sendable {
        let id,name,op,mode:String
        let uic:String?
        let alias:[String]?
        let lat,lon:Double
        let d:Int
    }
    struct Source:Decodable,Identifiable,Sendable {let id,code,name,kind:String}
    struct Site:Decodable,Sendable {let name,url:String}
    var identity="",agency=""
    var routes=[Service](),departures=[Departure](),notes=[String]()
    var candidates:[Candidate]?,sources:[Source]?,options:[Site]?
    var agencies:[String]{Set((routes.map(\.agency)+departures.map(\.agency)).filter{!$0.isEmpty}).sorted()}
}

private final class StationRedirectGuard:NSObject,URLSessionTaskDelegate,Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

actor StationOperationReader {
    static let shared=StationOperationReader()
    private var suspended=[String:Date]()
    private var cached=[String:(Date,Data)]()
    private let session=URLSession(configuration:.ephemeral,delegate:StationRedirectGuard(),delegateQueue:nil)
    private var catalog:String?
    private var script:String?
    private func fetch(_ raw:String) async throws ->Data {
        try Task.checkCancellation()
        guard let url=URL(string:raw),url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              let host=url.host,["qlever.dev","transport.opendata.ch","api.irail.be","api-v3.mbta.com"].contains(host) else {throw URLError(.badURL)}
        if let hit=cached[raw],hit.0>Date(){return hit.1}
        if let until=suspended[host],until>Date(){throw DataError.invalid("数据源限制访问，请稍后再试")}
        var request=URLRequest(url:url,timeoutInterval:18)
        request.setValue(host=="qlever.dev" ? "application/sparql-results+json":"application/json",forHTTPHeaderField:"Accept")
        request.setValue("RailwayAtlas/1.1.4 (https://github.com/WonGary/railway-atlas)",forHTTPHeaderField:"User-Agent")
        let (bytes,response)=try await session.bytes(for:request)
        defer {bytes.task.cancel()}
        guard let http=response as? HTTPURLResponse,http.url?.host==host else {throw URLError(.badServerResponse)}
        if [403,429].contains(http.statusCode){suspended[host]=Date().addingTimeInterval(max(http.statusCode==403 ? 900:60,Double(http.value(forHTTPHeaderField:"Retry-After") ?? "") ?? 0))}
        guard http.statusCode==200 else {throw DataError.invalid("\(host) · HTTP \(http.statusCode)")}
        var data=Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count>3_000_000 {throw DataError.invalid("车站资料过大")}
        }
        try Task.checkCancellation()
        if cached.count>=20,let first=cached.min(by:{$0.value.0<$1.value.0})?.key{cached[first]=nil}
        if data.count<500_000 {cached[raw]=(Date().addingTimeInterval(host=="qlever.dev" ? 600:20),data)}
        return data
    }

    func read(name:String,lat:Double,lon:Double,id:String,tags:[String:String],online:Bool,
              progress:@escaping @MainActor @Sendable(StationOperationResult)->Void) async throws {
        let folder=MapContextFiles.directory
        if script==nil {script=try String(contentsOf:folder.appendingPathComponent("operations.js"),encoding:.utf8)}
        if catalog==nil {catalog=try String(contentsOf:folder.appendingPathComponent("operations.json"),encoding:.utf8)}
        guard let script,let catalog,let js=JSContext() else {throw DataError.invalid("车站查询组件缺失")}
        js.evaluateScript(script)
        guard let ops=js.objectForKeyedSubscript("RailOperations"),js.exception==nil else {throw DataError.invalid("车站查询组件无法启动")}
        var p:[String:Any]=["name":name,"lat":lat,"lon":lon,"id":id,"op":tags["operator"] ?? "","uic":tags["uic_ref"] ?? "",
           "mode":tags["station"] ?? tags["railway"] ?? "","alias":["name","name:en","name:zh","local_name"].compactMap{tags[$0]}]
        guard let source=js.objectForKeyedSubscript("JSON")?.invokeMethod("parse",withArguments:[catalog]) else { throw DataError.invalid("车站索引格式异常") }
        func decode(_ v:JSValue?)throws ->StationOperationResult {
            guard let object=v?.toDictionary(),js.exception==nil else {throw DataError.invalid("站点资料格式异常")}
            return try JSONDecoder().decode(StationOperationResult.self,from:JSONSerialization.data(withJSONObject:object))
        }
        var result=try decode(ops.invokeMethod("local",withArguments:[p,source]))
        if !online {result.notes.append("离线模式 · 仅显示本地资料")}
        try Task.checkCancellation()
        await progress(result)
        guard online,let tasks=ops.invokeMethod("tasks",withArguments:[p])?.toArray() as? [String] else{return}
        // Timetables can be displayed before the larger relation query finishes.
        for first in tasks.reversed(){
            var kind=first,q=p
            do {
                for _ in 0..<3 {
                    try Task.checkCancellation()
                    guard !kind.isEmpty,let url=ops.invokeMethod("next",withArguments:[q,kind])?.toString(),url.hasPrefix("https://") else{break}
                    let data=try await fetch(url)
                    try Task.checkCancellation()
                    let raw=try JSONSerialization.jsonObject(with:data)
                    js.exception=nil
                    let v=ops.invokeMethod("parse",withArguments:[q,kind,raw])
                    let part=try decode(v)
                    if let match=v?.forProperty("match")?.toDictionary() as? [String:Any] {
                        q.merge(match){_,b in b}
                        result.identity=q["name"] as? String ?? name
                        result.agency=q["op"] as? String ?? ""
                    }
                    if let code=v?.forProperty("code")?.toString(),!code.isEmpty {q["code"]=code}
                    if let candidates=part.candidates,!candidates.isEmpty {result.candidates=candidates}
                    result.notes+=part.notes;result.routes+=part.routes;result.departures+=part.departures
                    kind=v?.forProperty("next")?.toString() ?? ""
                }
            } catch {
                try Task.checkCancellation()
                js.exception=nil
                result.notes.append((first=="station" || first=="services" ? "线路关系":"当地发车资料")+"未能读取 · "+error.localizedDescription)
            }
            try Task.checkCancellation()
            await progress(result)
        }
        p["operators"]=result.agencies
        if let resolved=try? decode(ops.invokeMethod("local",withArguments:[p,source])){result.sources=resolved.sources}
        try Task.checkCancellation()
        await progress(result)
    }
}

struct StationOperationsPanel:View {
    let item:RailwaySelection
    @EnvironmentObject private var store:RailwayMapStore
    @State private var expanded=CommandLine.arguments.contains("--station-operations-check") && CommandLine.arguments.contains("--ui-smoke")
    @State private var candidate:StationOperationResult.Candidate?
    @State private var output:StationOperationResult?
    @State private var message=""
    @State private var company=""
    @State private var search=""
    @State private var limit=10
    @State private var refresh=0
    @State private var requestID=UUID()
    private var queryID:String {"\(expanded)-\(store.mapMode.rawValue)-\(item.id)-\(candidate?.id ?? "")-\(refresh)"}
    private func matches(_ agency:String,_ values:[String])->Bool {
        (company.isEmpty || agency==company) && (search.isEmpty || (values+[agency]).joined(separator:" ").localizedCaseInsensitiveContains(search))
    }
    var body:some View {
        DisclosureGroup("本站线路、运营商和发车",isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:8){
                if let output {board(output)}
                if !message.isEmpty {Text(message).font(.caption).foregroundStyle(.secondary)}
                Button("刷新"){refresh+=1}
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .task(id:queryID){
            let token=UUID();requestID=token
            guard expanded else{return}
            message="正在读取本站资料…";output=nil;limit=10;company="";search=""
            let current=candidate
            do {
                try await StationOperationReader.shared.read(name:current?.name ?? item.name,
                    lat:current?.lat ?? item.coordinate.latitude,lon:current?.lon ?? item.coordinate.longitude,
                    id:current?.id ?? item.osmReference ?? "",tags:current.map{["operator":$0.op,"station":$0.mode]} ?? item.tags,
                    online:store.mapMode == .apple){ value in
                        if token==requestID && !Task.isCancelled { output=value }
                    }
                if token==requestID && !Task.isCancelled {message=""}
            }catch {if token==requestID && !Task.isCancelled {message=error.localizedDescription}}
        }
    }
    private var operationItem:RailwaySelection {
        guard let c=candidate else{return item}
        return RailwaySelection(id:c.id,name:c.name,subtitle:c.mode,tags:["railway":"station","station":c.mode,"operator":c.op,"uic_ref":c.uic ?? "","name:en":c.alias?.first ?? ""],coordinate:Coordinate(c.lat,c.lon))
    }
    @ViewBuilder private func board(_ d:StationOperationResult)->some View {
        let rows=d.routes.filter{matches($0.agency,[$0.name,$0.network,$0.ref,$0.from,$0.to,$0.via])}
        let board=d.departures.filter{matches($0.agency,[$0.service,$0.to])}
        Text(d.identity).font(.headline)
        Text("\(d.routes.count) 条站区线路关系").font(.caption)
        if !d.agency.isEmpty {
            HStack(spacing:5) {
                OperatorGlyph(name:d.agency)
                Text("车站管理方 · "+d.agency).font(.caption)
            }
        }
        if candidate != nil {Button("返回原车站"){candidate=nil}}
        if let candidates=d.candidates,!candidates.isEmpty {
            Text("附近候选 · 请选择车站").font(.caption)
            ForEach(candidates){row in
                Button("\(row.name) · \(row.mode) · \(row.d) m · \(row.id)"){candidate=row}
            }
        }
        TextField("线路、车次、运营商或目的地",text:$search).textFieldStyle(.roundedBorder)
        if operationItem.coordinate.latitude>30 && operationItem.coordinate.latitude<46 && operationItem.coordinate.longitude>128 && operationItem.coordinate.longitude<146 {
            MajorPanel(item:operationItem,online:store.mapMode == .apple,refresh:refresh,search:search,services:d.routes,secondary:true)
        }
        MajorPanel(item:operationItem,online:store.mapMode == .apple,refresh:refresh,search:search,services:d.routes)
        if !d.routes.isEmpty || !d.departures.isEmpty {
            if !d.agencies.isEmpty {
                Picker("运营商",selection:$company){
                    Text("全部").tag("")
                    ForEach(d.agencies,id:\.self){Text($0).tag($0)}
                }
            }
            if !board.isEmpty {
                Text("近期发车 · 车站当地时间").font(.subheadline.bold())
                ForEach(Array(board.prefix(limit).enumerated()),id:\.offset){_,row in
                    VStack(alignment:.leading){
                        Text(row.when+" · "+row.service).monospacedDigit().bold()
                        HStack(spacing:5) {
                            OperatorGlyph(name:row.agency)
                            Text([row.agency,row.to].filter{!$0.isEmpty}.joined(separator:" · "))
                        }
                        Text(row.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !rows.isEmpty {
                Text("本站及同站区 · OSM 线路").font(.subheadline.bold())
                ForEach(Array(rows.prefix(limit))){row in
                    Button {
                        store.focusRelation(row.route)
                        if row.route.isUrbanTransit && store.lineFocus?.directionID == nil { store.loadRouteProfile() }
                    } label: {
                        VStack(alignment:.leading){
                            Text(row.name)
                            HStack(spacing:5) {
                                OperatorGlyph(name:row.agency.isEmpty ? row.network : row.agency)
                                Text([row.agency.isEmpty ? "运营商未标注":row.agency,row.network==row.agency ? "":row.network,row.period,row.interval.isEmpty ? "":"标注间隔 "+row.interval].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption)
                            }
                        }
                    }.buttonStyle(.borderless)
                }
            }
            if rows.count>limit || board.count>limit {Button("显示更多"){limit+=25}}
            if rows.isEmpty && board.isEmpty {Text("其他资料中未找到匹配项。").font(.caption)}
        }else if message.isEmpty {Text("本站暂无可核实的 OSM 线路关系。").font(.caption)}
        Text("线路关系不能确认今天开行。时刻以运营商公告为准。").font(.caption).foregroundStyle(.secondary)
        ForEach(Array(d.notes.enumerated()),id:\.offset){_,note in Text(note).font(.caption)}
        ForEach(d.options ?? [],id:\.url){option in
            if let url=URL(string:option.url),url.scheme=="https"{Link(option.name,destination:url)}
        }
        DisclosureGroup("区域数据目录"){
            Text("按覆盖框列出候选，可能包含公交等其他系统。须核对是否服务本站。").font(.caption)
            ForEach(d.sources ?? []){s in Text("\(s.code) · \(s.name) · \(s.kind) · \(s.id)").font(.caption)}
            Link("Mobility Database · CC0 · 2026-12-24",destination:URL(string:"https://mobilitydatabase.org/")!)
        }
    }
}

private struct RelationStopSequence:View {
    @EnvironmentObject private var store:RailwayMapStore
    let relation:String
    @State private var rows=[RailWayLookup.Call]()
    @State private var note=""
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            if rows.isEmpty {
                Button("查询沿线停站"){note="正在读取…"}
                    .disabled(store.mapMode != .apple || note=="正在读取…")
            } else {
                Text("OSM 停靠顺序 · \(rows.count) 项").font(.caption.bold())
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(rows.enumerated()),id:\.offset) {i,row in
                            Button("\(i+1) "+row.name){if let pin=row.pin {store.select(RailwayMapStore.item(pin))}}
                                .disabled(row.pin==nil)
                        }
                    }
                }
            }
            if !note.isEmpty {Text(note).font(.caption)}
        }.task(id:note+"-"+store.mapMode.rawValue){
            guard note=="正在读取…" else{return}
            guard store.mapMode == .apple else{note="已切换为离线模式";return}
            do {
                let stops=try await RailWayLookup.shared.calls(relation)
                try Task.checkCancellation()
                rows=stops
                note=stops.isEmpty ? "此关系未提供停靠顺序。" : "按关系成员顺序显示，实际停靠请核对当日时刻表。"
            }catch {if !Task.isCancelled {note=error.localizedDescription}}
        }
    }
}

struct MajorBoard:Decodable,Sendable {
    struct Departure:Decodable,Sendable {
        let when,service,to,detail:String
        let company:String
        let via:[String]?
        let line,no,origin,description,status,shape,badge,note,id,day,stop:String?
        let index:Int?
        let stops:[String]?
        let points:[[Double]]?
        enum CodingKeys:String,CodingKey{case when,service,to,detail,company="operator",via,line,no,origin,description,status,shape,stops,points,badge,note,id,day,stop,index}
    }
    struct Option:Codable,Sendable,Hashable {
        let name,url:String
        var line:String?
        let external:Bool?
        var drill:Bool { external != true && url.hasPrefix("https://timetables.jreast.co.jp/") && (url.contains("/tt") || url.contains("/train/")) }
    }
    var departures:[Departure]
    var notes:[String]
    var options:[Option]
    var companies:[String] { Set(departures.map(\.company)).filter{!$0.isEmpty}.sorted() }
}

actor MajorReader {
    static let shared=MajorReader()
    private var cache=[String:(Date,Data)]()
    private var denied=[String:Date]()
    private var recent=[Date]()
    private var stationAccess=[String:Date]()
    private var inFlight=[String:Task<Data,Error>]()
    private var scriptRuntime:(JSContext,JSValue)?
    nonisolated static var usURL:URL {
        if let i=CommandLine.arguments.firstIndex(of:"--ui-smoke"), CommandLine.arguments.indices.contains(i+1) {
            return URL(fileURLWithPath:CommandLine.arguments[i+1]).appendingPathComponent("provider/amtrak.json")
        }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("RailwayAtlas/OperatorFeeds/amtrak.json")
    }
    private var lastPack:(String,JSContext,JSValue,JSValue)?
    private let session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost=2
        config.timeoutIntervalForResource=95
        return URLSession(configuration:config,delegate:StationRedirectGuard(),delegateQueue:nil)
    }()
    private func network(_ raw:String) async throws ->Data {
        try Task.checkCancellation()
        guard let u=URL(string:raw),let host=u.host,u.scheme=="https",u.user==nil,u.password==nil,u.port==nil,
          ["dbf.finalrewind.org","www.nationalrail.co.uk","timetables.jreast.co.jp","traininfo.jr-central.co.jp","proxy.transport.data.gouv.fr","gtfs.ovapi.nl","api-v3.amtraker.com"].contains(host) else{throw URLError(.badURL)}
        let now=Date()
        if let c=cache[raw],c.0>now{return c.1}
        if let job=inFlight[raw]{return try await job.value}
        if let t=denied[host],t>now {throw DataError.invalid("数据源暂时限制访问")}
        if host=="dbf.finalrewind.org" {
            recent=recent.filter{now.timeIntervalSince($0)<61}
            guard recent.count<10,stationAccess[raw,default:.distantPast].addingTimeInterval(61)<now else {throw DataError.invalid("德国站牌每站每分钟查询一次，请稍后再试")}
            recent.append(now);stationAccess[raw]=now
        }
        let job=Task<Data,Error> {
            var req=URLRequest(url:u,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:host=="gtfs.ovapi.nl" ? 80:25)
            req.setValue("RailwayAtlas/1.1.4 (https://github.com/WonGary/railway-atlas)",forHTTPHeaderField:"User-Agent")
            if host=="dbf.finalrewind.org" {req.setValue("application/json",forHTTPHeaderField:"Accept")}
            let (data,response)=try await session.data(for:req)
            guard let http=response as? HTTPURLResponse,http.url?.host==host else{throw URLError(.badServerResponse)}
            if [403,429].contains(http.statusCode) {
                denied[host]=now.addingTimeInterval(max(http.statusCode==403 ? 900:60,Double(http.value(forHTTPHeaderField:"Retry-After") ?? "") ?? 0))
            }
            guard http.statusCode==200 else{throw DataError.invalid("\(host) · HTTP \(http.statusCode)")}
            guard data.count<16_000_000,!data.isEmpty else{throw DataError.invalid("站牌返回的资料为空或过大")}
            return data
        }
        inFlight[raw]=job
        defer{inFlight[raw]=nil}
        let bytes=try await job.value
        if cache.count>=12 {cache=cache.filter{$0.value.0>now};if cache.count>=12{cache.removeAll()}}
        cache[raw]=(Date().addingTimeInterval(host=="timetables.jreast.co.jp" ? 900:65),bytes)
        return bytes
    }

    private var downloadTask:Task<Void,Error>?
    func installAmtrak() async throws {
        if let task=downloadTask {return try await task.value}
        let task=Task<Void,Error>{
            let url=URL(string:"https://content.amtrak.com/content/gtfs/GTFS.zip")!
            let (file,response)=try await session.download(from:url)
            defer { try? FileManager.default.removeItem(at:file) }
            guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==url,
                  let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>22,size<=64*1024*1024 else {
                throw DataError.invalid("Amtrak 官网资料暂不可用，原计划表已保留")
            }
            let data=try Data(contentsOf:file,options:.mappedIfSafe)
            let script=MapContextFiles.directory.appendingPathComponent("major/amtrak.js")
            guard let js=JSContext() else{throw DataError.invalid("无法启动时刻表读取器")}
            js.evaluateScript(try String(contentsOf:script,encoding:.utf8))
            guard let array=js.objectForKeyedSubscript("Uint8Array")?.construct(withArguments:[data.count]),
                  let ptr=JSObjectGetTypedArrayBytesPtr(js.jsGlobalContextRef,array.jsValueRef,nil) else{throw DataError.invalid("时刻表缓存不可用")}
            data.copyBytes(to:ptr.assumingMemoryBound(to:UInt8.self),count:data.count)
            guard let parsed=js.objectForKeyedSubscript("AmtrakFeed")?.invokeMethod("parse",withArguments:[array]),js.exception==nil,
                  let json=js.objectForKeyedSubscript("JSON")?.invokeMethod("stringify",withArguments:[parsed])?.toString(),
                  json.first=="{",js.exception==nil else {throw DataError.invalid("Amtrak 时刻表校验未通过，原库已保留")}
            let destination=Self.usURL
            try FileManager.default.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
            guard let index=js.objectForKeyedSubscript("AmtrakFeed")?.invokeMethod("index",withArguments:[parsed]),
                  let rows=js.objectForKeyedSubscript("JSON")?.invokeMethod("stringify",withArguments:[index])?.toString(),js.exception==nil else{throw DataError.invalid("无法读取车站索引")}
            try Data(json.utf8).write(to:destination,options:.atomic)
            try Data(rows.utf8).write(to:destination.deletingPathExtension().appendingPathExtension("index"),options:.atomic)
            if lastPack?.0=="us" {lastPack=nil}
        }
        downloadTask=task
        defer{downloadTask=nil}
        try await task.value
    }

    func shape(_ id:String) throws ->[Coordinate] {
        if let hit=lastPack,hit.0=="us",
           let path=hit.3.forProperty("shapes")?.forProperty(id)?.toArray() as? [[Double]],path.count>=2,
           path.allSatisfy({$0.count==2&&Coordinate($0[0],$0[1]).isValid}) {return path.map{Coordinate($0[0],$0[1])}}
        struct ShapeTable:Decodable {let shapes:[String:[[Double]]]}
        let data=try Data(contentsOf:Self.usURL,options:.mappedIfSafe)
        guard let points=try JSONDecoder().decode(ShapeTable.self,from:data).shapes[id],points.count>=2 else {throw DataError.invalid("该车缺少计划轨迹")}
        return try points.map { p in
            guard p.count==2,Coordinate(p[0],p[1]).isValid else{throw DataError.invalid("轨迹坐标无效")}
            return Coordinate(p[0],p[1])
        }
    }
    func timetable(provider:String,trip:String,day:String,boardingStop:String,stopIndex:Int?=nil) throws ->RailTimetable {
        guard let pack=lastPack,pack.0==provider else{throw DataError.invalid("列车计划已切换，请重新展开本站发车")}
        let context=pack.1,engine=pack.2
        context.exception=nil
        guard let value=engine.invokeMethod("journey",withArguments:[pack.3,trip,day,boardingStop,stopIndex.map{NSNumber(value:$0) as Any} ?? NSNull()]),
              !value.isNull,!value.isUndefined,context.exception==nil,
              let json=context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify",withArguments:[value])?.toString(),
              context.exception==nil else{throw DataError.invalid(context.exception?.toString() ?? "无法读取全程时刻")}
        struct Plan:Decodable {
            struct Stop:Decodable {let station:String;let coordinate:[Double];let arrival:Int?;let departure:Int?}
            let id,serviceDate,timeZone,train,title,origin,destination,provider,version:String
            let boarding:Int
            let stops:[Stop]
        }
        let plan=try JSONDecoder().decode(Plan.self,from:Data(json.utf8))
        guard (2...250).contains(plan.stops.count),plan.stops.indices.contains(plan.boarding) else {
            throw DataError.invalid("全程停站不完整，无法模拟")
        }
        let stops=try plan.stops.map { stop ->RailTimetable.Stop in
            guard stop.coordinate.count==2 else{throw DataError.invalid("停站坐标不完整")}
            let coordinate=Coordinate(stop.coordinate[0],stop.coordinate[1])
            guard coordinate.isValid else{throw DataError.invalid("停站坐标无效")}
            return RailTimetable.Stop(stop.station,arrival:stop.arrival,departure:stop.departure,coordinate:coordinate)
        }
        let label=["fr":"SNCF 全国 GTFS 计划","nl":"荷兰 OVapi GTFS 计划","us":"Amtrak GTFS 计划"][provider] ?? "铁路运营方 GTFS 计划"
        let url=["fr":"https://transport.data.gouv.fr/datasets/horaires-des-lignes-ferroviaires-sncf",
                 "nl":"https://gtfs.ovapi.nl/nl/",
                 "us":"https://content.amtrak.com/content/gtfs/GTFS.zip"][provider] ?? "https://gtfs.org/"
        var timetable=RailTimetable(id:plan.id,train:plan.train,serviceDate:plan.serviceDate,timeZone:plan.timeZone,
            source:RailEvidence(title:label,url:url,retrievedOn:plan.version,
                note:"按 GTFS 运营时区播放，跨时区或夏令时切换时可能与车站当地钟表不同。"),
            stops:stops)
        timetable.selectedSection=plan.boarding...(stops.count-1)
        // Validate the chosen calls after slicing. Pickup and drop-off rules
        // can leave a non-public call outside the passenger section.
        _ = try timetable.passengerSection(indices:plan.boarding...(stops.count-1))
        return timetable
    }
    func route(_ timetable:RailTimetable,profile:RailRouteProfile) throws ->(route:RailTrackJourney,score:Double)? {
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.timeZone=TimeZone(secondsFromGMT:0)
        formatter.dateFormat="yyyy-MM-dd"
        let ranks=profile.memberTracks.compactMap { Int($0["atlas:position"] ?? "") }
        if !profile.memberTracks.isEmpty && ranks.count != profile.parts.count {throw DataError.invalid("线路顺序不明确")}
        return try matchedJourney(timetable,parts:profile.parts,id:profile.relationID,positions:ranks,
            evidence:RailEvidence(title:(ranks.isEmpty ? "OpenRailwayMap 列车线路关系 · ":"OSM 轨道成员 · ")+profile.label,url:profile.sourceURL,
                retrievedOn:formatter.string(from:profile.fetchedAt),
                note:"按计划停站顺序与轨道几何逐段匹配，仅供沿线旅行模拟。"))
    }
    func scheduledRoute(_ timetable:RailTimetable,shapeID:String) throws ->(route:RailTrackJourney,score:Double)? {
        let path=try shape(shapeID)
        return try matchedJourney(timetable,parts:[path],id:"amtrak:"+shapeID,
            evidence:RailEvidence(title:"Amtrak GTFS 计划轨迹",url:"https://content.amtrak.com/content/gtfs/GTFS.zip",
                retrievedOn:timetable.source.retrievedOn,note:"按计划轨迹、站序和到发时刻模拟。"))
    }
    private func matchedJourney(_ timetable:RailTimetable,parts:[[Coordinate]],id:String,positions:[Int]=[],evidence:RailEvidence) throws ->(route:RailTrackJourney,score:Double)? {
        guard timetable.stops.allSatisfy({$0.coordinate != nil}),let engine=lastPack?.2,
              let context=lastPack?.1 else {throw DataError.invalid("这趟车缺少可匹配的车站坐标")}
        context.exception=nil
        var geometry:[String:Any]=["parts":parts.map{$0.map{[$0.latitude,$0.longitude]}}]
        if !positions.isEmpty {geometry["positions"]=positions}
        let stops=timetable.stops.map{["station":$0.station,"coordinate":[$0.coordinate!.latitude,$0.coordinate!.longitude]] as [String:Any]}
        guard JSONSerialization.isValidJSONObject(geometry),JSONSerialization.isValidJSONObject(stops),
              let data=engine.invokeMethod("matchedRoute",withArguments:[geometry,stops]) else {
            throw DataError.invalid(context.exception?.toString() ?? "无法检查列车和线路的站序")
        }
        if data.isNull||data.isUndefined{return nil}
        guard let json=context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify",withArguments:[data])?.toString(),
              let object=try JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any],
              let raw=object["legs"] as? [[[Double]]],raw.count==timetable.stops.count-1 else {
            throw DataError.invalid(context.exception?.toString() ?? "没有连续匹配到整段列车线路")
        }
        let legs=try raw.map { part ->[Coordinate] in
            let points=try part.map { pair ->Coordinate in
                guard pair.count==2 else{throw DataError.invalid("列车线路坐标不完整")}
                let point=Coordinate(pair[0],pair[1])
                guard point.isValid else{throw DataError.invalid("列车线路坐标无效")}
                return point
            }
            guard points.count>=2 else{throw DataError.invalid("至少有一个经停区间没有连续轨道")}
            return points
        }
        let route=RailTrackJourney(id:"\(id)/\(timetable.id)",train:timetable.train,
            serviceDate:timetable.serviceDate,stations:timetable.stops.map(\.station),legs:legs,source:evidence)
        try route.validate(for:timetable)
        let mean = (object["meanStationOffsetMetres"] as? NSNumber)?.doubleValue ?? 0
        let maximum = (object["maxStationOffsetMetres"] as? NSNumber)?.doubleValue ?? 0
        return (route,mean+maximum*0.25)
    }
    func read(item:RailwaySelection,online:Bool,offset:Int,link:MajorBoard.Option?,secondary:Bool=false,sampleTime:Date?=nil,
              show:@MainActor @Sendable (MajorBoard,String)->Void) async throws {
        try Task.checkCancellation()
        let folder=MapContextFiles.directory.appendingPathComponent("major")
        if scriptRuntime==nil {
            guard let js=JSContext() else {throw DataError.invalid("列车资料组件未载入")}
            js.evaluateScript(try String(contentsOf:folder.appendingPathComponent("major.js"),encoding:.utf8))
            guard let api=js.objectForKeyedSubscript("MajorRail"),js.exception==nil else{throw DataError.invalid("站牌组件初始化失败")}
            scriptRuntime=(js,api)
        }
        guard let (js,api)=scriptRuntime else{return}
        js.exception=nil
        let p:[String:Any]=["lat":item.coordinate.latitude,"lon":item.coordinate.longitude,"name":item.name,"pid":item.tags["atlas:providerID"] ?? "",
             "mode":item.tags["station"] ?? item.tags["railway"] ?? "","uic":item.tags["uic_ref"] ?? "",
             "alias":["name","name:en","name:zh","name:ja","local_name"].compactMap{item.tags[$0]}]
        guard let key=api.invokeMethod("region",withArguments:[p])?.toString(),["us","fr","nl","stations"].contains(key) else{return}
        if key=="us" && !FileManager.default.fileExists(atPath:Self.usURL.path) {
            await show(MajorBoard(departures:[],notes:["Amtrak 计划表按需下载到本机。"],options:[]),"us-install")
            return
        }
        let pack:JSValue
        let engine:JSValue
        let context:JSContext
        if let prior=lastPack,prior.0==key {
            context=prior.1;engine=prior.2;pack=prior.3
            context.exception=nil
        }else{
            let path=key=="us" ? Self.usURL:folder.appendingPathComponent(key+".json")
            let text=try String(contentsOf:path,encoding:.utf8)
            guard let parsed=js.objectForKeyedSubscript("JSON")?.invokeMethod("parse",withArguments:[text]),js.exception==nil else{throw DataError.invalid("运营数据无法读取")}
            context=js;engine=api;pack=parsed
            lastPack=(key,context,engine,pack)
        }
        let now=(sampleTime ?? Date()).timeIntervalSince1970*1000
        if secondary {
            guard key=="stations",engine.invokeMethod("area",withArguments:[p])?.toString()=="jr" else{return}
            let urls=engine.invokeMethod("extra",withArguments:[p,pack])?.forProperty("urls")?.toArray() as? [String] ?? []
            context.exception=nil
            var responses=[String](),failure=false
            func update() throws -> MajorBoard {
                let input:Any=responses.isEmpty ? NSNull() as Any : responses
                guard let value=engine.invokeMethod("related",withArguments:[p,pack,now,input])?.toDictionary(),context.exception==nil else {throw DataError.invalid("JR 所选车站资料暂时无法解析")}
                var b=try JSONDecoder().decode(MajorBoard.self,from:JSONSerialization.data(withJSONObject:value))
                if failure {b.notes.append("部分方向暂未返回资料")}
                return b
            }
            let first=try update()
            if !first.notes.isEmpty || !first.options.isEmpty {await show(first,"central")}
            if online && !urls.isEmpty {
                for url in urls {
                    try Task.checkCancellation()
                    do {
                        let data=try await network(url)
                        if let raw=String(data:data,encoding:.utf8) { responses.append(raw) }
                    }catch{failure=true}
                }
                try Task.checkCancellation()
                try await show(update(),"central")
            }
            return
        }
        guard let m=engine.invokeMethod("planFor",withArguments:[p,pack,now,offset]),!m.isNull,!m.isUndefined,
          let kind=m.forProperty("kind")?.toString(),let url=link?.url ?? m.forProperty("url")?.toString() else{return}
        func result(_ value:Any,_ selection:Any) throws ->MajorBoard {
            context.exception=nil
            guard let data=engine.invokeMethod("serviceInfo",withArguments:[m,pack,value,(sampleTime ?? Date()).timeIntervalSince1970*1000,offset,selection])?.toString(),
                  context.exception==nil else {throw DataError.invalid(context.exception?.toString() ?? "无法解析站牌")}
            return try JSONDecoder().decode(MajorBoard.self,from:Data(data.utf8))
        }
        var initial=try result(NSNull(),NSNull())
        if !online {initial.notes.append("离线模式 · 仅显示随包资料")}
        try Task.checkCancellation()
        await show(initial,kind)
        guard online,offset==0 else{return}
        do{
            try Task.checkCancellation()
            let bytes=try await network(url)
            try Task.checkCancellation()
            let payload:Any
            if kind=="nl" || kind=="fr" {
                // Uint8Array backed by a JS-owned buffer, never interpreted as a program.
                let a=context.objectForKeyedSubscript("Uint8Array")!.construct(withArguments:[bytes.count])!
                guard let ptr=JSObjectGetTypedArrayBytesPtr(context.jsGlobalContextRef,a.jsValueRef,nil) else{throw DataError.invalid("无法读取实时数据")}
                bytes.copyBytes(to:ptr.assumingMemoryBound(to:UInt8.self),count:bytes.count)
                payload=a
            }else{
                guard let raw=String(data:bytes,encoding:.utf8) else{throw DataError.invalid("站牌编码无效")}
                payload=raw
            }
            var option:Any=NSNull()
            if let link {option=try JSONSerialization.jsonObject(with:JSONEncoder().encode(link))}
            let value=try result(payload,option)
            try Task.checkCancellation()
            await show(value,kind)
        }catch{
            try Task.checkCancellation()
            initial.notes.append("未取得当日更新 · "+error.localizedDescription)
            await show(initial,kind)
        }
    }
}

struct MajorPanel:View {
    let item:RailwaySelection
    let online:Bool
    let refresh:Int
    let search:String
    let services:[StationOperationResult.Service]
    var secondary=false
    @EnvironmentObject private var map:RailwayMapStore
    @State private var output:MajorBoard?
    @State private var selected=""
    @State private var kind=""
    @State private var offset=0
    @State private var trail=[MajorBoard.Option]()
    @State private var limit=8
    @State private var working=false
    @State private var error=""
    @State private var localRevision=0
    @State private var receiving=false
    @State private var journeyRowID=""
    @State private var journeyMessage=""
    @State private var journeyTask:Task<Void,Never>?
    @State private var journeyToken=UUID()
    private var key:String { "\(item.id)-\(online)-\(refresh)-\(offset)-\(localRevision)-\(trail.last?.url ?? "")" }
    private var feedButton:some View {
        Button {
            receiving=true;error=""
            Task {
                defer{receiving=false}
                do {try await MajorReader.shared.installAmtrak();map.reloadOperatorPins();localRevision+=1}
                catch{self.error=error.localizedDescription}
            }
        } label:{
            Label(receiving ? "正在读取 Amtrak…":kind=="us" ? "更新本机 Amtrak 计划表":"下载 Amtrak 官方计划表（约 20 MB）",
                  systemImage:"arrow.down.circle")
        }.disabled(receiving || !online)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            if let value=output {
                Divider()
                HStack(spacing:7){
                    RoundedRectangle(cornerRadius:2).fill(Color.accentColor).frame(width:4,height:17)
                    Text(secondary ? "新干线与地区公告":"本站发车").font(.headline)
                    Spacer(minLength:4)
                    if working { ProgressView().controlSize(.small) }
                    Text(["us":"Amtrak","us-install":"Amtrak","fr":"SNCF","nl":"OVapi","de":"DBF","gb":"National Rail","jr":"JR 东日本","central":"JR 东海"][kind] ?? "")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                if kind=="us-install" {feedButton}
                if ["fr","nl","us"].contains(kind) {
                    Picker("车站当地日期",selection:$offset){
                        Text("昨天").tag(-1);Text("今天").tag(0);Text("明天").tag(1)
                        ForEach(2...7,id:\.self){i in Text("\(i) 天后").tag(i)}
                    }
                }
                if !trail.isEmpty {Button("返回上一级"){trail.removeLast()}}
                if let summary=value.notes.first {
                    Text(summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                if value.notes.count>1 {
                    let failed=value.notes.contains{$0.contains("未取得") || $0.contains("异常") || $0.contains("过期")}
                    DisclosureGroup(failed ? "更新受限 · 查看原因":"时刻与来源") {
                        ForEach(Array(value.notes.dropFirst().enumerated()),id:\.offset){_,text in
                            Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }.font(.caption)
                }
                if value.companies.count>1 {
                    Picker("班次运营商",selection:$selected){
                        Text("全部").tag("")
                        ForEach(value.companies,id:\.self){Text($0).tag($0)}
                    }
                }
                if !journeyMessage.isEmpty {
                    Text(journeyMessage).font(.caption).foregroundStyle(journeyMessage.hasPrefix("已开始") ? Color.secondary : Color.orange)
                        .fixedSize(horizontal:false,vertical:true)
                }
                entries(value)
                if kind=="us" {feedButton.font(.caption)}
                Divider()
            }
            if !error.isEmpty {Text(error).font(.caption)}
        }.task(id:key){
            working=true;limit=8;selected="";error="";output=nil
            journeyMessage=""
            journeyTask?.cancel();journeyTask=nil;journeyRowID=""
            do {
                try await MajorReader.shared.read(item:item,online:online,offset:offset,link:trail.last,secondary:secondary){board,k in
                    if !Task.isCancelled {output=board;kind=k}
                }
            } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
            if !Task.isCancelled {working=false}
        }.onChange(of:search){_,_ in limit=8}
            .onDisappear { journeyTask?.cancel() }
    }
    private func candidate(_ row:MajorBoard.Departure)->RailRoute? {
        func norm(_ value:String)->String {
            value.lowercased().replacingOccurrences(of:"hauptbahnhof",with:"hbf").filter{$0.isLetter || $0.isNumber}
        }
        let keys=Set([row.line ?? "",row.service].map(norm).filter{!$0.isEmpty})
        guard !row.to.isEmpty,!keys.isEmpty else{return nil}
        let matches=services.filter { s in
            guard !s.to.isEmpty,norm(s.to)==norm(row.to),
                  s.ref.components(separatedBy:" / ").contains(where:{keys.contains(norm($0))}) else{return false}
            return row.company.isEmpty || s.agency.isEmpty || s.agency.components(separatedBy:";").contains(where:{norm($0)==norm(row.company)})
        }
        return matches.count==1 ? matches[0].route:nil
    }
    @ViewBuilder private func entries(_ value:MajorBoard)->some View{
        let rows=selected.isEmpty && search.isEmpty ? value.departures : value.departures.filter{r in
            (selected.isEmpty||r.company==selected) && (search.isEmpty || [r.service,r.company,r.to,r.line ?? "",r.when,r.detail,r.description ?? ""].joined(separator:" ").localizedCaseInsensitiveContains(search))
        }
        let links=value.options.filter{$0.drill && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))}
        if !rows.isEmpty {Text("匹配 \(rows.count) 条 · 车站当地时间").font(.caption)}
        if rows.isEmpty && !value.departures.isEmpty {Text("未找到匹配班次。").font(.caption)}
        ForEach(Array(rows.prefix(limit).enumerated()),id:\.offset){_,row in
            VStack(alignment:.leading,spacing:3){
                DepartureSummary(row:row)
                if let via=row.via,!via.isEmpty {
                    DisclosureGroup("经由及沿线站点"){
                        Text([row.origin,row.description].compactMap{$0}.joined(separator:" · ")).font(.caption)
                        if let stops=row.stops,let points=row.points,stops.count==points.count {
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(stops.indices,id:\.self){i in
                                        Button(stops[i]){
                                            let coords=points[i]
                                            guard coords.count==2 else{return}
                                            let pin=RailStation(id:"service/\(kind)/\(coords[0])/\(coords[1])",name:stops[i],
                                                coordinate:Coordinate(coords[0],coords[1]),tags:["railway":"station","atlas:source":kind])
                                            map.select(RailwayMapStore.item(pin))
                                        }
                                    }
                                }
                            }
                        } else { Text(via.joined(separator:" → ")).font(.caption).textSelection(.enabled) }
                    }.font(.caption)
                }
                if let r=candidate(row) {
                    Button("查看同编号、同方向的 OSM 线路"){map.focusRelation(r)}
                        .buttonStyle(.bordered).disabled(!online)
                }
                if kind=="us",let shape=row.shape,!shape.isEmpty {
                    Button("查看 Amtrak 计划线路") {
                        Task {
                            do {
                                let path=try await MajorReader.shared.shape(shape)
                                guard map.selection?.id==item.id else{return}
                                map.focusScheduledPath(row.service+" · "+row.when,points:path)
                            }catch{self.error=error.localizedDescription}
                        }
                    }.buttonStyle(.bordered)
                }
                if ["fr","nl","us"].contains(kind),let trip=row.id,let day=row.day,let stop=row.stop {
                    if kind=="us" {Text("播放按美东运营时区，站牌按车站当地时间。").font(.caption).foregroundStyle(.secondary)}
                    Button(journeyRowID==trip ? "正在匹配线路…" : "从本站开始沿线旅行",systemImage:"play.fill") {
                        journeyTask?.cancel()
                        let token=UUID()
                        journeyToken=token
                        journeyRowID=trip
                        journeyMessage="正在核对运营日、本站时刻和连续铁路线路…"
                        let destination=row.to.folding(options:.diacriticInsensitive,locale:.current)
                            .filter{$0.isLetter || $0.isNumber}
                        let exactCandidate=candidate(row)
                        let candidates=(exactCandidate.map{[$0]} ?? services.filter { ["train","railway"].contains($0.mode.lowercased()) }
                            .map(\.route)).sorted {
                                let a=$0.tags["to",default:""].folding(options:.diacriticInsensitive,locale:.current)
                                    .filter{$0.isLetter || $0.isNumber}
                                let b=$1.tags["to",default:""].folding(options:.diacriticInsensitive,locale:.current)
                                    .filter{$0.isLetter || $0.isNumber}
                                return (a==destination ? 0:1)<(b==destination ? 0:1)
                            }.prefix(12)
                        journeyTask=Task {
                            defer { if journeyToken==token { journeyRowID="" } }
                            do {
                                guard online,map.mapMode == .apple else {throw DataError.invalid("需要联网读取列车线路，离线模式不启动。")}
                                guard output?.departures.contains(where:{$0.id==trip && $0.day==day && $0.stop==stop}) == true else {
                                    throw DataError.invalid("车站发车记录已更新，请重新选择。")
                                }
                                let full=try await MajorReader.shared.timetable(provider:kind,trip:trip,day:day,boardingStop:stop,stopIndex:row.index)
                                guard full.stops.indices.contains(full.selectedSection?.lowerBound ?? -1) else {
                                    throw DataError.invalid("本站上车位置未能对应到完整时刻。")
                                }
                                let first=full.selectedSection!.lowerBound
                                let passenger=try full.passengerSection(indices:first...(full.stops.count-1))
                                var matches:[(route:RailTrackJourney,score:Double)] = []
                                if kind=="us",let shape=row.shape,!shape.isEmpty,
                                   let hit=try await MajorReader.shared.scheduledRoute(passenger,shapeID:shape) {
                                    matches.append(hit)
                                }
                                let direct=candidates.filter { c in
                                    !destination.isEmpty && c.tags["to",default:""].folding(options:.diacriticInsensitive,locale:.current)
                                        .filter{$0.isLetter || $0.isNumber} == destination
                                }
                                let options=direct.isEmpty ? Array(candidates) : Array(direct)
                                for candidate in options.prefix(matches.isEmpty ? (exactCandidate == nil ? 6 : 1) : 0) {
                                    try Task.checkCancellation()
                                    do {
                                        let profile=try await map.journeyRouteProfile(candidate)
                                        if let match=try await MajorReader.shared.route(passenger,profile:profile) {
                                            let duplicate=matches.contains { item in
                                                let lhs=item.route.legs,rhs=match.route.legs
                                                return lhs.count==rhs.count && zip(lhs,rhs).allSatisfy { a,b in
                                                    a.count==b.count && zip(a,b).allSatisfy { p,q in
                                                        RailTrackJourney.metres(p,q)<0.1
                                                    }
                                                }
                                            }
                                            if !duplicate {matches.append(match)}
                                        }
                                    } catch {
                                        try Task.checkCancellation()
                                        continue
                                    }
                                }
                                matches.sort{$0.score<$1.score}
                                if matches.count>1 && matches[1].score-matches[0].score<30 {
                                    throw DataError.invalid("已找到多个同样接近的列车线路，无法唯一确定实际径路，未启动。")
                                }
                                let route=matches.first?.route
                                guard let route else {
                                    throw DataError.invalid(candidates.isEmpty
                                        ? "已找到这趟车的计划，但本站没有可核对的 OSM 列车线路，未启动。"
                                        : "已找到这趟车和全程计划；候选线路未能与所有经停站连续匹配，未启动。")
                                }
                                try Task.checkCancellation()
                                guard journeyToken==token,online,map.mapMode == .apple,
                                      output?.departures.contains(where:{$0.id==trip && $0.day==day && $0.stop==stop && $0.index==row.index})==true else {return}
                                try map.journeyPlayer.start(passenger,route:route)
                                map.message="已开始 \(passenger.train) · \(passenger.stops.first!.station) → \(passenger.stops.last!.station) · GTFS \(passenger.timeZone)"
                                map.isError=false
                                journeyMessage="已开始沿线旅行 · \(passenger.train) · \(route.source.title)"
                            } catch {
                                if !Task.isCancelled && journeyToken==token {
                                    journeyMessage=error.localizedDescription
                                    map.message=error.localizedDescription
                                    map.isError=true
                                }
                            }
                        }
                    }.buttonStyle(.bordered).disabled(journeyRowID==trip || !online || working)
                }
            }.padding(.vertical,7).padding(.horizontal,9)
                .background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                .textSelection(.enabled)
        }
        ForEach(Array(links.prefix(limit).enumerated()),id:\.offset){_,option in
            Button {
                var next=option
                next.line=trail.first?.name.components(separatedBy:" · ").first
                trail.append(next)
            }label:{
                HStack(spacing:6){
                    Text(option.name).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:3)
                    Image(systemName:"chevron.right").font(.caption)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
            }.buttonStyle(.borderless).disabled(!online||working)
        }
        if rows.count>limit || links.count>limit {Button("再显示 20 条"){limit+=20}}
        ForEach(Array(value.options.filter{!$0.drill}.enumerated()),id:\.offset){_,option in
            if let u=URL(string:option.url),u.scheme=="https"{Link(option.name,destination:u).font(.caption)}
        }
    }
}
private struct DepartureSummary:View {
    let row:MajorBoard.Departure
    private var status:String {row.badge ?? row.status ?? row.detail.components(separatedBy:" · ").first ?? "计划"}
    private var color:Color {
        if ["停运","取消","跳站","无此"].contains(where:status.contains){return .red}
        if ["晚 ","延误","未定"].contains(where:row.detail.contains){return .orange}
        return status=="计划" ? .secondary:.teal
    }
    var body:some View {
        HStack(alignment:.top,spacing:10){
            Text(row.when.suffix(5)).monospacedDigit().font(.title3.bold()).fixedSize().help(row.when)
            VStack(alignment:.leading,spacing:3){
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Text(row.service).font(.subheadline.bold()).fixedSize()
                        Spacer(minLength:0)
                        chip.fixedSize()
                    }
                    VStack(alignment:.leading,spacing:2){Text(row.service).font(.subheadline.bold());chip}
                }
                if !row.to.isEmpty{Text("往 "+row.to).font(.body.weight(.medium)).fixedSize(horizontal:false,vertical:true)}
                let other=row.note ?? row.detail.components(separatedBy:" · ").dropFirst().joined(separator:" · ")
                if !other.isEmpty || !row.company.isEmpty {
                    HStack(spacing:5) {
                        OperatorGlyph(name:row.company)
                        Text([row.company,other].filter{!$0.isEmpty}.joined(separator:" · "))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.accessibilityElement(children:.combine)
    }
    private var chip:some View{
        Text(status).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal,6).padding(.vertical,2).background(color.opacity(0.13),in:Capsule())
    }
}
