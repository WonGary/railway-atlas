#if os(macOS)
import Foundation
import MapKit
import SwiftUI
import RailwayCore

@MainActor
enum MetroLoadingValidation {
    static func run() async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MetroLoadingProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let store = RailwayMapStore(tileSession: session)
        store.mapMode = .apple
        store.enrichWikiColours = false
        store.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.58, longitude: 127.10),
                                         span: MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.045))
        store.refreshViewport(force: true)
        try await Task.sleep(for: .milliseconds(500))
        guard MetroLoadingProtocol.state.requests == 1 else { throw DataError.invalid("Colour request did not start alongside rail tiles") }
        let generation = store.metroGeneration
        for factor in [0.65, 0.8, 1.25, 1 / 0.65] {
            store.zoom(factor)
            try await Task.sleep(for: .milliseconds(100))
            guard store.metroGeneration == generation else { throw DataError.invalid("Zoom cancelled city colour request") }
        }
        for _ in 0..<80 {
            if !store.metroLoading && store.assemblyTask == nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard !store.metroLoading, MetroLoadingProtocol.state.requests == 1,
              store.onlineLines.contains(where: { $0.appearance.colors.first?.hex == "#00A84D" }) else {
            throw DataError.invalid("Delayed colour response was lost or requested twice after zoom")
        }
        store.changeMode(.cached)
        for _ in 0..<80 {
            if !store.onlineLoading && store.assemblyTask == nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard store.onlineLines.contains(where: { $0.appearance.colors.first?.hex == "#00A84D" }),
              MetroLoadingProtocol.state.requests == 1 else { throw DataError.invalid("Offline reload lost the learned line colour") }
        MetroLoadingProtocol.state.setFailure(true, longitude: 126.70)
        let retry = RailwayMapStore(tileSession: session, metroRetryDelays: [1])
        retry.mapMode = .apple; retry.enrichWikiColours = false
        retry.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.58, longitude: 126.70),
                                          span: MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.045))
        retry.refreshViewport()
        for _ in 0..<70 {
            if retry.metroNeedsRetry { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard retry.metroNeedsRetry else { throw DataError.invalid("Failed metro attempt was incorrectly marked complete") }
        MetroLoadingProtocol.state.setFailure(false, longitude: 126.70)
        await retry.tileRepository.retrySources()
        for _ in 0..<60 {
            if !retry.metroNeedsRetry && !retry.metroLoading && retry.assemblyTask == nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard !retry.metroNeedsRetry, retry.onlineLines.contains(where: { $0.appearance.colors.first?.hex == "#00A84D" }) else {
            throw DataError.invalid("Metro did not recover automatically after a temporary outage")
        }
        retry.changeMode(.cached)
        return "Delayed Seoul relation response survives four zoom changes: one geometry request, one city generation, matching line colour. Offline reload keeps the colour with no new request. A temporarily failed city request is retried automatically and colours arrive after recovery. Local protocol fixture with shortened retry delay, no external service or credentials used."
    }
}

private final class MetroLoadingState: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var failure = false
    private var longitude = 127.10
    func record() { lock.lock(); count += 1; lock.unlock() }
    var requests: Int { lock.lock(); defer { lock.unlock() }; return count }
    func setFailure(_ value: Bool, longitude: Double) {
        lock.lock(); defer { lock.unlock() }
        failure = value; self.longitude = longitude
    }
    var response: (Bool, Double) { lock.lock(); defer { lock.unlock() }; return (failure, longitude) }
}
private final class MetroLoadingProtocol: URLProtocol, @unchecked Sendable {
    static let state = MetroLoadingState()
    private var pending: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "data" })?.value ?? ""
        let geometry = query.contains("way(r.routes)")
        if geometry { Self.state.record() }
        let (failed, longitude) = Self.state.response
        let data = query.isEmpty ? Data() : Data("""
        {"elements":[
          {"type":"relation","id":2404374,"tags":{"route":"subway","network":"수도권 전철","ref":"2"},"members":[
            {"type":"way","ref":1234,"geometry":[{"lat":37.58,"lon":\(longitude - 0.01)},{"lat":37.581,"lon":\(longitude + 0.01)}]}]}
        ]}
        """.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: query.isEmpty ? 204 : failed ? 503 : 200,
                                       httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=600"])!
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        pending = work
        if geometry && !failed { DispatchQueue.global().asyncAfter(deadline: .now() + 1.2, execute: work) }
        else { work.perform() }
    }
    override func stopLoading() { pending?.cancel() }
}
#endif

#if os(macOS)
/// Exercise the real viewport planner, decoder, assembler and render groups.
/// The private fixture only returns a delayed denial. No external tile requests.
private final class DeniedRailProtocol: URLProtocol, @unchecked Sendable {
    static let state = MetroLoadingState()
    private var pending: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.state.record()
        let response=HTTPURLResponse(url:request.url!,statusCode:403,httpVersion:"HTTP/1.1",headerFields:nil)!
        let work=DispatchWorkItem { [weak self] in
            guard let self else{return}
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
        pending=work
        DispatchQueue.global().asyncAfter(deadline:.now()+1.30,execute:work)
    }
    override func stopLoading(){pending?.cancel()}
}

@MainActor
enum RailwaySpeedValidation {
    static func run(_ directory:URL) async throws {
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[DeniedRailProtocol.self]
        let session=URLSession(configuration:config)
        defer {session.invalidateAndCancel()}
        let model=RailwayMapStore(tileSession:session)
        model.mapMode = .apple
        model.tileSource="https://fixture.invalid"
        model.enrichWikiColours=false
        model.showsNationalMetroOverview=false
        model.showsStationLayouts=false
        let a=RailTile(z:7,x:63,y:43).bounds,b=RailTile(z:7,x:67,y:45).bounds
        let bounds=MapBounds(south:b.south+0.02,west:a.west+0.02,north:a.north-0.02,east:b.east-0.02)
        let file=directory.appendingPathComponent("speed.txt")
        var notes=[String]()
        func record(_ text:String) throws {
            notes.append(text); try notes.joined(separator:"\n").write(to:file,atomically:true,encoding:.utf8)
        }
        let start=ProcessInfo.processInfo.systemUptime
        func ms()->Int { Int((ProcessInfo.processInfo.systemUptime-start)*1000) }
        model.viewportChanged(bounds.region,width:1440,height:860)
        guard model.tilesExpected==30, model.tileZoom==7 else{throw DataError.invalid("not a 30 tile fixture")}
        var first:Int?,detail:Int?,last=0,maxGap=0
        while ms()<120000 {
            try await Task.sleep(for:.milliseconds(10))
            let t=ms();maxGap=max(maxGap,t-last);last=t
            if first==nil && !model.renderGroups.isEmpty {
                first=t;try record("first=\(t) ms, groups=\(model.renderGroups.count), lines=\(model.visibleLines.count)")
            }
            if detail==nil && !model.onlineLines.isEmpty {detail=t;try record("detail=\(t) ms")}
            if !model.onlineLoading && model.assemblyTask==nil && t>300 {break}
        }
        await model.firstFrameWork?.value
        try record("overview=\(model.overviewSegments), stationSnapshot=\(model.stationSnapshotCount)")
        guard model.assemblyTask==nil,model.overviewSegments>0,model.stationSnapshotCount==0,
              !model.onlineLines.contains(where:{$0.tags["atlas:displayOnly"] != nil}),
              !model.activeStations.contains(where:{$0.id.hasPrefix("rapid/")}),
              model.tilesReady+model.failedTiles==30,model.assemblyPasses<=1,model.railAccessPaused
        else {throw DataError.invalid("Preview leaked into detail or an empty publish repeated")}
        try record("settled=\(ms()) ms, max-main-gap=\(maxGap) ms, ready=\(model.tilesReady)/\(model.tilesExpected), failed=\(model.failedTiles), network=\(DeniedRailProtocol.state.requests), assemblies=\(model.assemblyPasses), visible=\(model.visibleLines.count), groups=\(model.renderGroups.count), status=\(model.onlineStatus)")
        if CommandLine.arguments.contains("--speed-screens") {
            try await checkScreen(model,directory:directory,record:record)
        }
    }

    private static func checkScreen(_ model:RailwayMapStore,directory:URL,record:(String)throws->Void) async throws {
        model.applySizePreset(5)
        model.standardBasemapSource = .apple
        let w=NSWindow(contentRect:NSRect(x:20,y:50,width:1080,height:700),styleMask:[.titled],backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false
        w.title="铁路加载 · 独立测试"
        w.contentView=NSHostingView(rootView:AppleRailwayMap(store:model).preferredColorScheme(.dark))
        w.orderFront(nil)
        defer{w.orderOut(nil)}
        func mapView(_ v:NSView)->MKMapView? {
            if let map=v as? MKMapView{return map}
            for sub in v.subviews {if let map=mapView(sub){return map}}
            return nil
        }
        try await Task.sleep(for:.seconds(1))
        guard let host=w.contentView,let map=mapView(host) else{throw DataError.invalid("测试地图未显示")}
        // Keep basemap separate from the simulated railway provider.
        for (name,lat,lon,span) in [("rhein",49.70,6.40,10.7),("frankfurt",50.10,8.66,0.98)] {
            model.region=MKCoordinateRegion(center:.init(latitude:lat,longitude:lon),span:.init(latitudeDelta:span*0.4,longitudeDelta:span))
            model.cameraRevision+=1
            model.viewportChanged(model.region,width:1080,height:700)
            try await Task.sleep(for:.milliseconds(1700))
            await model.firstFrameWork?.value
            try await Task.sleep(for:.milliseconds(650))
            let paths=map.overlays.compactMap{$0 as? MKMultiPolyline}.reduce(0){$0+$1.polylines.count}
            let stations=map.annotations.compactMap{$0 as? StationAnnotation}.count
            try record("MapKit \(name): z=\(model.tileZoom), polylines=\(paths), stations=\(stations), overview=\(model.overviewSegments)")
            guard paths>0,model.overviewSegments>0,(name != "frankfurt" || stations>0) else{throw DataError.invalid("地图没有接收预览线路或车站")}
            _=try await OnlineUIValidation.capture(name,directory:directory,window:w)
        }
        for lon in [12.32,114.2,-74.0,8.66] {
            model.viewportChanged(MKCoordinateRegion(center:.init(latitude:50.1,longitude:lon),
                span:.init(latitudeDelta:0.45,longitudeDelta:0.98)),width:1080,height:700)
        }
        await model.firstFrameWork?.value
        guard model.visibleStations.contains(where:{$0.name.contains("Frankfurt")}),
              !model.visibleStations.contains(where: {abs($0.coordinate.longitude-8.66)>1.5}),
              model.activeStations.isEmpty else {throw DataError.invalid("旧视野越过新视野")}
        try record("PASS rapid viewport changes, only final region visible")
        model.showsStations=false
        model.networks.remove(.railway)
        guard model.overviewSegments==0,model.visibleStations.isEmpty else{throw DataError.invalid("图层开关没有移除预览")}
        try record("PASS original map entry, zoom switch, station and track filters")

    }
}
#endif
