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
    @Published private(set) var routeProfileRoute: RailRoute?
    @Published private(set) var routeProfile: RailRouteProfile?
    @Published private(set) var routeProfileIntervals: [RailRouteProfileInterval] = []
    @Published private(set) var routeProfileStatus = ""
    @Published private(set) var routeProfileLoading = false
    private var routeProfileWork: Task<Void, Never>?
    typealias OverviewLoad = @Sendable (String, [String]?) async throws -> LineOverviewReader.Result?
    private let loadOverview: OverviewLoad
    typealias StationLookup = @Sendable (LineOverviewReader.Result, InspectionLine) async throws -> [RailStation]
    private let lookupStations: StationLookup
    private enum FocusUpdate: Sendable {
        case pins([RailStation]), tracks(InspectionLineAtlas.Drawing), stationSourceFailed
    }
    private var overviewWork: Task<Void,Never>?, overviewNotice: Task<Void,Never>?
    private var overviewID: UUID?, overviewMayFit = false, overviewCamera = 0
    @Published private(set) var refreshingDirectorySections = false
    private var displayedOverview: LineOverviewReader.Result?
    private var cnCoarse:[RailLine]=[], cnDetail:[RailLine]=[], cnCombined:[RailLine]?
    private var cnWindow:MapBounds?, cnTask:Task<Void,Never>?, cnLevel = -1
    private var cnStarted=false
    @Published private(set) var cnInstalled=ChinaRailPackStore.Installed()
    @Published private(set) var cnPackStatus=""
    @Published private(set) var cnDownloading=false
    @Published private(set) var cnReopen=false
    @Published private(set) var cnSyncing=false
    private var cnSyncTask:Task<Void,Never>?
    private var luluAutoTask:Task<Void,Never>?
    var metroAutomatic=false
    private var railAutomatic=false
    static let railAutoKey="atlas.sync.cnrail"
    static let metroAutoKey="atlas.sync.metro"
    static let luluAutoKey="atlas.sync.lulu"
    static func due(_ key:String,now:Date=Date(),defaults:UserDefaults = .standard)->Bool {
        guard defaults.bool(forKey:key) else{return false}
        let age=now.timeIntervalSince1970-defaults.double(forKey:key+".last")
        let attempt=now.timeIntervalSince1970-defaults.double(forKey:key+".attempt")
        return (age>=86400 || age<0) && (attempt>=900 || attempt<0)
    }
    private var allowScheduledChecks=false
    static func attempted(_ key:String){
        if !CommandLine.arguments.contains("--ui-smoke"){UserDefaults.standard.set(Date().timeIntervalSince1970,forKey:key+".attempt")}
    }
    static func completedSync(_ key:String){
        if !CommandLine.arguments.contains("--ui-smoke"){UserDefaults.standard.set(Date().timeIntervalSince1970,forKey:key+".last")}
    }
    func syncAvailability(_ ready:Bool){
        allowScheduledChecks=ready
        runAutomaticUpdates()
    }
    func runAutomaticUpdates(){
        guard !CommandLine.arguments.contains("--ui-smoke") else{return}
        let online=allowScheduledChecks && mapMode == .apple
        #if os(macOS)
        DesktopUpdateState.shared.schedule(online:online)
        #endif
        let prefs=UserDefaults.standard
        if !online || !prefs.bool(forKey:Self.railAutoKey){if railAutomatic{cnSyncTask?.cancel()}}
        if !online || !prefs.bool(forKey:Self.luluAutoKey){luluAutoTask?.cancel()}
        if (!online || !prefs.bool(forKey:Self.metroAutoKey)) && metroAutomatic {
            nationalMetroWork?.cancel();nationalMetroWork=nil;nationalMetroLoading=false;metroAutomatic=false
        }
        guard online else{return}
        if Self.due(Self.railAutoKey),!cnDownloading,!cnReopen{
            Self.attempted(Self.railAutoKey)
            syncOfflineRail(apply:true,automatic:true)
        }
        if Self.due(Self.metroAutoKey),nationalMetroWork==nil {
            Self.attempted(Self.metroAutoKey)
            metroAutomatic=true
            refreshNationalMetroOverview()
        }
        if Self.due(Self.luluAutoKey),luluAutoTask==nil,!journeyWorkspace.library.busy {
            Self.attempted(Self.luluAutoKey)
            luluAutoTask=Task{[weak self] in
                guard let self else{return}
                defer{luluAutoTask=nil}
                await journeyWorkspace.library.synchronizeLulu(automatic:true)
            }
        }
    }
    func cancelOfflineSync(){cnSyncTask?.cancel()}
    func syncOfflineRail(apply:Bool,automatic:Bool=false){
        guard !cnDownloading,!cnReopen,let current=ChinaRailOffline.manifest else{return}
        cnDownloading=true;cnSyncing=true;railAutomatic=automatic
        cnPackStatus="正在对照官网清单和已保存的网格…"
        cnSyncTask=Task{[weak self] in
            guard let self else{return}
            defer{cnDownloading=false;cnSyncing=false;cnSyncTask=nil;railAutomatic=false}
            do{
                let result=try await ChinaRailPackStore.shared.sync(apply:apply,current:current,progress:{[weak self] n,t in
                    await self?.setPackProgress(n,t)
                })
                if apply || !result.changed { Self.completedSync(Self.railAutoKey) }
                if !result.changed{
                    cnPackStatus=result.legacy ? "细轨与官网一致，使用本机新版目录。" : "已是官网版本，无需下载 · "+result.date
                    return
                }
                guard apply else{cnPackStatus="可更新 "+result.summary;return}
                cnReopen=result.reopen
                if !cnReopen {await reloadOfflineInstallState()}
                cnPackStatus="已同步 "+result.summary+(cnReopen ? "。重开应用后使用新版目录。":"")
            }catch{
                cnPackStatus=(Task.isCancelled ? "更新已取消":error.localizedDescription)+"。已保留原有地图。"
            }
        }
    }
    func prepareOfflinePacks() async {
        guard !cnStarted else{return};cnStarted=true
        cnInstalled=await ChinaRailPackStore.shared.installed()
        if (cnInstalled.revision ?? 0) > (ChinaRailOffline.manifest?.revision ?? 0) {
            cnPackStatus="本地新版目录未通过校验，已使用随包目录。可点“更新已保存线路”修复。"
            cnInstalled.cells=cnInstalled.cells.filter{ChinaRailOffline.manifest?.cells[$0.key]?.sha256==$0.value}
        }
        cnCoarse=await Task.detached(priority:.utility){ChinaRailOffline.coarseLines()}.value
        if mapMode == .offline { mergeOfflineTracks();rebuildIndex();rebuildVisible();refreshOfflineTracks() }
    }
    private func mergeOfflineTracks() {
        let local=dataset?.lines ?? []
        let detailed=Set(cnDetail.map(\.id))
        cnCombined=cnCoarse+local.filter{!detailed.contains($0.id)}+cnDetail
        // Preserve an imported map when neither national layer is present.
        if cnCoarse.isEmpty && cnDetail.isEmpty{cnCombined=nil}
    }
    func refreshOfflineTracks(force:Bool=false) {
        guard mapMode == .offline else{cnTask?.cancel();cnWindow=nil;return}
        let z=displayZoom,level=z<9 ? 0 : z<12 ? 1:2,view=MapBounds(region:region)
        if !force,cnLevel==level,let w=cnWindow,w.south<=view.south,w.north>=view.north,w.west<=view.west,w.east>=view.east{return}
        cnTask?.cancel();let buffered=view.expanded(by:0.35);cnWindow=buffered;cnLevel=level
        guard level>0,!cnInstalled.cells.isEmpty else{
            if !cnDetail.isEmpty{cnDetail=[];mergeOfflineTracks();rebuildIndex();rebuildVisible()};return
        }
        let installed=cnInstalled
        cnTask=Task{[weak self] in
            do{
                let rows=try await ChinaRailPackStore.shared.visible(buffered,installed:installed,zoom:z)
                try Task.checkCancellation();guard let self,mapMode == .offline else{return}
                cnDetail=rows;mergeOfflineTracks();rebuildIndex();rebuildVisible()
            }catch{if !Task.isCancelled{self?.cnPackStatus=error.localizedDescription;self?.cnWindow=nil}}
        }
    }
    func installOfflineRegion(_ scope:String) async {
        guard !cnDownloading,!cnReopen,let m=ChinaRailOffline.manifest else{return}
        cnDownloading=true;cnPackStatus="正在读取细轨…"
        defer{cnDownloading=false}
        do {
            try await ChinaRailPackStore.shared.install(scope,manifest:m) { [weak self] n,t in
                await self?.setPackProgress(n,t)
            }
            cnInstalled=await ChinaRailPackStore.shared.installed();cnPackStatus="已保存，可在本地地图放大查看。";refreshOfflineTracks(force:true)
        }catch{cnPackStatus=error.localizedDescription+"。原有地图仍可使用。"}
    }
    private func setPackProgress(_ n:Int,_ t:Int){cnPackStatus=String(format:"已校验 %.1f / %.1f MB",Double(n)/1e6,Double(t)/1e6)}
    func reloadOfflineInstallState() async {cnInstalled=await ChinaRailPackStore.shared.installed();refreshOfflineTracks(force:true)}
    func focusOffline(_ row:ChinaRailOffline.Line) {
        selection=nil;clearLineFocus()
        lineFocus=MapLineFocus(title:row.name,trackName:row.name,directory:true,overviewStatus:"正在读取本地轨迹…",offlineRow:row)
        startOverview("cnpack:"+row.id,names:nil,fit:true,noticeAt:.now.advanced(by:.seconds(5)))
    }
    func openNationalOfflineMap() {
        if mapMode != .offline{changeMode(.offline)}
        if lineFocus == nil {region=MapBounds.china.region;cameraRevision+=1}
        rebuildVisible();refreshOfflineTracks(force:true)
    }
    private var overviewReport: JourneyInspection?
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
        overviewMayFit = false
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

    func locateProfile(_ profile:RailRouteProfile,_ component:Int,_ km:Double) {
        guard lineFocus?.relationID == profile.relationID, profile.parts.indices.contains(component) else {return}
        let path = profile.parts[component]
        var remaining = km * 1000
        for i in 1..<path.count {
            let a = path[i-1], b = path[i]
            let distance = RailTrackJourney.metres(a,b)
            if remaining <= distance || i == path.count-1 {
                let f = min(1,max(0,remaining/max(0.000001,distance)))
                releaseLineFit()
                region = MKCoordinateRegion(center:CLLocationCoordinate2D(latitude:a.latitude+(b.latitude-a.latitude)*f,
                    longitude:a.longitude+(b.longitude-a.longitude)*f),span:MKCoordinateSpan(latitudeDelta:0.018,longitudeDelta:0.025))
                cameraRevision += 1
                return
            }
            remaining -= distance
        }
    }

    func prepareRouteProfile(_ route: RailRoute) {
        routeProfileWork?.cancel()
        routeProfileWork = nil
        routeProfileRoute = route
        routeProfile = nil
        routeProfileIntervals = []
        let rawID = route.id.hasPrefix("relation/") ? String(route.id.dropFirst("relation/".count)) : ""
        let queryable = !rawID.isEmpty && rawID.allSatisfy { $0 >= "0" && $0 <= "9" }
        routeProfileStatus = queryable ? "" : "当前地图源未提供可查询的 OSM 关系编号。"
        routeProfileLoading = false
    }

    func loadRouteProfile() {
        guard let route = routeProfileRoute, mapMode == .apple else { return }
        routeProfileWork?.cancel()
        routeProfile = nil
        routeProfileIntervals = []
        routeProfileStatus = "正在读取全线几何…"
        routeProfileLoading = true
        let relationID = route.id, camera = cameraRevision
        routeProfileWork = Task { [weak self] in
            guard let self else { return }
            do {
                let value:RailRouteProfile
                if route.tags["atlas:routeSource"]=="OSM · QLever" {
                    value=try await RailWayLookup.shared.profile(route)
                } else {
                    do {value=try await tileRepository.loadRouteProfile(relationID:relationID)}
                    catch {
                        try Task.checkCancellation()
                        value=try await RailWayLookup.shared.profile(route)
                    }
                }
                guard !Task.isCancelled, routeProfileRoute?.id == relationID, lineFocus?.relationID == relationID else { return }
                let loadedLines = activeLines
                let intervals = await Task.detached(priority: .userInitiated) {
                    value.intervals(for: loadedLines)
                }.value
                guard !Task.isCancelled, routeProfileRoute?.id == relationID, lineFocus?.relationID == relationID else { return }
                routeProfile = value
                if route.name == route.id { routeProfileRoute?.name = value.label }
                routeProfileIntervals = intervals
                routeProfileStatus = ""
                if var focus = lineFocus, focus.relationID == relationID, focus.directionID == nil {
                    focus.paths = value.parts
                    focus.revision = UUID()
                    lineFocus = focus
                    if camera == cameraRevision { fitLine(value.parts.flatMap { $0 }) }
                }
            } catch {
                guard !Task.isCancelled, routeProfileRoute?.id == relationID, lineFocus?.relationID == relationID else { return }
                routeProfile = nil
                routeProfileStatus = "全线几何暂不可用：\(error.localizedDescription)"
            }
            routeProfileLoading = false
        }
    }

    func clearLineFocus() {
        lookup?.cancel();lookup=nil;trackNotice="";nearbyTracks=[];discoveredRoutes=[]
        routeProfileWork?.cancel()
        routeProfileWork = nil
        routeProfileRoute = nil
        routeProfile = nil
        routeProfileIntervals = []
        routeProfileStatus = ""
        routeProfileLoading = false
        cancelOverview()
        pendingDirection=nil
        releaseLineFit()
        guard lineFocus != nil else { return }
        lineFocus = nil
        if !stationBoardPins.isEmpty { stationBoardPins = []; rebuildVisible() }
        labelRevision += 1
    }

    func focusScheduledPath(_ name:String,points:[Coordinate]) {
        guard points.count>=2 else{return}
        clearLineFocus()
        lineFocus=MapLineFocus(title:"计划线路 · "+name,paths:[points],directory:true)
        fitLine(points)
        labelRevision+=1
    }

    func journeyRouteProfile(_ route: RailRoute) async throws -> RailRouteProfile {
        guard mapMode == .apple else { throw DataError.invalid("离线模式无法读取新的列车线路几何") }
        return try await RailWayLookup.shared.journeyProfile(route)
    }

    func focusRelation(_ route: RailRoute) {
        let choices=discoveredRoutes, note=trackNotice
        focusRelation(route, near: selection?.coordinate ?? Coordinate(region.center.latitude, region.center.longitude), selectedLine: nil)
        if choices.contains(route) {discoveredRoutes=choices;trackNotice=note}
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
        prepareRouteProfile(route)
        if paths.isEmpty,let selectedLine {lineFocus?.paths=[selectedLine.coordinates]}
        fitLine(paths.flatMap { $0 })
        if !route.isUrbanTransit,route.id.hasPrefix("relation/"),mapMode == .apple {loadRouteProfile()}
        if route.isUrbanTransit {
            pendingDirection = (route.id, true, cameraRevision)
            loadDirections(MetroCitySpec.at(location))
        }
        labelRevision += 1
    }

    func showMetroDirection(_ entry: MetroDirectionCatalog.Entry, fit: Bool, recordBrowse: Bool = true) {
        cancelOverview()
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
        lineFocus = MapLineFocus(title: direction.name, relationID: direction.id, paths: paths,
                                 pathColor: RailColor(direction.color), directionID: direction.id, directionStops: ids)
        prepareRouteProfile(direction.route)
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

    private func cancelOverview() {
        overviewID = nil
        overviewWork?.cancel(); overviewWork = nil
        overviewNotice?.cancel(); overviewNotice = nil
        overviewMayFit = false
        displayedOverview = nil
        overviewReport = nil
        refreshingDirectorySections = false
    }

    func refreshDirectoryGaps() {
        guard let current = lineFocus, current.directory, !refreshingDirectorySections else { return }
        releaseLineFit()
        startOverview(current.title, names: current.requestedStops, fit: false, noticeAt: .now.advanced(by: .seconds(5)),
                      report: overviewReport, force: true)
    }

    private func startOverview(_ title: String, names: [String]?, fit: Bool, noticeAt: ContinuousClock.Instant,
                               report: JourneyInspection? = nil, force: Bool = false) {
        let retained = force ? displayedOverview : nil
        cancelOverview()
        displayedOverview = retained
        overviewReport = report
        refreshingDirectorySections = force
        let token = UUID()
        overviewID = token; overviewMayFit = fit; overviewCamera = cameraRevision
        overviewNotice = Task { [weak self] in
            do { try await Task.sleep(until: noticeAt, clock: .continuous) } catch { return }
            guard let self, overviewID == token else { return }
            if !force { lineFocus?.overviewStatus = "仍在后台补全全线，已找到的站所和轨迹可继续查看" }
        }
        overviewWork = Task { [weak self, loadOverview] in
            let result: LineOverviewReader.Result?
            if let retained { result = retained } else { result = try? await loadOverview(title, names) }
            guard let self, !Task.isCancelled, overviewID == token, var next = lineFocus else { return }
            defer {
                if overviewID == token {
                    overviewNotice?.cancel(); overviewNotice = nil
                    overviewWork = nil; overviewID = nil; overviewMayFit = false
                    refreshingDirectorySections = false
                }
            }
            guard let result else {
                next.overviewStatus = "没有找到可核对的全线资料，已保留当前轨迹"; lineFocus = next; return
            }
            displayedOverview = result
            func status(_ shown: LineOverviewReader.Result) -> String {
                let missing = shown.missingSections
                var text = shown.note + (shown.usedTrainShapes ? "，含车次实轨" : "")
                if !missing.isEmpty {
                    text += "\n待查区段（缺少实轨）：" + missing.prefix(3).joined(separator: "、")
                    if missing.count > 3 { text += " 等 \(missing.count) 段" }
                    if force { text += "（随包资料暂无连续轨迹）" }
                } else if force {
                    text += " · 区段已核对"
                }
                return text
            }
            next.stopNames = Set(result.names)
            next.verifiedStationScope = result.checkedTrainDay != nil
            if let row=result.offlineRow,let d=result.offlineDrawing {
                next.offlineRow=row;next.offlineDrawing=d;next.verifiedStationScope=true
                next.paths=result.paths;next.stopNames=Set(result.names);next.stopLocations=Dictionary(grouping:result.pins,by:\.name).mapValues{$0.map(\.coordinate)}
                next.overviewStatus=d.stops.isEmpty ? "离线轨迹 · 暂无已核实的沿线站所" : "离线轨迹 · \(d.stops.count) 个沿线站所"+(d.connections.isEmpty ? "" : "，另有 \(d.connections.count) 个接轨站")
                next.revision=UUID();stationBoardPins=result.pins;lineFocus=next
                if overviewMayFit && (overviewCamera==cameraRevision || isFramingLine){fitLine(next.paths.flatMap{$0}+result.pins.map(\.coordinate))}
                labelRevision+=1;rebuildVisible();return
            }
            next.stopLocations = Dictionary(grouping: result.pins,by:\.name).mapValues { $0.map(\.coordinate) }
            if !result.paths.isEmpty { next.paths = result.paths }
            if next.inspectionDirectory == nil { next.inspectionDirectory = result.record }
            next.overviewStatus = status(result)
            if next.inspectionOwner != nil { next.inspectionSummary = next.overviewStatus }
            if retained == nil { next.revision = UUID(); stationBoardPins = result.pins }
            lineFocus = next
            if overviewMayFit && (overviewCamera == cameraRevision || isFramingLine) {
                fitLine(next.paths.flatMap { $0 } + result.pins.map(\.coordinate))
            }
            if retained == nil { labelRevision += 1; rebuildVisible() }
            guard let line = next.inspectionDirectory,
                  line.stops.map(\.name) == result.names else { return }
            let needPins = mapMode == .apple && !result.lookupMissing.isEmpty
            let needTracks = result.covered.count < result.names.count-1
            guard needPins || needTracks else { return }
            let serviceDay=next.serviceDay, lookup=lookupStations
            await withTaskGroup(of:FocusUpdate?.self) { group in
                if needPins {
                    group.addTask {
                        do { return .pins(try await lookup(result,line)) }
                        catch { return .stationSourceFailed }
                    }
                }
                if needTracks {
                    group.addTask {
                        let drawing=try? await InspectionLineAtlas.shared.drawing(line,report:report,serviceDay:serviceDay,base:result,force:force)
                        return drawing.map(FocusUpdate.tracks)
                    }
                }
                var shown=result, failed=false
                for await update in group {
                    guard !Task.isCancelled,overviewID==token,var latest=lineFocus else { group.cancelAll();return }
                    guard let update else {continue}
                    var changed=false
                    switch update {
                    case .pins(let new):
                        guard mapMode == .apple else {continue}
                        if !new.isEmpty {
                            shown.pins=(shown.pins+new).sorted{(Int($0.id.split(separator:":").last ?? "") ?? 0)<(Int($1.id.split(separator:":").last ?? "") ?? 0)}
                            stationBoardPins=shown.pins
                            let found = Set(new.compactMap { Int($0.id.split(separator: ":").last ?? "") })
                            shown.lookupMissing.removeAll { found.contains($0) }
                            latest.stopLocations=Dictionary(grouping:shown.pins,by:\.name).mapValues{$0.map(\.coordinate)}
                            changed=true
                        }
                    case .tracks(let drawing):
                        shown.paths += drawing.parts
                        latest.paths = shown.paths
                        shown.covered.formUnion(drawing.covered)
                        shown.ends = drawing.ends
                        shown.joinGaps.formUnion(drawing.ends.gaps(except:shown.joined))
                        shown.usedTrainShapes = shown.usedTrainShapes || drawing.supplemented
                        changed = !drawing.parts.isEmpty
                    case .stationSourceFailed: failed=true
                    }
                    latest.overviewRetryable=failed
                    displayedOverview = shown
                    latest.overviewStatus=status(shown)+(failed ? "（站所来源未响应，可再试一次）" : "")
                    if latest.inspectionOwner != nil { latest.inspectionSummary=latest.overviewStatus }
                    if changed {latest.revision=UUID()}
                    lineFocus=latest
                    if changed {
                        if overviewMayFit && (overviewCamera==cameraRevision || isFramingLine) {
                            fitLine(latest.paths.flatMap{$0} + shown.pins.map(\.coordinate))
                        }
                        labelRevision+=1;rebuildVisible()
                    }
                }
            }
        }
    }

    func focusDirectoryLine(_ title: String, names: [String], fit: Bool,
                            inspection: InspectionLine? = nil, owner: String? = nil, report: JourneyInspection? = nil,
                            serviceDay: String? = nil) {
        let noticeAt = ContinuousClock.now.advanced(by: .seconds(5))
        if let current = lineFocus, current.directory, current.title == title, current.requestedStops == names,
           current.inspectionOwner == owner, current.serviceDay == serviceDay,
           overviewID != nil || (!current.overviewRetryable && !current.paths.isEmpty) {
            if fit {
                overviewMayFit = true; overviewCamera = cameraRevision
                fitLine(current.paths.flatMap { $0 } + stationBoardPins.map(\.coordinate))
            }
            return
        }
        pendingDirection = nil
        if fit || lineFocus?.title != title { passportActivity.browseLine("directory/\(title)", name: title) }
        let physical = MapContextFiles.physicalLines.first { $0.value.title == title }
        releaseLineFit()
        stationBoardPins = []
        lineFocus = MapLineFocus(title: title, trackName: physical?.key ?? title, stopNames: Set(names),
                                 pathColor: physical?.value.color, directory: true, inspectionOwner: owner,
                                 inspectionDirectory: inspection, overviewStatus: "正在补全全线…", requestedStops: names, serviceDay:serviceDay)
        labelRevision += 1; rebuildVisible()
        startOverview(title, names: names, fit: fit, noticeAt: noticeAt, report: report)
    }

    func showInspectionLine(_ line: InspectionLine, report: JourneyInspection) async throws {
        try Task.checkCancellation()
        prepareInspectionFocus()
        focusDirectoryLine(line.title, names: line.stops.map(\.name), fit: true, inspection: line,
                           owner: report.table.id, report: report)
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
    func showFootprint(_ paths: [[Coordinate]], references:[[Coordinate]] = [], summary: String? = nil) {
        let layers=[InspectionLayer(ink:.first,parts:paths), InspectionLayer(ink:.second,parts:references)].filter{!$0.parts.isEmpty}
        showFootprint(layers, summary: summary)
    }

    func showFootprint(_ layers: [InspectionLayer], summary: String?) {
        guard !layers.isEmpty else { return }
        if journeyPlayer.mode == .history { journeyPlayer.stop() }
        if journeyPlayer.mode == .train && journeyPlayer.follow { journeyPlayer.browse() }
        if selection != nil { selection = nil }
        clearLineFocus()
        lineFocus = MapLineFocus(title: layers.contains(where: { $0.ink == .second }) ? "乘车径路 · 虚线为参考" : "实乘足迹", inspectionOwner: "passport-footprint",
                                 inspectionLayers: layers,
                                 inspectionSummary: summary)
        fitLine(layers.flatMap { $0.parts.flatMap { $0 } })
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
    var experienceMarker: Coordinate? // Display-link updates go directly to MapKit.
    @Published var ridePlace: RidePlace?
    @Published var experienceGeometryRevision = 0
    @Published var historyMapActive = false { didSet { scheduleStationLayouts() } }
    var applyingConfiguration = false
    @Published var renderSettings = RailRenderSettings() { didSet { rebuildVisible() } }
    private var stationTrackCategories: [String: RailCategory] = [:]
    private var prepared = PreparedMapData(lines: [], stations: [])
    private var focusedIndices: (UUID, [Int])?
    func focusedLines(_ focus: MapLineFocus) -> [RailLine] {
        // The directory draws a continuous, verified stroke. A second white casing
        // and dashed track from the viewport must not paint over it during zoom.
        if focus.directory && !focus.paths.isEmpty { return [] }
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
            alignWithBasemapIfAutomatic()
        }
    }
    @Published var standardBasemapSource: BasemapSource = .apple {
        didSet {
            persist(standardBasemapSource.rawValue, "railway.standardBasemapSource")
            if basemapStyle == .standard {
                alignWithBasemapIfAutomatic()
            }
        }
    }
    @Published var satelliteBasemapSource: BasemapSource = .esri {
        didSet {
            persist(satelliteBasemapSource.rawValue, "railway.satelliteBasemapSource")
            if basemapStyle != .standard {
                alignWithBasemapIfAutomatic()
            }
        }
    }
    @Published var satelliteLabelSource = SatelliteLabelSource.automatic {
        didSet { persist(satelliteLabelSource.rawValue, "railway.satelliteLabelSource") }
    }
    @Published var prefersChineseSatelliteLabels = AtlasConfiguration.MapSettings.chineseSatelliteLabelsDefault {
        didSet { persist(prefersChineseSatelliteLabels, "railway.prefersChineseSatelliteLabels") }
    }
    @Published var customStandardTileTemplate = "" {
        didSet {
            persist(customStandardTileTemplate, "railway.customStandardTileTemplate")
            if basemapStyle == .standard && standardBasemapSource == .custom { alignWithBasemapIfAutomatic() }
        }
    }
    @Published var customSatelliteTileTemplate = "" {
        didSet {
            persist(customSatelliteTileTemplate, "railway.customSatelliteTileTemplate")
            if basemapStyle != .standard && satelliteBasemapSource == .custom { alignWithBasemapIfAutomatic() }
        }
    }
    @Published var sizing=InterfaceSizing()
    var windowScale:Double {sizing.panels(uiScale)}
    var controlScale:Double {sizing.controls(uiScale)}
    func applySizePreset(_ index:Int){
        guard InterfaceSizing.presets.indices.contains(index) else{return}
        uiScale=1
        sizing=InterfaceSizing.presets[index].1
    }
    func resetSizing(){applySizePreset(2)}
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
    @Published var updateSettingsRequest:UUID?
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
    @Published var alignment: MapAlignment = .appleStandard {
        didSet {
            if !CommandLine.arguments.contains("--ui-smoke") { UserDefaults.standard.set(alignment.settingsValue, forKey: "railway.alignment") }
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
            if !tileFeatures.isEmpty || !onlineLines.isEmpty { publishTiles() }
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
    @Published private(set) var nearbyTracks = [RailLine]()
    @Published private(set) var discoveredRoutes = [RailRoute]()
    @Published private(set) var trackNotice = ""
    private var pickedTrack:RailLine?
    private var lookup:Task<Void,Never>?
    private var detailTask:Task<Void,Never>?
    private var speedLines = [RailLine]()
    private var detailBox: MapBounds?
    private var detailStamp = Date.distantPast
    private var overviewHits = [RailLine]()
    var hitLines:[RailLine] { overviewHits.filter{$0.id.hasPrefix("speed/")} + visibleLines + overviewHits.filter{!$0.id.hasPrefix("speed/")} }
    func inspectTrack(_ line:RailLine, at point:Coordinate) {
        pickedTrack=line
        selection = RailwaySelection(id:line.id,name:line.name,subtitle:line.category.title,tags:line.tags,coordinate:point)
    }

    // The online fallback has geometry but often omits railway attributes. Draw
    // separate attributed ways; never paint a nearby parallel line by proximity.
    func supplementTracks(_ view:MapBounds) {
        guard mapMode == .apple, displayZoom>=11, !historyMapActive,
              tileSource == RailwayTileRepository.defaultSource else {
            detailTask?.cancel();detailBox=nil
            if !speedLines.isEmpty {speedLines=[];visibleNeedsRebuild=true;rebuildVisible()}
            return
        }
        if journeyPlayer.playing {
            detailTask?.cancel();detailBox=nil
            return
        }
        if let box=detailBox,(box.contains(view) || box.center==view.center),Date().timeIntervalSince(detailStamp)<300 {return}
        detailTask?.cancel()
        let near=view.center
        let dx=min(0.15,max(0.015,(view.east-view.west)*0.65))
        let dy=min(0.1,max(0.012,(view.north-view.south)*0.65))
        let box=MapBounds(south:near.latitude-dy,west:near.longitude-dx,north:near.latitude+dy,east:near.longitude+dx)
        detailBox=box;detailStamp=Date()
        detailTask=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(650))
                guard let self,!journeyPlayer.playing, mapMode == .apple, !historyMapActive else {return}
                var lines = try await ChinaRailPackStore.shared.visible(box,installed:cnInstalled,zoom:displayZoom)
                if lines.isEmpty {
                    let denied=await tileRepository.primaryPaused(tileSource)
                    try Task.checkCancellation()
                    guard mapMode == .apple,!journeyPlayer.playing,!historyMapActive else {return}
                    guard denied || !fallbackKeys.isEmpty || failedTiles>0 else {detailBox=nil;return}
                    lines=try await RailWayLookup.shared.tracks(box)
                }
                try Task.checkCancellation()
                guard mapMode == .apple, !journeyPlayer.playing, !historyMapActive else {return}
                speedLines=lines.filter{RailSpeed.maximum(in:$0.tags) != nil}
                visibleNeedsRebuild=true
                rebuildVisible()
            } catch {
                if !Task.isCancelled { self?.detailBox=nil }
            }
        }
    }
    private func addSpeeds(_ grouped:inout [RailAppearance:[RailLine]],_ policy:RailVisibilityPolicy) {
        guard mapMode == .apple, displayZoom>=11, !historyMapActive, !speedLines.isEmpty,
              let bounds=renderBounds else{return}
        let existing=Set(visibleLines.compactMap{ line -> String? in
            guard RailSpeed.keys.contains(where:{line.tags[$0]?.isEmpty == false}) else{return nil}
            return line.tags["atlas:osm"] ?? line.id
        })
        for line in speedLines where !existing.contains(line.id) {
            guard let row=policy.visible(line) else{continue}
            let parts=RailGeometryClip.segments(row.coordinates,inside:bounds)
            guard !parts.isEmpty else{continue}
            var copy=row
            copy.tags["atlas:osm"]=row.id
            copy.id="speed/"+row.id
            let path=CGMutablePath()
            for part in parts {
                for (i,c) in part.enumerated(){
                    let m=c.mapPoint,p=CGPoint(x:m.x,y:m.y)
                    if i==0 {path.move(to:p)} else {path.addLine(to:p)}
                }
            }
            clippedGeometry[copy.id]=parts;linePaths[copy.id]=path.copy()
            grouped[appearance(copy),default:[]].append(copy)
            overviewHits.append(copy)
        }
    }
    func investigate(_ line:RailLine, _ point:Coordinate) {
        guard mapMode == .apple else {return}
        lookup?.cancel()
        let id=line.tags["atlas:osm"] ?? line.id
        trackNotice="正在查找线路和途经列车…"
        let zoom=displayZoom
        lookup=Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(160))
                let chosen=line
                if !id.hasPrefix("way/") {
                    let span=min(0.018,max(0.002,10/pow(2.0,zoom)))
                    let box=MapBounds(south:point.latitude-span,west:point.longitude-span,north:point.latitude+span,east:point.longitude+span)
                    let rows=try await RailWayLookup.shared.tracks(box)
                    try Task.checkCancellation()
                    guard let self,selection?.id==line.id, mapMode == .apple else{return}
                    let compatible=rows.filter{ $0.isUrbanTransit==line.isUrbanTransit || line.tags["atlas:displayOnly"]=="yes" }
                    let ranked=RailWayLookup.closest(compatible,to:point,limit:min(1250,max(35,1500000/pow(2,zoom))))
                    guard !ranked.isEmpty else {trackNotice="附近没有可核对的铁路，保留所选区段。";return}
                    nearbyTracks=Array(ranked.prefix(12))
                    trackNotice="附近轨道 · 请选择要查看的线路"
                    return
                }
                let way=chosen.tags["atlas:osm"] ?? chosen.id
                let routes=try await RailWayLookup.shared.routes(way)
                try Task.checkCancellation()
                guard let self,selection?.id==line.id,mapMode == .apple else{return}
                presentRoutes(routes,line:chosen,point:point)
            } catch {
                if !Task.isCancelled,self?.selection?.id==line.id {
                    self?.trackNotice="线路查询未完成，保留所选区段。"+error.localizedDescription
                }
            }
        }
    }
    private func presentRoutes(_ routes:[RailRoute],line:RailLine,point:Coordinate) {
        let physical=routes.filter {["railway","tracks"].contains($0.tags["route"] ?? "")}
        let rest=routes.filter { !physical.contains($0) }
        let choices=physical+rest
        if physical.count==1,let primary=physical.first {
            focusRelation(primary,near:point,selectedLine:line)
        }
        discoveredRoutes=choices
        trackNotice=choices.isEmpty ? "该轨道未找到线路关系，显示当前区段。" : "所属线路与途经列车 · \(choices.count) 项"
    }
    @Published var selection: RailwaySelection? {
        didSet {
            if pickedTrack?.id != selection?.id || selection == nil { pickedTrack=nil }
            let noticeAt = ContinuousClock.now.advanced(by: .seconds(5))
            if let item = selection, item.id != oldValue?.id { passportActivity.browse(item) }
            if let item = selection, let line = line(withID: item.id) {
                clearLineFocus()
                let routes = line.routes ?? []
                let explicit = RailRouteProfileRelations.decode(tags:line.tags)
                let ids = Set(explicit.map(\.id))
                let known = explicit + routes.filter{$0.id.hasPrefix("relation/") && !ids.contains($0.id) && line.tags["atlas:routeMatch"] == nil}
                if line.isUrbanTransit, let route = routes.first, routes.allSatisfy({ $0.id == route.id }) {
                    focusRelation(route, near: item.coordinate, selectedLine: line)
                } else {
                    let keys = Set(routes.map(\.visibilityKey))
                    let name = line.tags["name:zh-Hans"] ?? line.tags["name:zh"] ?? line.tags["name"]
                    let color = line.category == .unknown ? name.flatMap { MapContextFiles.physicalLines[$0]?.color }
                        : appearance(line).focusStrokes(zoom: displayZoom, settings: renderSettings).first?.color
                    let domestic=line.tags["atlas:offlineID"].flatMap {ChinaRailOffline.byID[$0]} ?? name.flatMap {
                        ChinaRailOffline.resolve($0,near:item.coordinate)
                    }
                    let local=domestic.flatMap { row -> String? in
                        let p=item.coordinate,b=row.box
                        guard b.count==4,p.latitude>=b[0]-0.02,p.latitude<=b[2]+0.02,
                              p.longitude>=b[1]-0.02,p.longitude<=b[3]+0.02 else {return nil}
                        return row.id
                    }
                    let lookup = line.isUrbanTransit ? nil : local
                    let focus = MapLineFocus(title: item.name, featureID: line.id,
                        routeKey: keys.count == 1 ? keys.first : nil,
                        trackName: nil, paths: [line.coordinates],
                        pathColor: color, overviewStatus: lookup == nil ? nil : "正在补全全线…")
                    lineFocus = focus
                    if let lookup {
                        startOverview("cnpack:"+lookup,names:nil,fit:true,noticeAt:noticeAt)
                    } else if !known.isEmpty {
                        presentRoutes(known,line:line,point:item.coordinate)
                    } else if mapMode == .apple {
                        investigate(line,item.coordinate)
                    } else {fitLine(line.coordinates)}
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
        switch basemapStyle {
        case .standard: standardBasemapSource
        case .satellite, .hybrid: satelliteBasemapSource
        }
    }

    var activeBasemapTemplate: String? {
        activeBasemapSource.template(for: basemapStyle,
                                     customStandard: customStandardTileTemplate,
                                     customSatellite: customSatelliteTileTemplate)
    }

    var displayedBasemapSource: BasemapSource {
        guard activeBasemapSource == .custom else { return activeBasemapSource }
        guard let template = activeBasemapTemplate else { return .apple }
        // Recognise an existing pasted preset without changing the saved choice.
        return basemapStyle != .standard && template == BasemapSource.esriImagery ? .esri : .custom
    }

    var suggestedAlignment: MapAlignment {
        basemapStyle == .standard && displayedBasemapSource == .apple ? .appleStandard : displayedBasemapSource.defaultAlignment
    }

    var vectorLabelSource: SatelliteLabelSource? {
        guard basemapStyle == .hybrid else { return nil }
        if satelliteLabelSource == .automatic { return .openFreeMap }
        return satelliteLabelSource
    }

    var activeBasemapNeedsNetwork: Bool {
        activeBasemapSource != .apple || basemapStyle != .standard
    }

    var activeBasemapStatus: String {
        if activeBasemapSource == .custom && activeBasemapTemplate == nil { return "请填写瓦片地址，当前显示 Apple 底图。" }
        if let names = vectorLabelSource {
            return "\(displayedBasemapSource.title) 影像，\(names.title)地名。"
        }
        if basemapStyle == .satellite { return "\(displayedBasemapSource.title) · 不叠加底图地名。铁路站名可单独开关。" }
        return "\(activeBasemapSource.title) · \(activeBasemapSource.detail)"
    }

    var activeBasemapOfflineStatus: String {
        activeBasemapSource == .apple && basemapStyle != .standard
            ? "卫星影像需要联网，MapKit 可能显示系统缓存"
            : "\(activeBasemapSource.title)需要联网，已缓存的瓦片仍可继续显示"
    }

    var activeBasemapAttributionTitle: String {
        displayedBasemapSource.attributionTitle
    }

    var activeBasemapAttributionURL: URL? {
        displayedBasemapSource.attributionURL
    }

    let tileRepository: RailwayTileRepository
    var viewportWork: Task<Void, Never>?
    var firstFrameWork:Task<Void,Never>?
    private var firstFrame=RailFirstFrame()
    var committedRailKeys=Set<RailTileKey>()
    @Published private(set) var overviewSegments=0
    @Published private(set) var stationSnapshotCount=0
    @Published var railAccessPaused=false

    func requestFirstFrame(_ plan:RailTilePlan,generation:UUID) {
        firstFrameWork?.cancel()
        guard mapMode != .offline,let url=Self.resourceURL("rail-first",extension:"bin") else{return}
        firstFrameWork=Task(priority:.userInitiated) { [weak self] in
            do {
                let value=try await RailFirstReader.shared.read(plan.keys,url:url)
                guard let self,!Task.isCancelled,viewportGeneration==generation,mapMode != .offline else{return}
                let hadData = !firstFrame.lines.isEmpty || !firstFrame.stations.isEmpty
                firstFrame=value
                if hadData || !value.lines.isEmpty || !value.stations.isEmpty {
                    visibleNeedsRebuild=true
                    rebuildVisible()
                }
            } catch { /* A missing supplementary file must not stop the main source. */ }
        }
    }
    private func addOverview(to grouped:inout [RailAppearance:[RailLine]],policy:RailVisibilityPolicy)->Int {
        guard mapMode != .offline,policy.networkVisible(.railway),let bounds=renderBounds else{return 0}
        var count=0
        for key in firstFrame.lines.keys.sorted(by:{$0.path<$1.path}) where !committedRailKeys.contains(key) {
            guard (lastTileKeys.isEmpty || lastTileKeys.contains(key)),let groups=firstFrame.lines[key] else{continue}
            for (band,lines) in groups where policy.categoryVisible(band) {
                let style=RailAppearance(category:band,colors:[])
                for line in lines {
                    if linePaths[line.id]==nil {
                        let parts=line.coordinates.allSatisfy {bounds.contains($0)} ? [line.coordinates] : RailGeometryClip.segments(line.coordinates,inside:bounds)
                        if parts.isEmpty {continue}
                        let path=CGMutablePath()
                        for part in parts {
                            for (j,v) in part.enumerated(){
                                let m=v.mapPoint, p=CGPoint(x:m.x,y:m.y)
                                if j==0 {path.move(to:p)} else{path.addLine(to:p)}
                            }
                        }
                        linePaths[line.id]=path.copy()
                        clippedGeometry[line.id]=parts
                    }
                    grouped[style,default:[]].append(line)
                    overviewHits.append(line)
                    count+=1
                }
            }
        }
        return count
    }
    private func addStationSnapshot(to pins:inout [RailStation],policy:RailVisibilityPolicy)->Int {
        guard mapMode != .offline,showsStations,policy.networkVisible(.railway),let bounds=renderBounds else{return 0}
        guard displayZoom>=10 || !automaticDetail else{return 0}
        var count=0,seen=Set(pins.map{$0.tags["atlas:osm"] ?? $0.id})
        let byName=Dictionary(grouping:pins,by:{$0.name})
        for (key,rows) in firstFrame.stations where !committedRailKeys.contains(key) && lastTileKeys.contains(key) {
            for row in rows where bounds.contains(row.coordinate) {
                guard seen.insert(row.tags["atlas:osm"] ?? row.id).inserted,
                      !(byName[row.name] ?? []).contains(where:{RailTrackJourney.metres($0.coordinate,row.coordinate)<250})
                else{continue}
                if let pin=policy.visible(row){pins.append(pin);count+=1}
            }
        }
        return count
    }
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

    init(tileSession: URLSession? = nil, metroRetryDelays: [TimeInterval] = [30, 90],
         loadOverview: @escaping OverviewLoad = LineOverviewReader.selected,
         lookupStations: @escaping StationLookup = { try await LineStationLookup.shared.resolve($0,$1) }) {
        self.loadOverview = loadOverview
        self.lookupStations = lookupStations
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
                rawValue: UserDefaults.standard.string(forKey: "railway.satelliteBasemapSource") ?? "") ?? .esri
            satelliteLabelSource = SatelliteLabelSource(rawValue: UserDefaults.standard.string(forKey: "railway.satelliteLabelSource") ?? "")
                ?? (UserDefaults.standard.object(forKey: "railway.usesAppleHybrid") as? Bool == false && satelliteBasemapSource != .apple ? .openFreeMap : .automatic)
            prefersChineseSatelliteLabels = UserDefaults.standard.object(forKey: "railway.prefersChineseSatelliteLabels") as? Bool
                ?? AtlasConfiguration.MapSettings.chineseSatelliteLabelsDefault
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
            let savedAlignment = MapAlignment(rawValue: UserDefaults.standard.string(forKey: "railway.alignment") ?? "")
            let suggested = suggestedAlignment
            automaticAlignment = UserDefaults.standard.object(forKey: "railway.automaticAlignment") as? Bool
                ?? (savedAlignment == nil || savedAlignment?.rawValue == suggested.settingsValue)
            alignment = automaticAlignment ? suggested : (savedAlignment ?? suggested)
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

    private func alignWithBasemapIfAutomatic() {
        guard automaticAlignment, !applyingConfiguration else { return }
        let suggested = suggestedAlignment
        if alignment != suggested { alignment = suggested }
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
            if mapMode != .offline && firstFrameWork==nil && !CommandLine.arguments.contains("--ui-smoke") {
                requestFirstFrame(RailTilePlan(bounds:MapBounds(region:region),width:viewportWidth),
                                  generation:viewportGeneration)
            }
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
        if !cnCoarse.isEmpty || !cnDetail.isEmpty{mergeOfflineTracks()}
        selection = nil
        rebuildIndex()
        rebuildVisible()
        if mapMode == .offline { fitDataset() }
    }

    var activeLines: [RailLine] { mapMode == .offline ? cnCombined ?? dataset?.lines ?? [] : onlineLines }
    var activeStations: [RailStation] { mapMode == .offline ? dataset?.stations ?? [] : onlineStations }
    var activeName: String { mapMode == .offline ? dataset?.name ?? "本地地图包" : "铁路地图" }
    var assistantRoutes: [AssistantRouteChoice] { prepared.assistantRoutes }

    func line(withID id: String) -> RailLine? {
        if let pickedTrack,pickedTrack.id==id {return pickedTrack}
        guard let index = prepared.lineByID[id], activeLines.indices.contains(index) else { return nil }
        return activeLines[index]
    }

    func station(withID id: String) -> RailStation? {
        if id.hasPrefix("rapid/node/") || id.hasPrefix("service/sample:") {
            if let current=visibleStations.first(where:{$0.id==id}){return current}
            if let hit=selection,hit.id==id {return RailStation(id:id,name:hit.name,coordinate:hit.coordinate,tags:hit.tags)}
            return nil
        }
        if id.hasPrefix("cn-node:"),let pin=ChinaRailOffline.atID[id]{return pin.stop.pin}
        if let pin=stationBoardPins.first(where:{ $0.id==id }) { return pin }
        if id.hasPrefix("line-entry:"),let p=NationalDirectoryPins.byName[String(id.dropFirst("line-entry:".count))],p.id==id {return p}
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
        if mapMode == .offline && transientBounds == nil {refreshOfflineTracks()}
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
        // Supplemental strokes support inspection only, never routing or passport evidence.
        overviewHits=[]
        addSpeeds(&grouped,policy)
        let quickCount=addOverview(to:&grouped,policy:policy)
        if quickCount != overviewSegments { overviewSegments=quickCount }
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
                let existing=Dictionary(grouping:displayedStations,by:\.name)
                displayedStations += stationBoardPins.filter { pin in
                    !(existing[pin.name] ?? []).contains { RailTrackJourney.metres($0.coordinate,pin.coordinate)<=250 }
                }
            }
        }
        let stationCount=addStationSnapshot(to:&displayedStations,policy:policy)
        if mapMode != .offline, showsStations, networks.contains(.railway), displayZoom >= 8,
           let bounds=renderBounds, bounds.south<=61, bounds.north>=36, bounds.west<=79, bounds.east>=26 {
            let present=Set(displayedStations.map { $0.tags["atlas:osm"] ?? $0.id })
            for pin in CorridorIndex.pins where !present.contains(pin.osm) {
                let item=pin.selection()
                guard bounds.contains(item.coordinate) else { continue }
                if let shown=policy.visible(RailStation(id:item.id,name:item.name,coordinate:item.coordinate,tags:item.tags)){
                    displayedStations.append(shown)
                }
            }
        }
        if stationCount != stationSnapshotCount {stationSnapshotCount=stationCount}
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

    private struct WorldPin:Decodable {
        let name,token:String
        let coordinate:Coordinate
        let id:String
        let provider,alias,code:String
        init(from decoder:Decoder)throws {
            var row=try decoder.unkeyedContainer()
            name=try row.decode(String.self)
            token=try row.decode(String.self)
            let lat=try row.decode(Int.self),lon=try row.decode(Int.self)
            coordinate=Coordinate(Double(lat)/1e7,Double(lon)/1e7)
            if let number=try? row.decode(UInt64.self){id="node/"+String(number);provider="";alias="";code=""}
            else{id=try row.decode(String.self);provider=try row.decode(String.self);alias=try row.decode(String.self);code=try row.decode(String.self)}
        }
    }
    private static let worldStations:[WorldPin] = {
        let url=MapContextFiles.directory.appendingPathComponent("world-stations.json")
        guard let data=try? Data(contentsOf:url,options:.mappedIfSafe) else {return []}
        let primary=(try? JSONDecoder().decode([WorldPin].self,from:data)) ?? []
        let more=MapContextFiles.directory.appendingPathComponent("major/index.json")
        guard let extra=try? Data(contentsOf:more,options:.mappedIfSafe) else{return primary}
        return primary+((try? JSONDecoder().decode([WorldPin].self,from:extra)) ?? [])
    }()
    private static func operatorPins()->[WorldPin] {
        let index=MajorReader.usURL.deletingPathExtension().appendingPathExtension("index")
        guard let data=try? Data(contentsOf:index),data.count<2_000_000,
              let extra=try? JSONDecoder().decode([WorldPin].self,from:data) else{return []}
        let existing=Set(worldStations.lazy.filter{$0.id.hasPrefix("us:")}.map(\.id))
        return extra.filter{$0.coordinate.isValid && $0.id.hasPrefix("us:") && !existing.contains($0.id)}
    }
    private lazy var localOperatorPins=Self.operatorPins()
    func reloadOperatorPins() {
        localOperatorPins=Self.operatorPins()
        searchCache.removeAll();lastWorldQuery="";recentPins=[];worldHits=[]
        objectWillChange.send()
    }
    private var searchCache=[String:[RailwaySelection]]()
    private var recentPins:[WorldPin]=[]
    private var lastWorldQuery=""
    private var worldHits=[RailwaySelection]()
    private func worldStations(matching raw:String)->[RailwaySelection] {
        let q=raw.folding(options:[.diacriticInsensitive,.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX")).filter{$0.isLetter || $0.isNumber}
        guard q.count>=2 else{return []}
        if lastWorldQuery==q{return worldHits}
        if let cached=searchCache[q]{return cached}
        let source=(!lastWorldQuery.isEmpty && q.hasPrefix(lastWorldQuery)) ? recentPins:(localOperatorPins.isEmpty ? Self.worldStations:Self.worldStations+localOperatorPins)
        lastWorldQuery=q
        recentPins=[]
        var exact=[WorldPin](),prefix=[WorldPin](),other=[WorldPin]()
        for r in source where r.token.contains(q) || r.code.hasPrefix(q) || (!r.alias.isEmpty && r.alias.contains(q)) {
            recentPins.append(r)
            if r.code != q && !r.token.contains(q) && !r.alias.contains(q) {continue}
            if r.token==q || r.code==q || r.alias.contains(q) {exact.append(r)}
            else if r.token.hasPrefix(q) && prefix.count<24 {prefix.append(r)}
            else if other.count<24 {other.append(r)}
        }
        worldHits=(exact+prefix+other).prefix(24).map{ row in
            if !row.provider.isEmpty{
                let display=row.id.split(separator:":").last.map(String.init) ?? row.id
                return RailwaySelection(id:"service/"+row.id,name:row.name,subtitle:row.provider+" · "+display,
                    tags:["railway":"station","atlas:providerID":row.id,"atlas:source":row.provider],coordinate:row.coordinate)
            }
            let id=row.id
            return RailwaySelection(id:"rapid/"+id,name:row.name,
                subtitle:String(format:"OSM · %.3f, %.3f",row.coordinate.latitude,row.coordinate.longitude),
                tags:["railway":"station","atlas:osm":id,"atlas:source":"OSM · 车站快照"],coordinate:row.coordinate)
        }
        if searchCache.count>=32{searchCache.removeAll(keepingCapacity:true)}
        searchCache[q]=worldHits
        return worldHits
    }

    var results: [RailwaySelection] {
        let query = RailwaySearch.normalized(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return [] }
        prepareSearchIndex()
        var hits=Array(indexedSearch.lazy.filter { $0.1.contains(query) }.prefix(24).map(\.0))
        do {
            let raw=searchText.trimmingCharacters(in:.whitespacesAndNewlines)
            let bare=raw.hasSuffix("站") ? String(raw.dropLast()) : raw
            for e in (ChinaRailOffline.atName[raw] ?? ChinaRailOffline.atName[bare] ?? []).reversed() {
                if !hits.contains(where:{$0.isStation && $0.name==e.stop.name && RailTrackJourney.metres($0.coordinate,e.stop.point)<120}){
                    hits.insert(Self.item(e.stop.pin),at:0)
                }
            }
            hits=Array(hits.prefix(24))
            if let pin=NationalDirectoryPins.byName[raw] ?? NationalDirectoryPins.byName[bare] {
                if let i=hits.firstIndex(where:{ $0.isStation && $0.name.trimmingCharacters(in:.whitespacesAndNewlines)==pin.name &&
                    RailTrackJourney.metres($0.coordinate,pin.coordinate)<=250 }) {
                    let local=hits.remove(at:i); hits.insert(local,at:0)
                } else {
                    hits.insert(Self.item(pin),at:0)
                    if hits.count>24 {hits.removeLast()}
                }
            }
        }
        let input=searchText.trimmingCharacters(in:.whitespacesAndNewlines)
        for pin in CorridorIndex.find(input).prefix(12).reversed() {
            hits.removeAll { $0.id == pin.id || ($0.osmReference != nil && $0.osmReference == pin.osmReference) }
            hits.insert(pin, at: 0)
        }
        let global=worldStations(matching:input).filter { row in
            !hits.contains(where:{$0.id==row.id || (row.osmReference != nil && $0.osmReference==row.osmReference) ||
                (row.tags["atlas:providerID"]==nil && $0.name==row.name && RailTrackJourney.metres($0.coordinate,row.coordinate)<80)})
        }
        let first=global.filter{$0.name.caseInsensitiveCompare(input) == .orderedSame}
        let split=hits.firstIndex(where:{$0.name.caseInsensitiveCompare(input) != .orderedSame}) ?? hits.count
        hits.insert(contentsOf:first,at:split)
        hits.append(contentsOf:global.filter{$0.name.caseInsensitiveCompare(input) != .orderedSame})
        return Array(hits.prefix(24))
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
        detailTask?.cancel();detailBox=nil;speedLines=[];lookup?.cancel();routeProfileWork?.cancel()
        routeProfileLoading=false;trackNotice="";nearbyTracks=[];discoveredRoutes=[]
        firstFrameWork?.cancel();firstFrame=RailFirstFrame();committedRailKeys=[]
        railAccessPaused=false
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
        cnWindow=nil
        if mode == .offline {mergeOfflineTracks()}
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
        if mode == .offline { fitDataset();refreshOfflineTracks(force:true) }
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
                         subtitle: station.tags["atlas:directoryEntry"]=="yes" && !["station","halt"].contains(station.tags["railway"] ?? "") ? "铁路站所" :
                            station.tags["construction:railway"] != nil ? "在建车站" :
                            (station.tags["station"] == "subway" || station.tags["subway"] == "yes" ? "地铁车站" : "铁路车站"),
                         tags: station.tags, coordinate: station.coordinate)
    }

    static func item(_ line: RailLine) -> RailwaySelection {
        RailwaySelection(id: line.id, name: line.name, subtitle: line.category.title,
                         tags: line.tags, coordinate: line.coordinates[line.coordinates.count / 2])
    }
}
