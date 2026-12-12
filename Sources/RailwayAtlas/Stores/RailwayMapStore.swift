import Combine
import Foundation
import MapKit
import RailwayCore
import SwiftUI

@MainActor
final class RailwayMapStore: ObservableObject {
    lazy var passportActivity = PassportActivityStore(directory: ExperienceStore.defaultDirectory.appendingPathComponent("PassportActivity-v1"))
    private var passportPlaybackObservation: AnyCancellable?
    lazy var journeyPlayer: RailMapPlayback = {
        let player = RailMapPlayback(map: self)
        passportPlaybackObservation = player.$timetable.compactMap { $0 }.sink { [weak self] timetable in
            self?.passportActivity.simulationStarted(timetable)
        }
        return player
    }()
    lazy var journeyWorkspace: ExperienceStore = {
        let model = ExperienceStore()
        model.map = self
        return model
    }()
    @Published var stationBoardPins: [RailStation] = [] { didSet { visibleNeedsRebuild = true } }
    @Published private(set) var lineFocus: MapLineFocus?
    @Published private(set) var cnInstalled = ChinaRailPackStore.Installed()
    @Published private(set) var cnPackStatus = ""
    @Published private(set) var cnDownloading = false
    private var nationalOverview: [RailLine] = []
    private var nationalDetail: [RailLine] = []
    private var offlineLines: [RailLine]?
    private var nationalTracksTask: Task<Void, Never>?
    private var nationalWindow: MapBounds?
    private var nationalLevel = -1
    private var nationalStarted = false

    private func prepareOfflinePacks() async {
        guard !nationalStarted else { return }
        nationalStarted = true
        cnInstalled = await ChinaRailPackStore.shared.installed()
        nationalOverview = await Task.detached(priority: .utility) { ChinaRailOffline.coarseLines() }.value
        if mapMode == .offline { updateOfflineLines(); rebuildIndex(); rebuildVisible() }
    }

    private func updateOfflineLines() {
        guard !nationalOverview.isEmpty || !nationalDetail.isEmpty else { offlineLines = nil; return }
        let ids = Set(nationalDetail.map(\.id))
        offlineLines = nationalOverview + (dataset?.lines ?? []).filter { !ids.contains($0.id) } + nationalDetail
    }

    func refreshOfflineTracks(force: Bool = false) {
        guard mapMode == .offline else { return }
        let zoom = displayZoom, level = zoom < 9 ? 0 : zoom < 12 ? 1 : 2
        let bounds = MapBounds(region: region)
        if !force, nationalLevel == level, let old = nationalWindow, old.contains(bounds) { return }
        nationalTracksTask?.cancel()
        let buffer = bounds.expanded(by: 0.35)
        nationalWindow = buffer; nationalLevel = level
        guard level > 0, !cnInstalled.cells.isEmpty else {
            if !nationalDetail.isEmpty { nationalDetail = []; updateOfflineLines(); rebuildIndex(); rebuildVisible() }
            return
        }
        let installed = cnInstalled
        nationalTracksTask = Task {
            do {
                let lines = try await ChinaRailPackStore.shared.visible(buffer, installed: installed, zoom: zoom)
                try Task.checkCancellation()
                guard mapMode == .offline else { return }
                nationalDetail = lines; updateOfflineLines(); rebuildIndex(); rebuildVisible()
            } catch {
                if !Task.isCancelled { cnPackStatus = error.localizedDescription; nationalWindow = nil }
            }
        }
    }

    func installOfflineRegion(_ scope: String) async {
        guard !cnDownloading, let manifest = ChinaRailOffline.manifest else { return }
        cnDownloading = true; cnPackStatus = "正在读取细轨…"
        defer { cnDownloading = false }
        do {
            try await ChinaRailPackStore.shared.install(scope, manifest: manifest) { [weak self] bytes, total in
                await self?.showOfflineProgress(bytes, total)
            }
            cnInstalled = await ChinaRailPackStore.shared.installed()
            cnPackStatus = "已保存，可在本地地图放大查看。"
            refreshOfflineTracks(force: true)
        } catch { cnPackStatus = error.localizedDescription + "。原有地图仍可使用。" }
    }

    private func showOfflineProgress(_ bytes: Int, _ total: Int) {
        cnPackStatus = String(format: "已校验 %.1f / %.1f MB", Double(bytes)/1e6, Double(total)/1e6)
    }

    @discardableResult private func showOfflineLine(_ row: ChinaRailOffline.Line, featureID: String? = nil) -> Bool {
        guard let drawing = try? ChinaRailOffline.drawing(row) else { return false }
        let paths = drawing.parts.compactMap { try? NationalJourneyPaths.decode($0, densify: false) }
        guard !paths.isEmpty else { return false }
        let pins = (drawing.stops + drawing.connections).map(\.pin)
        stationBoardPins = pins
        lineFocus = MapLineFocus(title: row.name, featureID: featureID, trackName: row.name,
                                 stopNames: Set(pins.map(\.name)), paths: paths, directory: true, offlineDrawing: drawing)
        fitLine(paths.flatMap { $0 } + pins.map(\.coordinate))
        labelRevision += 1; rebuildVisible()
        return true
    }

    func focusOffline(_ row: ChinaRailOffline.Line) {
        selection = nil; clearLineFocus()
        if !showOfflineLine(row) { cnPackStatus = "无法读取这条线路的离线轨迹。" }
    }

    func openNationalOfflineMap() {
        if mapMode != .offline { changeMode(.offline) }
        if lineFocus == nil { region = MapBounds.china.region; cameraRevision += 1 }
        rebuildVisible()
    }
    private var lineFitViewport: LineFitViewport?
    private var fittedLine: (bounds: MKMapRect, camera: Int)?

    var fittedDisplayRect: MKMapRect? {
        guard let fittedLine, fittedLine.camera == cameraRevision, let viewport = lineFitViewport else { return nil }
        let bounds = fittedLine.bounds
        guard alignment != .wgs84 else { return viewport.mapRect(for: bounds) }
        // Fit the displayed bounds when the Apple basemap uses a shifted datum.
        let nw = MKMapPoint(x: bounds.minX, y: bounds.minY).coordinate
        let se = MKMapPoint(x: bounds.maxX, y: bounds.maxY).coordinate
        let a = alignment.display(Coordinate(nw.latitude, nw.longitude)).mapPoint
        let b = alignment.display(Coordinate(se.latitude, se.longitude)).mapPoint
        return viewport.mapRect(for: MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                              width: abs(b.x - a.x), height: abs(b.y - a.y)))
    }

    var isFramingLine: Bool { fittedLine?.camera == cameraRevision }

    func releaseLineFit() {
        fittedLine = nil
        pendingDirection?.canFit = false
    }

    func updateLineFitViewport(_ viewport: LineFitViewport) {
        guard viewport.size.width > 0, viewport.size.height > 0, viewport != lineFitViewport else { return }
        lineFitViewport = viewport
        if let fittedLine, fittedLine.camera == cameraRevision {
            fitLineBounds(fittedLine.bounds)
        }
    }

    private func fitLine(_ points: [Coordinate]) {
        guard points.count >= 2 else { return }
        // Project only the corners of the geographic envelope, once per selection.
        let bounds = MapBounds(points: points)
        let nw = Coordinate(bounds.north, bounds.west).mapPoint
        let se = Coordinate(bounds.south, bounds.east).mapPoint
        fitLineBounds(MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y))
    }

    private func fitLineBounds(_ bounds: MKMapRect) {
        let viewport = lineFitViewport ?? LineFitViewport(size: CGSize(width: viewportWidth, height: viewportHeight))
        guard let fitted = viewport.region(for: bounds) else { return }
        region = fitted
        cameraRevision += 1
        fittedLine = (bounds, cameraRevision)
    }
    private(set) var directions = MetroDirectionCatalog()
    private let cityReader = MetroCityReader()
    @Published var directionCity: MetroDirectionCatalog.City?
    @Published var directionStatus = "放大到城市后自动加载线路和站序。"
    private var directionTask: Task<Void,Never>?
    private var requestedCity: String?
    private var retryCityAfter = Date.distantPast
    private var pendingDirection: (id: String, canFit: Bool, camera: Int)?
    private var manualRequest = false

    func chooseDirectionCity(_ city: MetroCitySpec, centerMap: Bool) {
        if centerMap {
            selection = nil
            region = city.area.region
            cameraRevision += 1
        }
        loadDirections(city,manual:true)
    }

    func loadDirections(_ city: MetroCitySpec, manual: Bool = false) {
        if !manual, manualRequest, directionTask != nil { return }
        if !manual, requestedCity == city.id, directionTask != nil || directionCity?.id == city.id || retryCityAfter > Date() {return}
        directionTask?.cancel()
        manualRequest=manual
        requestedCity=city.id
        directionStatus="正在读取\(city.name)的城轨资料…"
        let online=mapMode == .apple
        directionTask=Task {
            do {
                if !manual {try await Task.sleep(for:.milliseconds(400))}
                let result=try await cityReader.load(city,online:online,refresh:manual)
                try Task.checkCancellation()
                directions.accept(result)
                directionCity=result
                directionStatus=result.routes.isEmpty ? "\(city.name) · 此范围暂未收录城轨线路" : "\(city.name) · \(result.routes.count) 条方向记录 · \(result.sourceDate)"
                if let request = pendingDirection, let entry = directions.entries[request.id] {
                    let fit = request.canFit && (isFramingLine || request.camera == cameraRevision)
                    showMetroDirection(entry, fit: fit, recordBrowse: false)
                }
            } catch {
                guard !Task.isCancelled else {return}
                directionStatus="\(city.name) · \(error.localizedDescription)"
                retryCityAfter=Date().addingTimeInterval(90)
            }
            directionTask=nil;manualRequest=false
        }
    }
    func loadViewportDirections() {
        guard displayZoom >= 9 else { return }
        loadDirections(MetroCitySpec.at(Coordinate(region.center.latitude,region.center.longitude)))
    }

    func clearLineFocus() {
        pendingDirection=nil
        releaseLineFit()
        guard lineFocus != nil else { return }
        lineFocus = nil
        if !stationBoardPins.isEmpty { stationBoardPins = []; rebuildVisible() }
        labelRevision += 1
    }

    func focusRelation(_ route: RailRoute) {
        focusRelation(route, near: Coordinate(region.center.latitude, region.center.longitude), selectedLine: nil)
    }

    private func focusRelation(_ route: RailRoute, near location: Coordinate, selectedLine: RailLine?) {
        if let entry = directions.entries[route.id] {
            showMetroDirection(entry, fit: true, recordBrowse: selectedLine == nil)
            return
        }
        if selectedLine == nil { passportActivity.browseLine(route.id, name: route.name) }
        clearLineFocus()
        let overview = nationalMetroSnapshot?.lines ?? []
        var seen = Set<String>()
        let paths = (activeLines + overview).compactMap { line -> [Coordinate]? in
            guard line.routes?.contains(where: { $0.id == route.id }) == true, seen.insert(line.id).inserted else { return nil }
            return line.coordinates
        }
        lineFocus = MapLineFocus(title: route.name, featureID: selectedLine?.id, routeKey: route.visibilityKey,
                                 relationID: route.id, paths: paths,
                                 pathColor: (route.tags["colour"] ?? route.tags["color"]).flatMap(RailColor.init))
        fitLine(paths.flatMap { $0 })
        pendingDirection = (route.id, true, cameraRevision)
        loadDirections(MetroCitySpec.at(location))
        labelRevision += 1
    }

    func showMetroDirection(_ entry: MetroDirectionCatalog.Entry, fit: Bool, recordBrowse: Bool = true) {
        pendingDirection = nil
        let direction = entry.direction, paths = direction.paths
        if fit && recordBrowse { passportActivity.browseLine(direction.id, name: direction.name) }
        var ids = Set<String>()
        let pins = direction.stops.compactMap { stop -> RailStation? in
            guard let location = stop.location, ids.insert(stop.id).inserted else { return nil }
            return RailStation(id: stop.id, name: stop.name, coordinate: location,
                               tags: ["railway":"station","station":direction.type,"atlas:osm":stop.id,
                                      "atlas:source":"OpenStreetMap · \(entry.city)"],
                               routes: (directions.byStop[stop.id] ?? [direction]).map(\.route))
        }
        stationBoardPins = pins
        lineFocus = MapLineFocus(title: direction.name, paths: paths, pathColor: RailColor(direction.color),
                                 directionID: direction.id, directionStops: ids)
        #if os(macOS)
        inspectorPane = .feature; inspectorVisible = true
        #endif
        if fit {
            let points = paths.flatMap { $0 } + pins.map(\.coordinate)
            fitLine(points)
        }
        labelRevision += 1
        rebuildVisible()
    }

    func focusDirectoryLine(_ title: String, names: [String], fit: Bool,
                            inspection: InspectionLine? = nil, owner: String? = nil, drawing: InspectionLineAtlas.Drawing? = nil) {
        if fit || lineFocus?.title != title { passportActivity.browseLine("directory/\(title)", name: title) }
        let stops = Set(names)
        let pins = NationalDirectoryPins.all.filter { stops.contains($0.name) }
        let paths = drawing?.parts ?? MapContextFiles.parts(title, stops: stops)
        if lineFocus?.directory != true || lineFocus?.title != title || lineFocus?.stopNames != stops ||
            (owner != nil && lineFocus?.inspectionOwner != owner) {
            stationBoardPins = pins
            let physical = MapContextFiles.physicalLines.first { $0.value.title == title }
            lineFocus = MapLineFocus(title: title, trackName: physical?.key ?? title, stopNames: stops,
                                     paths: paths, pathColor: physical?.value.color, directory: true, inspectionOwner: owner,
                                     inspectionDirectory: inspection, inspectionSummary: inspection.flatMap { drawing?.note(for: $0) })
            labelRevision += 1
        }
        if fit {
            fitLine(paths.flatMap { $0 } + pins.map(\.coordinate))
        }
        rebuildVisible()
    }

    func showInspectionLine(_ line: InspectionLine, report: JourneyInspection) async throws {
        let drawing = try await InspectionLineAtlas.shared.drawing(line, report: report)
        try Task.checkCancellation()
        prepareInspectionFocus()
        focusDirectoryLine(line.title, names: line.stops.map(\.name), fit: true, inspection: line,
                           owner: report.table.id, drawing: drawing)
    }

    func showInspectionLayers(_ layers: [InspectionLayer], title: String, owner: String, summary: String? = nil) {
        prepareInspectionFocus()
        guard !layers.isEmpty else { return }
        lineFocus = MapLineFocus(title: title, inspectionOwner: owner, inspectionLayers: layers, inspectionSummary: summary)
        fitLine(layers.flatMap { $0.parts.flatMap { $0 } })
        labelRevision += 1
        rebuildVisible()
    }

    /// 护照足迹直接画到主地图，沿用主地图的相机适配和“恢复全图”退出方式。
    func showFootprint(_ paths: [[Coordinate]], summary: String? = nil) {
        guard !paths.isEmpty else { return }
        if journeyPlayer.mode == .history { journeyPlayer.stop() }
        if journeyPlayer.mode == .train && journeyPlayer.follow { journeyPlayer.browse() }
        if selection != nil { selection = nil }
        clearLineFocus()
        lineFocus = MapLineFocus(title: "实乘足迹", inspectionOwner: "passport-footprint",
                                 inspectionLayers: [InspectionLayer(ink: .first, parts: paths)],
                                 inspectionSummary: summary)
        fitLine(paths.flatMap { $0 })
        labelRevision += 1
        rebuildVisible()
    }

    private func prepareInspectionFocus() {
        if journeyPlayer.mode == .history { journeyPlayer.stop() }
        if journeyPlayer.mode == .train && journeyPlayer.follow { journeyPlayer.browse() }
        if selection != nil { selection = nil }
        clearLineFocus()
        #if os(macOS)
        inspectorPane = .feature
        inspectorVisible = true
        #endif
    }
    @Published var experienceLines: [ExperienceMapLine] = []
    @Published var experienceMarker: Coordinate?
    @Published var ridePlace: RidePlace?
    @Published var experienceGeometryRevision = 0
    @Published var historyMapActive = false { didSet { scheduleStationLayouts() } }
    var applyingConfiguration = false
    @Published var renderSettings = RailRenderSettings() { didSet { rebuildVisible() } }
    private var stationTrackCategories: [String: RailCategory] = [:]
    private var prepared = PreparedMapData(lines: [], stations: [])
    private var focusedIndices: (UUID, [Int])?
    func focusedLines(_ focus: MapLineFocus) -> [RailLine] {
        if focus.offlineDrawing != nil { return [] }
        guard focus.featureID != nil || focus.routeKey != nil || focus.trackName != nil else { return [] }
        let lines = activeLines
        if focusedIndices?.0 != focus.revision {
            focusedIndices = (focus.revision, lines.indices.filter { focus.includes(lines[$0]) })
        }
        var policy = visibilityPolicy
        policy.automaticDetail = false
        return (focusedIndices?.1 ?? []).compactMap { i in
            policy.visible(lines[i], facts: prepared.lines[i].display, suppressed: prepared.lines[i].suppressed)
        }
    }
    private var preparedStyles: [RailAppearance] = []
    private var styleSettings: RailRenderSettings?
    private var styleMetroColors = true
    private var renderBounds: MapBounds?
    private var renderBuffer: Double?
    private var candidateLines: [Int] = []
    private var candidateStations: [Int] = []
    private var linePaths: [String: CGPath] = [:]
    private var pathCoordinates: [String: [Coordinate]] = [:]
    private(set) var clippedGeometry: [String: [[Coordinate]]] = [:]
    private var groupedPaths: [RailAppearance: (ids: [String], path: CGPath, token: UUID)] = [:]
    private var previousVisibility: VisibilityState?
    private var visibleNeedsRebuild = true
    private struct VisibilityState: Equatable {
        let level: Int
        let categories: Set<RailCategory>
        let networks: Set<RailNetwork>
        let forcedCategories: Set<RailCategory>
        let forcedNetworks: Set<RailNetwork>
        let hiddenRoutes: Set<String>
        let automatic: Bool
        let urbanTransitPriority: Bool
        let nationalMetroOverview: Bool
        let stations: Bool
        let metroColors: Bool
        let settings: RailRenderSettings
    }
    var viewportBounds: MapBounds {
        mapMode == .apple ? MapBounds(region: region) : RailProjection(
            region: region, size: CGSize(width: viewportWidth, height: viewportHeight)).visibleBounds
    }
    func stationAppearance(_ station: RailStation) -> StationAppearance {
        let width = stationTrackCategories[station.id].map {
            RailAppearance(category: $0, colors: []).lineWidth(zoom: displayZoom, settings: renderSettings)
        }
        let style = station.appearance(showMetroColors: showsMetroColors, lineWidth: width, zoom: displayZoom, settings: renderSettings)
        guard lineFocus?.includes(station) == true else { return style }
        let hasRouteColour = showsMetroColors && (station.routes ?? []).contains { $0.color != nil }
        let tagged = (station.tags["colour"] ?? station.tags["color"]).flatMap(RailColor.init)
        let category = RailCategory.classify(station.tags)
        let fallback = category == .unknown || category == .urban ? renderSettings.focusInk : category.color
        return StationAppearance(kind: style.kind, radius: max(4.5, style.radius + 1.2), filled: style.filled,
            colors: hasRouteColour ? style.colors : [tagged ?? fallback])
    }
    func appearance(_ line: RailLine) -> RailAppearance {
        line.appearance(showMetroColors: showsMetroColors, depotBrightness: renderSettings.depotBrightness)
    }
    @Published var dataset: RailwayDataset?
    @Published var searchText = ""
    @Published var categories: Set<RailCategory> = Set(RailCategory.allCases) { didSet { rebuildVisible() } }
    @Published var showsStations = true { didSet { rebuildVisible() } }
    @Published var showsStationLayouts = true { didSet { persist(showsStationLayouts, "railway.stationLayouts"); scheduleStationLayouts() } }
    @Published var showsStationOutlines = true { didSet { persist(showsStationOutlines, "railway.stationOutlines"); scheduleStationLayouts() } }
    @Published var showsConcourses = true { didSet { persist(showsConcourses, "railway.stationConcourses"); scheduleStationLayouts() } }
    @Published var showsPlatforms = true { didSet { persist(showsPlatforms, "railway.platforms"); scheduleStationLayouts() } }
    @Published var showsPassengerPassages = true { didSet { persist(showsPassengerPassages, "railway.passengerPassages"); scheduleStationLayouts() } }
    @Published var showsPlatformNumbers = true { didSet { persist(showsPlatformNumbers, "railway.platformNumbers"); scheduleStationLayouts() } }
    @Published var showsStationEntrances = true { didSet { persist(showsStationEntrances, "railway.stationEntrances"); scheduleStationLayouts() } }
    @Published var showsPassageSigns = true { didSet { persist(showsPassageSigns, "railway.passageSigns"); scheduleStationLayouts() } }
    @Published var loadingLayouts = false
    @Published var layoutStatus = ""
    var layoutStatusCell: StationLayoutCell?
    var scheduledLayoutCell: StationLayoutCell?
    var layoutGeneration = UUID()
    var layoutWork: Task<Void, Never>?
    var layoutNextRequest = Date.distantPast
    var layoutRetry: [StationLayoutCell: Date] = [:]
    var layoutVisits: [StationLayoutCell: StationLayoutVisit] = [:]
    lazy var layoutBase = layoutFeatures
    let layoutSession: URLSession
    var layoutDataRevision = 0
    @Published var layoutFeatures = RailwayMapStore.bundledLayouts() { didSet { layoutDataRevision += 1; layoutIDs = Set(layoutFeatures.map(\.id)) } }
    lazy var layoutIDs = Set(layoutFeatures.map(\.id))
    let worldStationTiles = WorldStationTiles()
    var worldStationKeys: [String] = []
    var worldStationWork: Task<Void, Never>?
    private(set) var worldStationAliases: Set<String> = []
    private(set) var worldLTAExits: [StationLayout] = []
    @Published var worldStationRows: [StationLayout] = [] {
        didSet {
            worldStationAliases = Set(worldStationRows.compactMap(\.matchedOSM))
            worldLTAExits = worldStationRows.filter { $0.id.hasPrefix("sg-lta/") }
            layoutDataRevision += 1
        }
    }
    @Published var showsLabels = true { didSet { labelRevision += 1 } }
    @Published var basemapDarkness = 0.0 {
        didSet { persist(basemapDarkness, "railway.basemapDarkness") }
    }
    var dimsBasemap: Bool {
        get { basemapDarkness > 0 }
        set { basemapDarkness = newValue ? 0.42 : 0 }
    }
    @Published var basemapStyle: BasemapStyle = .standard {
        didSet {
            persist(basemapStyle.rawValue, "railway.basemapStyle")
            let oldSource = source(for: oldValue)
            let newSource = activeBasemapSource
            adjustAlignmentIfNeeded(from: oldSource, to: newSource)
        }
    }
    @Published var standardBasemapSource: BasemapSource = .apple {
        didSet {
            persist(standardBasemapSource.rawValue, "railway.standardBasemapSource")
            if basemapStyle == .standard {
                adjustAlignmentIfNeeded(from: oldValue, to: standardBasemapSource)
            }
        }
    }
    @Published var satelliteBasemapSource: BasemapSource = .apple {
        didSet {
            persist(satelliteBasemapSource.rawValue, "railway.satelliteBasemapSource")
            if basemapStyle != .standard {
                adjustAlignmentIfNeeded(from: oldValue, to: satelliteBasemapSource)
            }
        }
    }
    @Published var customStandardTileTemplate = "" {
        didSet { persist(customStandardTileTemplate, "railway.customStandardTileTemplate") }
    }
    @Published var customSatelliteTileTemplate = "" {
        didSet { persist(customSatelliteTileTemplate, "railway.customSatelliteTileTemplate") }
    }
    @Published var uiScale = 1.0 { didSet { persist(uiScale, "railway.uiScale") } }
    @Published var panelWidth = 320.0 { didSet { persist(panelWidth, "railway.panelWidth") } }
    @Published var panelVisible = true
    @Published var panelSize = MapPanelSize.medium
    @Published var panelLayout = MapPanelLayout.floating
    @Published var panelBackgroundOpacity = 1.0
    var mapActionHandler: ((RailwayMapAction) -> Void)?
    @Published var inspectorVisible = false { didSet { if !inspectorVisible { clearLineFocus() } } }
    @Published var inspectorWidth = 380.0
    @Published var inspectorPane = InspectorPane.feature { didSet { if inspectorPane != .feature { clearLineFocus() } } }
    @Published var inspectorLayout = MapPanelLayout.docked
    @Published var inspectorBackgroundOpacity = 1.0
    @Published var statusVisible = true { didSet { persist(statusVisible, "railway.statusVisible") } }
    @Published var statusOffset = CGSize.zero {
        didSet {
            persist(statusOffset.width, "railway.statusX")
            persist(statusOffset.height, "railway.statusY")
        }
    }
    @Published var showSettings = false
    /// iOS presents GPT as a sheet. macOS opens the named
    /// `railway-assistant` window from the view that owns the action, so this
    /// state must never repurpose the right feature inspector.
    @Published var showAssistant = false
    @Published var automaticDetail = true { didSet { persist(automaticDetail, "railway.automaticDetail"); rebuildVisible() } }
    @Published var prioritizesUrbanTransit = false {
        didSet {
            persist(prioritizesUrbanTransit, "railway.prioritizesUrbanTransit")
            rebuildVisible()
        }
    }
    /// The bundled relation-only nationwide network is useful at country scale,
    /// but it must not force a metro layer into ordinary railway browsing.
    /// Detailed tracks keep their independent filters and urban priority when
    /// this overview is disabled. Urban priority never starts an overview load.
    @Published var showsNationalMetroOverview = true {
        didSet {
            persist(showsNationalMetroOverview, "railway.showsNationalMetroOverview")
            if !showsNationalMetroOverview {
                nationalMetroWork?.cancel()
                nationalMetroWork = nil
                nationalMetroLoading = false
                nationalMetroStatus = "全国城市轨道概览 · 已关闭"
            } else if let snapshot = nationalMetroSnapshot {
                updateNationalMetroStatus(snapshot)
                if mapMode != .offline { publishTiles() }
            } else if mapMode != .offline {
                loadNationalMetroOverview()
            }
            rebuildVisible()
        }
    }
    @Published var forcedCategories = Set<RailCategory>()
    @Published var forcedNetworks = Set<RailNetwork>()
    var displayZoom: Double { RailDisplayPolicy.zoom(longitudeSpan: region.span.longitudeDelta, width: viewportWidth) }
    private var visibilityPolicy: RailVisibilityPolicy {
        var policy = RailVisibilityPolicy()
        policy.categories = categories
        policy.networks = networks
        policy.forcedCategories = forcedCategories
        policy.forcedNetworks = forcedNetworks
        policy.hiddenRoutes = hiddenRoutes
        policy.automaticDetail = automaticDetail
        policy.prioritizesUrbanTransit = prioritizesUrbanTransit
        policy.showsNationalMetroOverview = showsNationalMetroOverview
        policy.hasNationalMetroOverview = mapMode != .offline && nationalMetroSnapshot != nil
        policy.showsStations = showsStations
        policy.zoom = displayZoom
        return policy
    }
    func categoryVisible(_ category: RailCategory) -> Bool {
        visibilityPolicy.categoryVisible(category)
    }
    func networkVisible(_ network: RailNetwork) -> Bool {
        visibilityPolicy.networkVisible(network)
    }
    func setCategory(_ category: RailCategory, visible: Bool) {
        if visible { forcedCategories.insert(category); categories.insert(category) }
        else { forcedCategories.remove(category); categories.remove(category) }
    }
    func setNetwork(_ network: RailNetwork, visible: Bool) {
        if visible {
            forcedNetworks.insert(network)
            if [.metro, .lightRail, .tram].contains(network) { forcedCategories.insert(.urban); categories.insert(.urban) }
            networks.insert(network)
        } else { forcedNetworks.remove(network); networks.remove(network) }
    }
    @Published var alignment: MapAlignment = .mainlandGCJ {
        didSet {
            if !CommandLine.arguments.contains("--ui-smoke") { UserDefaults.standard.set(alignment.rawValue, forKey: "railway.alignment") }
            renderRevision += 1
            cameraRevision += 1
        }
    }
    @Published var automaticAlignment = true {
        didSet { persist(automaticAlignment, "railway.automaticAlignment") }
    }
    @Published var hiddenRoutes: Set<String> = [] {
        didSet {
            if !CommandLine.arguments.contains("--ui-smoke") { UserDefaults.standard.set(Array(hiddenRoutes), forKey: "railway.hiddenRoutes") }
            rebuildVisible()
        }
    }
    @Published var networks: Set<RailNetwork> = Set(RailNetwork.allCases) { didSet { rebuildVisible() } }
    @Published var showsMetroColors = true { didSet { rebuildVisible() } }
    @Published var enrichWikiColours = true {
        didSet {
            wikiWork?.cancel()
            wikiWork = nil
            wikiAttempted = []
            publishTiles()
        }
    }
    @Published var wikiColourStatus = "浏览城市时自动补充百科线路色"
    @Published var wikiColourLoading = false
    @Published var visibleLines: [RailLine] = []
    @Published var visibleStations: [RailStation] = []
    @Published var renderGroups: [RailRenderGroup] = []
    @Published var categoryCounts: [RailCategory: Int] = [:]
    @Published var urbanRoutes: [RailRoute] = []
    @Published var urbanRouteTitles: [String: String] = [:]
    @Published var renderRevision = 0
    @Published var labelRevision = 0
    @Published var selection: RailwaySelection? {
        didSet {
            if let item = selection, item.id != oldValue?.id { passportActivity.browse(item) }
            if let item = selection, let line = line(withID: item.id) {
                clearLineFocus()
                if !line.isUrbanTransit,
                   let row = ChinaRailOffline.resolve(line.tags["atlas:offlineID"] ?? line.name, near: item.coordinate),
                   showOfflineLine(row, featureID: line.id) { return }
                let routes = line.routes ?? []
                if line.isUrbanTransit, let route = routes.first, routes.allSatisfy({ $0.id == route.id }) {
                    focusRelation(route, near: item.coordinate, selectedLine: line)
                } else {
                    let keys = Set(routes.map(\.visibilityKey))
                    let name = line.tags["name:zh-Hans"] ?? line.tags["name:zh"] ?? line.tags["name"]
                    let record = line.isUrbanTransit ? nil : name.flatMap(MapContextFiles.directoryLine(for:))
                    let stops = Set(record?.stops.map(\.name) ?? [])
                    let color = line.category == .unknown ? name.flatMap { MapContextFiles.physicalLines[$0]?.color }
                        : appearance(line).focusStrokes(zoom: displayZoom, settings: renderSettings).first?.color
                    let focus = MapLineFocus(title: item.name, featureID: line.id,
                        routeKey: keys.count == 1 ? keys.first : nil,
                        trackName: name, stopNames: stops, paths: name.map { MapContextFiles.parts($0) } ?? [],
                        pathColor: color, inspectionDirectory: record)
                    if let record {
                        stationBoardPins = record.stops.compactMap { NationalDirectoryPins.byName[$0.name] }
                        rebuildVisible()
                    }
                    lineFocus = focus
                    let members = activeLines.filter(focus.includes)
                    fitLine(focus.paths.flatMap { $0 } + members.flatMap(\.coordinates) + stationBoardPins.map(\.coordinate))
                }
                labelRevision += 1
            } else if let id = selection?.id, let station = station(withID: id) {
                if lineFocus?.includes(station) != true {
                    clearLineFocus()
                    lineFocus = MapLineFocus(title: station.name, stationID: station.id)
                }
                labelRevision += 1
            } else {
                clearLineFocus()
            }
            #if os(macOS)
            if selection != nil { inspectorPane = .feature; inspectorVisible = true }
            #endif
        }
    }
    @Published var mapMode: MapMode = .apple { didSet { scheduleStationLayouts() } }
    @Published var region = MapBounds.china.region
    @Published var cameraRevision = 0
    @Published var selectedTab = 0
    @Published var endpoint: DataEndpoint = .vk
    @Published var isLoading = false
    @Published var message: String?
    @Published var isError = false
    @Published var favoriteIDs: Set<String> = []
    @Published var showImporter = false
    @Published var showExporter = false
    @Published var exportFile: RailwayFile?
    @Published var showCacheImporter = false
    @Published var showCacheExporter = false
    @Published var cacheFile: RailwayCacheFile?
    @Published var cacheStats = RailCacheStats()
    @Published var onlineLines: [RailLine] = []
    @Published var onlineStations: [RailStation] = []
    @Published var onlineStatus = "全国铁路 · 随视野加载"
    @Published var onlineLoading = false
    @Published var metroLoading = false
    @Published var metroNeedsRetry = false
    @Published var metroStatus = "线路色 · 本地库就绪"
    @Published var nationalMetroStatus = "全国地铁概览 · 正在读取"
    @Published var nationalMetroLoading = false
    var nationalMetroSnapshot: NationalMetroSnapshot?
    let nationalMetroRepository: NationalMetroRepository
    var nationalMetroWork: Task<Void, Never>?
    @Published var tilesReady = 0
    @Published var tilesExpected = 0
    @Published var failedTiles = 0
    @Published var tileZoom = 4
    @Published var tileSource: String = RailwayTileRepository.defaultSource
    @Published var sourceDraft: String = RailwayTileRepository.defaultSource
    @Published var onlineError: String?
    @Published var fallbackTiles = 0
    @Published var sourceStates: [RailSourceStatus] = []
    @Published var activeProviders = ""
    @Published var placeResults: [RailwaySelection] = []
    @Published var isSearchingPlaces = false

    var activeBasemapSource: BasemapSource {
        source(for: basemapStyle)
    }

    var activeBasemapTemplate: String? {
        activeBasemapSource.template(for: basemapStyle,
                                     customStandard: customStandardTileTemplate,
                                     customSatellite: customSatelliteTileTemplate)
    }

    var activeBasemapNeedsNetwork: Bool {
        activeBasemapSource != .apple || basemapStyle != .standard
    }

    var activeBasemapStatus: String {
        if activeBasemapSource == .custom && activeBasemapTemplate == nil { return "请填写瓦片地址，当前显示 Apple 底图。" }
        if basemapStyle == .hybrid && activeBasemapSource != .apple { return "此来源显示卫星影像，铁道漫游的站名叠加在影像上。" }
        return "\(activeBasemapSource.title) · \(activeBasemapSource.detail)"
    }

    var activeBasemapOfflineStatus: String {
        activeBasemapSource == .apple && basemapStyle != .standard
            ? "卫星影像需要联网，MapKit 可能显示系统缓存"
            : "\(activeBasemapSource.title)需要联网，已缓存的瓦片仍可继续显示"
    }

    var activeBasemapAttributionTitle: String {
        activeBasemapSource.attributionTitle
    }

    var activeBasemapAttributionURL: URL? {
        activeBasemapSource.attributionURL
    }

    let tileRepository: RailwayTileRepository
    var viewportWork: Task<Void, Never>?
    var metroWork: Task<Void, Never>?
    var metroGeneration = UUID()
    var metroKeys: [RailTileKey] = []
    var metroCompleted = Set<RailTileKey>()
    var metroAttempts: [RailTileKey: Int] = [:]
    var metroRetryAfter: [RailTileKey: Date] = [:]
    let metroRetryDelays: [TimeInterval]
    var metroTaskSource = ""
    var viewportGeneration = UUID()
    var viewportWidth: Double = 920
    var viewportHeight: Double = 700
    var lastTileKeys: [RailTileKey] = []
    var tileFeatures: [RailTileKey: RailTileFeatures] = [:]
    var tileOrigins: [RailTileKey: String] = [:]
    var fallbackKeys = Set<RailTileKey>()
    var completeMetroKeys = Set<RailTileKey>()
    var wikiRecords: [String: WikiMetroColour] = [:]
    var wikiAttempted = Set<String>()
    var wikiWork: Task<Void, Never>?
    var paletteRecords: [String: MetroPaletteRecord] = [:]
    var paletteAttempted = Set<String>()
    var paletteWork: Task<Void, Never>?
    var localSearch: MKLocalSearch?
    var onlineStarted = false
    var metroPreview: RailwayDataset?
    var identityLedger = RailIdentityLedger()
    var assemblyTask: Task<Void, Never>?
    var assemblyID = UUID()
    var assemblyNeedsUpdate = false
    private(set) var assemblyPasses = 0
    func recordAssemblyPass() { assemblyPasses += 1 }
    var colourRequests: MetroColourRequests { prepared.colourRequests }
    @Published var showsMetroPreview = false

    private var indexedSearch: [(RailwaySelection, String)] = []
    private var searchIndexDirty = true
    private var normalizedNames: [String: String] = [:]
    private var work: Task<Void, Never>?
    private let repository: RailwayRepository

    init(tileSession: URLSession? = nil, metroRetryDelays: [TimeInterval] = [30, 90]) {
        layoutSession = tileSession ?? .shared
        self.metroRetryDelays = metroRetryDelays
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        repository = RailwayRepository(directory: support.appendingPathComponent("RailwayAtlas", isDirectory: true))
        let args = CommandLine.arguments
        let qaIndex = args.firstIndex(of: "--ui-smoke")
        let directory: URL
        if let qaIndex, args.count > qaIndex + 1 {
            directory = URL(fileURLWithPath: args[qaIndex + 1]).appendingPathComponent("cache", isDirectory: true)
        } else {
            directory = support.appendingPathComponent("RailwayAtlas/Online", isDirectory: true)
        }
        tileRepository = RailwayTileRepository(directory: directory, session: tileSession)
        nationalMetroRepository = NationalMetroRepository(
            directory: directory.appendingPathComponent("MetroOverview", isDirectory: true), session: tileSession)
        favoriteIDs = Set(UserDefaults.standard.stringArray(forKey: "railway.favorites") ?? [])
        if qaIndex == nil {
            showsStationLayouts = UserDefaults.standard.object(forKey: "railway.stationLayouts") as? Bool ?? true
            showsStationOutlines = UserDefaults.standard.object(forKey: "railway.stationOutlines") as? Bool ?? true
            showsConcourses = UserDefaults.standard.object(forKey: "railway.stationConcourses") as? Bool ?? true
            showsPlatforms = UserDefaults.standard.object(forKey: "railway.platforms") as? Bool ?? true
            showsPassengerPassages = UserDefaults.standard.object(forKey: "railway.passengerPassages") as? Bool ?? true
            showsPlatformNumbers = UserDefaults.standard.object(forKey: "railway.platformNumbers") as? Bool ?? true
            showsStationEntrances = UserDefaults.standard.object(forKey: "railway.stationEntrances") as? Bool ?? true
            showsPassageSigns = UserDefaults.standard.object(forKey: "railway.passageSigns") as? Bool ?? true
            restoreStationLayouts()
            hiddenRoutes = Set(UserDefaults.standard.stringArray(forKey: "railway.hiddenRoutes") ?? [])
            basemapDarkness = UserDefaults.standard.object(forKey: "railway.basemapDarkness") == nil
                ? (UserDefaults.standard.bool(forKey: "railway.dimBasemap") ? 0.42 : 0)
                : min(1, max(0, UserDefaults.standard.double(forKey: "railway.basemapDarkness")))
            basemapStyle = BasemapStyle(rawValue: UserDefaults.standard.string(forKey: "railway.basemapStyle") ?? "") ?? .standard
            standardBasemapSource = BasemapSource(
                rawValue: UserDefaults.standard.string(forKey: "railway.standardBasemapSource") ?? "") ?? .apple
            satelliteBasemapSource = BasemapSource(
                rawValue: UserDefaults.standard.string(forKey: "railway.satelliteBasemapSource") ?? "") ?? .apple
            customStandardTileTemplate = UserDefaults.standard.string(forKey: "railway.customStandardTileTemplate") ?? ""
            customSatelliteTileTemplate = UserDefaults.standard.string(forKey: "railway.customSatelliteTileTemplate") ?? ""
            uiScale = Self.preferenceNumber("railway.uiScale", default: 1, range: 0.75...1.6)
            panelWidth = Self.preferenceNumber("railway.panelWidth", default: 320, range: 250...560)
            statusVisible = UserDefaults.standard.object(forKey: "railway.statusVisible") as? Bool ?? true
            statusOffset = CGSize(
                width: Self.preferenceNumber("railway.statusX", default: 0, range: -2000...2000),
                height: Self.preferenceNumber("railway.statusY", default: 0, range: -2000...2000))
            automaticDetail = UserDefaults.standard.object(forKey: "railway.automaticDetail") as? Bool ?? true
            prioritizesUrbanTransit = UserDefaults.standard.object(forKey: "railway.prioritizesUrbanTransit") as? Bool ?? false
            showsNationalMetroOverview = UserDefaults.standard.object(
                forKey: "railway.showsNationalMetroOverview") as? Bool ?? true
            if !showsNationalMetroOverview {
                nationalMetroStatus = "全国城市轨道概览 · 已关闭"
            }
            alignment = MapAlignment(rawValue: UserDefaults.standard.string(forKey: "railway.alignment") ?? "") ?? .mainlandGCJ
            automaticAlignment = UserDefaults.standard.object(forKey: "railway.automaticAlignment") as? Bool
                ?? (alignment == activeBasemapSource.defaultAlignment)
        }
        if qaIndex == nil, let saved = UserDefaults.standard.string(forKey: "railway.tileSource"),
           let value = try? RailwayTileRepository.normalizeSource(saved) {
            tileSource = value
            sourceDraft = value
        }
    }

    private static func preferenceNumber(_ key: String, default fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let number = UserDefaults.standard.object(forKey: key) as? Double, number.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, number))
    }
    func persist(_ value: Any, _ key: String) {
        if !CommandLine.arguments.contains("--ui-smoke") { UserDefaults.standard.set(value, forKey: key) }
    }

    private func source(for style: BasemapStyle) -> BasemapSource {
        style == .standard ? standardBasemapSource : satelliteBasemapSource
    }

    private func adjustAlignmentIfNeeded(from oldSource: BasemapSource, to newSource: BasemapSource) {
        guard oldSource != newSource, automaticAlignment, !applyingConfiguration else { return }
        alignment = newSource.defaultAlignment
    }

    func start() async {
        Task { await prepareOfflinePacks() }
        #if os(iOS)
        let args = CommandLine.arguments
        if args.contains(PassportFootprintValidation.flag), let i = args.firstIndex(of: "--ui-smoke"), args.indices.contains(i + 1) {
            guard !onlineStarted else { return }
            onlineStarted = true
            await PassportFootprintValidation.run(directory: URL(fileURLWithPath: args[i + 1], isDirectory: true))
            return
        }
        #endif
        if CommandLine.arguments.contains("--retina-check") || CommandLine.arguments.contains("--loading-check")
            || CommandLine.arguments.contains("--settings-check") || CommandLine.arguments.contains("--viewport-check")
            || CommandLine.arguments.contains("--scale-check") || CommandLine.arguments.contains("--urban-lifecycle-check")
            || CommandLine.arguments.contains("--panels-check")
            || CommandLine.arguments.contains("--v020-check")
            || CommandLine.arguments.contains("--v020-discovery-check")
            || CommandLine.arguments.contains("--v020-panel-layout-check")
            || CommandLine.arguments.contains("--v020-assistant-check")
            || CommandLine.arguments.contains("--assistant-personalization-check")
            || CommandLine.arguments.contains("--v020-interchange-check")
            || CommandLine.arguments.contains("--v020-national-check")
            || CommandLine.arguments.contains("--experiences-check") || CommandLine.arguments.contains("--journey-guide-check")
            || CommandLine.arguments.contains(JourneyInspectionValidation.flag)
            || CommandLine.arguments.contains("--journey-frame-benchmark")
            || CommandLine.arguments.contains("--interface-check") || CommandLine.arguments.contains("--macao-check")
            || CommandLine.arguments.contains("--hongkong-check") || CommandLine.arguments.contains("--beijing-check") { mapMode = .offline }
        if CommandLine.arguments.contains("--render-performance") { mapMode = .offline }
        if !onlineStarted {
            onlineStarted = true
            Task.detached(priority: .utility) { _ = BundledMetroPalette.cityCount }
            if !CommandLine.arguments.contains("--ui-smoke"), showsNationalMetroOverview {
                loadNationalMetroOverview()
            }
            if !CommandLine.arguments.contains("--ui-smoke"),
               let url = Self.resourceURL("nanchang-preview", extension: "railmap") {
                metroPreview = try? RailwayCodec.decode(Data(contentsOf: url))
            }
            if !CommandLine.arguments.contains("--ui-smoke"), tileSource == RailwayTileRepository.defaultSource,
               let seed = Self.resourceURL("china-overview", extension: "railcache") {
                // Merge the tested national overview without replacing newer
                // cache entries. This is not an offline city-detail package.
                do {
                    _ = try await tileRepository.importCache(from: seed)
                    lastTileKeys = []
                }
                catch { showMessage("随附全国概览缓存未载入，将尝试联网。", error: true) }
            }
            refreshViewport()
        }
        guard dataset == nil else { return }
        do {
            if let saved = try await repository.load() {
                install(saved)
                return
            }
        } catch { showMessage("本地地图包无法读取，已尝试载入随附区域。", error: true) }
        let resource = Self.resourceURL("shanghai", extension: "railmap")
        if let resource {
            do {
                let url = resource
                let loaded = try await Task.detached { try RailwayCodec.decode(Data(contentsOf: url)) }.value
                install(loaded)
            } catch { showMessage("随附地图读取失败：\(error.localizedDescription)", error: true) }
        } else {
            showMessage("放大到感兴趣的区域，下载铁路数据；也可以导入本地地图包。")
            mapMode = .apple
        }
    }

    static func resourceURL(_ name: String, extension ext: String) -> URL? {
        if let bundled = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources")
            ?? Bundle.main.url(forResource: name, withExtension: ext) { return bundled }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources")
        #else
        return nil
        #endif
    }

    private func install(_ value: RailwayDataset) {
        dataset = value
        updateOfflineLines()
        selection = nil
        rebuildIndex()
        rebuildVisible()
        if mapMode == .offline { fitDataset() }
    }

    var activeLines: [RailLine] { mapMode == .offline ? offlineLines ?? dataset?.lines ?? [] : onlineLines }
    var activeStations: [RailStation] { mapMode == .offline ? dataset?.stations ?? [] : onlineStations }
    var activeName: String { mapMode == .offline ? dataset?.name ?? "本地地图包" : "铁路地图" }
    var assistantRoutes: [AssistantRouteChoice] { prepared.assistantRoutes }

    func line(withID id: String) -> RailLine? {
        guard let index = prepared.lineByID[id], activeLines.indices.contains(index) else { return nil }
        return activeLines[index]
    }

    func station(withID id: String) -> RailStation? {
        if id.hasPrefix("cn-node:"), let entry = ChinaRailOffline.atID[id] { return entry.stop.pin }
        if let pin=stationBoardPins.first(where:{ $0.id==id }) { return pin }
        guard let index = prepared.stationByID[id], activeStations.indices.contains(index) else { return nil }
        return activeStations[index]
    }

    func interchange(forStationID id: String) -> StationInterchangeGroup? {
        prepared.interchanges[id]
    }

    func assistantFeatures(in bounds: MapBounds) -> RailTileFeatures {
        let lines = activeLines, stations = activeStations
        var result = RailTileFeatures()
        result.lines = prepared.lineIndex.query(bounds).compactMap {
            let line = lines[$0]
            return RailGeometryClip.segments(line.coordinates, inside: bounds).isEmpty ? nil : line
        }
        result.stations = prepared.stationIndex.query(bounds).map { stations[$0] }
        return result
    }

    func rebuildIndex(precomputed: PreparedMapData? = nil) {
        focusedIndices = nil
        prepared = precomputed ?? PreparedMapData(lines: activeLines, stations: activeStations)
        stationTrackCategories = prepared.stationCategories
        // A tile/colour response changes metadata much more often than
        // geometry. Keep paths and MapKit overlay tokens for unchanged lines.
        let source = activeLines
        let changed = Set(pathCoordinates.keys.filter { id in
            guard let i = prepared.lineByID[id] else { return true }
            return pathCoordinates[id] != source[i].coordinates
        })
        for id in changed {
            pathCoordinates.removeValue(forKey: id)
            linePaths.removeValue(forKey: id)
            clippedGeometry.removeValue(forKey: id)
        }
        groupedPaths = groupedPaths.filter { $0.value.ids.allSatisfy { !changed.contains($0) } }
        if let renderBounds {
            candidateLines = prepared.lineIndex.query(renderBounds)
            candidateStations = prepared.stationIndex.query(renderBounds)
        }
        visibleNeedsRebuild = true
        styleSettings = nil
        searchIndexDirty = true
        categoryCounts = prepared.counts
        urbanRoutes = prepared.routes
        urbanRouteTitles = prepared.routeTitles
        FavoriteStore.shared.reconcile(with: self)
    }

    private func prepareSearchIndex() {
        guard searchIndexDirty else { return }
        searchIndexDirty = false
        func normalized(_ value: String) -> String {
            if let cached = normalizedNames[value] { return cached }
            let result = RailwaySearch.normalized(value)
            normalizedNames[value] = result
            return result
        }
        indexedSearch = activeStations.map { station in
            let selection = Self.item(station)
            return (selection, normalized([station.name, station.tags["name:en"] ?? "", station.tags["ref"] ?? ""].joined(separator: " ")))
        } + activeLines.map { line in
            let selection = Self.item(line)
            let routeNames = (line.routes ?? []).flatMap { [$0.name, $0.tags["ref"] ?? ""] }
            return (selection, normalized(
                ([line.name, line.tags["name:en"] ?? "", line.tags["ref"] ?? ""] + routeNames).joined(separator: " ")))
        }
    }

    func rebuildVisible(in transientBounds: MapBounds? = nil) {
        guard !applyingConfiguration else { return }
        if mapMode == .offline && transientBounds == nil { refreshOfflineTracks() }
        if mapMode == .offline && transientBounds == nil { scheduleWorldStationTiles() }
        let view = transientBounds ?? viewportBounds
        let state = VisibilityState(level: Int(displayZoom), categories: categories, networks: networks,
            forcedCategories: forcedCategories, forcedNetworks: forcedNetworks, hiddenRoutes: hiddenRoutes,
            automatic: automaticDetail, urbanTransitPriority: prioritizesUrbanTransit,
            nationalMetroOverview: showsNationalMetroOverview,
            stations: showsStations, metroColors: showsMetroColors, settings: renderSettings)
        // Refresh when the camera reaches the buffer, or zooms far enough in
        // that the old buffer would retain excessive off-screen geometry.
        let reuseSpan = (1 + 2 * renderSettings.viewportBuffer) * 1.3
        let refresh = renderBounds == nil || !renderBounds!.contains(view)
            || renderBounds!.east - renderBounds!.west > (view.east - view.west) * reuseSpan
            || renderBounds!.north - renderBounds!.south > (view.north - view.south) * reuseSpan
            || renderBuffer != renderSettings.viewportBuffer
        guard refresh || visibleNeedsRebuild || previousVisibility != state else { return }
        if refresh {
            let buffered = view.expanded(by: renderSettings.viewportBuffer)
            renderBounds = buffered
            renderBuffer = renderSettings.viewportBuffer
            candidateLines = prepared.lineIndex.query(buffered)
            candidateStations = prepared.stationIndex.query(buffered)
            linePaths = [:]; pathCoordinates = [:]; clippedGeometry = [:]; groupedPaths = [:]
        }
        if previousVisibility?.level != state.level || previousVisibility?.automatic != state.automatic {
            // Both Canvas and MapKit consume these parts. A scale change must
            // invalidate their geometry tokens as well as the stroke style.
            linePaths = [:]; pathCoordinates = [:]; clippedGeometry = [:]; groupedPaths = [:]
        }
        previousVisibility = state
        visibleNeedsRebuild = false
        if styleSettings?.depotBrightness != renderSettings.depotBrightness || styleMetroColors != showsMetroColors || styleSettings == nil {
            preparedStyles = prepared.lines.map { entry in
                entry.baseStyle.replacingColors(!showsMetroColors ? [] :
                    entry.depot ? entry.baseStyle.colors.map { $0.darkened(renderSettings.depotBrightness) } : entry.baseStyle.colors)
            }
            styleSettings = renderSettings; styleMetroColors = showsMetroColors
        }
        let policy = visibilityPolicy
        let sourceLines = activeLines, sourceStations = activeStations
        var visible: [RailLine] = [], grouped: [RailAppearance: [RailLine]] = [:]
        for i in candidateLines {
            let entry = prepared.lines[i]
            let original = sourceLines[i]
            guard let line = policy.visible(original, facts: entry.display, suppressed: entry.suppressed) else { continue }
            let style = hiddenRoutes.isEmpty || (line.routes ?? []).isEmpty ? preparedStyles[i] : appearance(line)
            if linePaths[line.id] == nil {
                let clipped = renderBounds!.contains(entry.bounds) ? [line.coordinates] :
                    RailGeometryClip.segments(line.coordinates, inside: renderBounds!)
                let segments = automaticDetail ? RailGeometryLOD.segments(clipped, zoom: displayZoom) : clipped
                guard !segments.isEmpty else { continue }
                clippedGeometry[line.id] = segments
                let path = CGMutablePath()
                for segment in segments {
                    for (index, point) in segment.enumerated() {
                        let p = point.mapPoint
                        if index == 0 { path.move(to: CGPoint(x: p.x, y: p.y)) }
                        else { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
                    }
                }
                linePaths[line.id] = path.copy()!
                pathCoordinates[line.id] = line.coordinates
            }
            visible.append(line)
            grouped[style, default: []].append(line)
        }
        visibleLines = visible
        var displayedStations = showsStations ? candidateStations.compactMap { i in
            policy.visible(sourceStations[i], facts: prepared.stationDisplay[i])
        } : []
        #if os(macOS)
        if mapMode != .offline, showsStations, displayZoom >= 10, networks.contains(.railway), let bounds = renderBounds {
            let existing = Set(displayedStations.map { $0.name.hasSuffix("站") ? String($0.name.dropLast()) : $0.name })
            for station in NationalDirectoryPins.all where bounds.contains(station.coordinate) && !existing.contains(station.name) {
                if let visible = policy.visible(station) { displayedStations.append(visible) }
            }
        }
        #endif
        if showsStations, !stationBoardPins.isEmpty {
            if lineFocus?.directionID != nil {
                let ids = Set(stationBoardPins.map(\.id))
                displayedStations.removeAll { ids.contains($0.id) || ids.contains($0.tags["atlas:osm"] ?? "") }
                displayedStations += stationBoardPins
            } else {
                let existing=Set(displayedStations.map(\.name))
                displayedStations += stationBoardPins.filter { !existing.contains($0.name) }
            }
        }
        visibleStations = displayedStations
        renderGroups = grouped.map { style, lines in
            let ids = lines.map(\.id)
            if groupedPaths[style]?.ids != ids {
                let path = CGMutablePath()
                for id in ids { if let line = linePaths[id] { path.addPath(line) } }
                groupedPaths[style] = (ids, path.copy()!, UUID())
            }
            let cached = groupedPaths[style]!
            return RailRenderGroup(appearance: style, lines: lines, path: cached.path, geometryToken: cached.token)
        }.sorted {
            let left = RailCategory.allCases.firstIndex(of: $0.appearance.category)!
            let right = RailCategory.allCases.firstIndex(of: $1.appearance.category)!
            if left != right { return left > right }
            return $0.appearance.colors.map(\.hex).joined() < $1.appearance.colors.map(\.hex).joined()
        }
        renderRevision += 1
        labelRevision += 1
    }

    var displayRegion: MKCoordinateRegion {
        MKCoordinateRegion(center: alignment.display(Coordinate(region.center.latitude, region.center.longitude)).location,
                           span: region.span)
    }

    var results: [RailwaySelection] {
        let query = RailwaySearch.normalized(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return [] }
        prepareSearchIndex()
        let raw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = raw.hasSuffix("站") ? String(raw.dropLast()) : raw
        let pins = (ChinaRailOffline.atName[raw] ?? ChinaRailOffline.atName[bare] ?? []).map { Self.item($0.stop.pin) }
        let found = indexedSearch.lazy.filter { $0.1.contains(query) }.prefix(24).map(\.0)
        let others = found.filter { item in !pins.contains { item.isStation && $0.name == item.name && RailTrackJourney.metres($0.coordinate, item.coordinate) < 120 } }
        return Array((pins + others).prefix(24))
    }

    var highlights: [RailwaySelection] {
        let stations = activeStations
        let sorted = stations.sorted {
            let left = favoriteIDs.contains($0.id) ? 0 : ($0.tags["train"] == "yes" && $0.tags["construction:railway"] == nil ? 1 : 2)
            let right = favoriteIDs.contains($1.id) ? 0 : ($1.tags["train"] == "yes" && $1.tags["construction:railway"] == nil ? 1 : 2)
            return left == right ? $0.name < $1.name : left < right
        }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.name).inserted }.prefix(12).map(Self.item)
    }

    func select(_ item: RailwaySelection) {
        selection = item
        if let line = activeLines.first(where: { $0.id == item.id }) {
            categories.insert(line.category)
            networks.insert(RailNetwork.classify(line.tags))
        } else {
            showsStations = true
            region = MKCoordinateRegion(center: item.coordinate.location,
                                        span: MKCoordinateSpan(latitudeDelta: 0.014, longitudeDelta: 0.018))
            cameraRevision += 1
        }
        rebuildVisible()
        if mapMode != .offline { refreshViewport() }
    }

    func fitDataset() {
        region = (mapMode == .offline ? dataset?.bounds ?? .shanghai : .china).region
        cameraRevision += 1
        rebuildVisible()
        if mapMode != .offline { refreshViewport() }
    }

    func zoom(_ factor: Double) {
        guard !journeyPlayer.holdsZoom else { return }
        region.span.latitudeDelta = min(100, max(0.001, region.span.latitudeDelta * factor))
        region.span.longitudeDelta = min(200, max(0.001, region.span.longitudeDelta * factor))
        cameraRevision += 1
        rebuildVisible()
        if mapMode != .offline { refreshViewport() }
    }

    func changeMode(_ mode: MapMode) {
        assemblyTask?.cancel()
        assemblyTask = nil
        assemblyID = UUID()
        assemblyNeedsUpdate = false
        viewportWork?.cancel()
        metroWork?.cancel()
        metroWork = nil
        metroGeneration = UUID()
        metroKeys = []
        metroCompleted = []
        metroLoading = false
        wikiWork?.cancel()
        paletteWork?.cancel()
        paletteWork = nil
        wikiWork = nil
        wikiColourLoading = false
        viewportGeneration = UUID()
        onlineLoading = false
        lastTileKeys = []
        mapMode = mode
        nationalTracksTask?.cancel(); nationalWindow = nil
        if mode == .offline { updateOfflineLines() }
        if mode != .apple {
            nationalMetroWork?.cancel()
            nationalMetroWork = nil
            nationalMetroLoading = false
        }
        persist(mode.rawValue, "railway.mode")
        // 先按新模式重建索引，再清空选中：清空会触发重绘，旧索引对不上新模式的线路会越界。
        rebuildIndex()
        selection = nil
        rebuildVisible()
        if mode == .offline { fitDataset() }
        else {
            if showsNationalMetroOverview, nationalMetroSnapshot == nil { loadNationalMetroOverview() }
            refreshViewport()
        }
    }

    func toggleFavorite(_ id: String) {
        FavoriteStore.shared.toggle(id, in: self)
    }

    func isFavorite(_ item: RailwaySelection) -> Bool {
        FavoriteStore.shared.contains(item, ids: favoriteIDs)
    }

    func downloadRegion() {
        guard !isLoading else { return }
        let bounds = MapBounds(region: region)
        guard bounds.canDownload else { showMessage("请放大地图，下载区域宽高各不超过 0.5°。", error: true); return }
        isLoading = true
        message = nil
        let service = repository
        let endpoint = endpoint
        work = Task {
            do {
                let value = try await service.fetch(bounds: bounds, endpoint: endpoint)
                try Task.checkCancellation()
                try await service.save(value)
                install(value)
                changeMode(.offline)
                showMessage("此区域已保存，离线铁路图可以直接使用。")
            } catch {
                if !Task.isCancelled { showMessage("更新失败：\(error.localizedDescription)。已有地图仍可使用。", error: true) }
            }
            isLoading = false
        }
    }

    func cancelDownload() { work?.cancel() }

    func importFile(_ url: URL) {
        guard !isLoading else { return }
        isLoading = true
        work = Task {
            let access = url.startAccessingSecurityScopedResource()
            defer {
                if access { url.stopAccessingSecurityScopedResource() }
                isLoading = false
            }
            do {
                let value = try await Task.detached {
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= RailwayCodec.maxBytes else { throw DataError.invalid("文件不能超过 32 MB") }
                    return try RailwayCodec.decode(Data(contentsOf: url))
                }.value
                try await repository.save(value)
                install(value)
                changeMode(.offline)
                showMessage("地图包已导入并保存。")
            } catch { showMessage("导入失败：\(error.localizedDescription)", error: true) }
        }
    }

    func prepareExport() {
        guard let dataset else { return }
        do {
            exportFile = RailwayFile(data: try RailwayCodec.encode(dataset))
            showExporter = true
        } catch { showMessage(error.localizedDescription, error: true) }
    }

    func showMessage(_ text: String, error: Bool = false) {
        message = text
        isError = error
    }

    static func item(_ station: RailStation) -> RailwaySelection {
        RailwaySelection(id: station.id, name: station.name,
                         subtitle: station.tags["construction:railway"] != nil ? "在建车站" :
                            (station.tags["station"] == "subway" || station.tags["subway"] == "yes" ? "地铁车站" : "铁路车站"),
                         tags: station.tags, coordinate: station.coordinate)
    }

    static func item(_ line: RailLine) -> RailwaySelection {
        RailwaySelection(id: line.id, name: line.name, subtitle: line.category.title,
                         tags: line.tags, coordinate: line.coordinates[line.coordinates.count / 2])
    }
}
