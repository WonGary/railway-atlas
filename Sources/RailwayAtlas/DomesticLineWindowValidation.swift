#if os(macOS)
import AppKit
import Foundation
import MapKit
import RailwayCore
import WebKit

/// Observes the application's own visible map. The reference is decoded outside
/// the app from the delivered ZIP; it is never injected into the map or its cache.
@MainActor enum DomesticLineWindowValidation {
    static func checkSectionCard(_ store: RailwayMapStore, window: NSWindow, directory: URL) async throws {
        let lines = try InspectionDirectory.bundled.get().byTitle
        let samples = [("临哈线临额段",20,17),("沪昆线",129,128),("南唐联络线",2,1),("前抚线",6,5),("嘉镜线",5,3),("延庆线",2,1),("水红线",19,16),("韶山线",2,1)]
        var rows: [[String:Any]] = []
        let receipt = directory.appendingPathComponent("section-card.json")
        func save(_ stage: String) throws {
            let record: [String:Any] = ["build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") ?? "", "stage":stage,"rows":rows]
            try JSONSerialization.data(withJSONObject:record, options:[.prettyPrinted,.sortedKeys]).write(to:receipt,options:.atomic)
        }
        func wait(_ predicate: () -> Bool) async throws {
            for _ in 0..<400 {
                if predicate() { return }
                try await Task.sleep(for:.milliseconds(25))
            }
            throw DataError.invalid("等待区段卡更新超时")
        }
        store.mapMode = .cached
        for (i, sample) in samples.enumerated() {
            let (title, stations, count) = sample
            guard let line = lines[title], line.stops.count == stations else { throw DataError.invalid("站序对照不符") }
            store.focusDirectoryLine(title, names: line.stops.map(\.name), fit: true)
            let before = "\(count)/\(stations - 1) 个区间"
            try await wait { store.lineFocus?.overviewStatus?.contains(before) == true }
            let paths = store.lineFocus?.paths ?? [], camera = store.cameraRevision
            if title=="沪昆线" || title=="南唐联络线" {
                guard !paths.isEmpty,store.lineFocus?.overviewStatus?.hasPrefix("全线已补全")==true else {
                    throw DataError.invalid("线路仍有接续缺口")
                }
                if title=="沪昆线" {
                    guard store.stationBoardPins.contains(where:{$0.name=="新桥" && RailTrackJourney.metres($0.coordinate,Coordinate(31.061403,121.319146))<20}) else {
                        throw DataError.invalid("新桥站位未落在沪昆正线上")
                    }
                }
                rows.append(["line":title,"before":before,"paths":paths.count,"complete":true])
                try save("已核对\(title)")
                continue
            }
            let pins = store.stationBoardPins.map(\.id)
            try save("正在点击\(title)")
            let start = ContinuousClock.now
            try await JourneyInspectionValidation.press(i == 0 ? "load-sections-open" : "load-sections-closed",label:"",window)
            try await wait {
                let text = store.lineFocus?.overviewStatus ?? ""
                return !store.refreshingDirectorySections && (text.contains("待查区段") || text.contains("区段已核对"))
            }
            let after = store.lineFocus?.overviewStatus ?? ""
            guard store.cameraRevision == camera, store.lineFocus?.paths.starts(with:paths) == true,
                  store.stationBoardPins.map(\.id) == pins else { throw DataError.invalid("刷新改变了视野、已有轨迹或站所") }
            if i == 0 && after.contains(before) {
                guard after.contains("临河—巴彦淖尔"), after.contains("巴彦淖尔—新华西街所") else {throw DataError.invalid("缺段名称不符")}
            }
            rows.append(["line":title,"before":before,"after":after,"card":i == 0 ? "expanded" : "collapsed",
                         "originalPathsPreserved":paths.count,"cameraUnchanged":true,"elapsed":"\(start.duration(to:.now))"])
            try save("已核对\(title)")
            if i == 0 { try await JourneyInspectionValidation.press("collapse-section-card",label:"",window) }
        }
        try save("通过")
    }
    private struct Reference: Decodable { let title:String,station:String,names:[String],pins:[[Double]],edges:[[[Double]]],sha256:String }
    private static func child<T:NSView>(_ v:NSView,_ t:T.Type)->T? {
        (v as? T) ?? v.subviews.lazy.compactMap { child($0,t) }.first
    }
    static func run(_ store:RailwayMapStore,window:NSWindow?,directory:URL) async throws {
        guard let window,let root=window.contentView else { throw DataError.invalid("找不到真实窗口") }
        let dest=directory.appendingPathComponent("line-window.json")
        var log:[String:Any]=["status":"running","os":ProcessInfo.processInfo.operatingSystemVersionString,
            "pid":ProcessInfo.processInfo.processIdentifier,"version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "",
            "build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""]
        func save(_ stage:String)throws {
            log["stage"]=stage;log["updated"]=ISO8601DateFormatter().string(from:Date())
            try JSONSerialization.data(withJSONObject:log,options:[.prettyPrinted,.sortedKeys]).write(to:dest,options:.atomic)
        }
        let ref=try JSONDecoder().decode(Reference.self,from:Data(contentsOf:directory.appendingPathComponent("reference.json")))
        guard ref.names.count>=2,ref.names.contains(ref.station),ref.pins.count==ref.names.count else {
            throw DataError.invalid("对照与交付数据不符")
        }
        log["reference"]=ref.sha256; log["title"]=ref.title;log["station"]=ref.station
        let jsTitle=String(decoding:try JSONEncoder().encode(ref.title+" ·"),as:UTF8.self)
        try save("打开\(ref.station)站")
        guard let entry=NationalDirectoryPins.all.first(where:{$0.name==ref.station}) else {throw DataError.invalid("地图目录未找到入口：\(ref.station)")}
        store.changeMode(.apple);store.showsStations=true
        window.makeKeyAndOrderFront(nil)
        store.region=MKCoordinateRegion(center:store.alignment.display(entry.coordinate).location,span:.init(latitudeDelta:0.055,longitudeDelta:0.072))
        store.cameraRevision+=1
        for _ in 0..<100 {
            if let map=child(root,MKMapView.self), let pin=map.annotations.compactMap({$0 as? StationAnnotation}).first(where:{
                $0.station.name==ref.station && map.view(for:$0) != nil
            }),let picker=map.delegate as? AppleRailwayMap.Coordinator {
                picker.pickFeature(map.convert(pin.coordinate,toPointTo:map),map:map,touch:false)
                if store.selection?.name==ref.station {break}
            }
            try await Task.sleep(for:.milliseconds(100))
        }
        guard let selected=store.selection,selected.name==ref.station else {throw DataError.invalid("地图上未点中\(ref.station)站")}
        try await JourneyInspectionValidation.press("station-directory-disclosure/\(selected.id)",label:"",window)
        let prepare="""
        (()=>{const g=document.querySelector('[data-directory-group=lines]');if(!g)return null;
          if(!g.open)g.querySelector(':scope > summary').click();
          const s=[...g.querySelectorAll('details > summary')].find(s=>s.textContent.startsWith(\(jsTitle)));
          if(!s||s.parentNode.open)return null;s.scrollIntoView({block:'center',behavior:'instant'});
          const r=s.getBoundingClientRect(),x=r.left+r.width/2,y=r.top+r.height/2;
          if(!s.contains(document.elementFromPoint(x,y)))return null;
          s.addEventListener('click',e=>{window.__lineClick={trusted:e.isTrusted,title:s.textContent};},{once:true});
          return [x,y,innerWidth,innerHeight];})()
        """
        var click:[Double]?
        for _ in 0..<100 {
            if let web=child(root,WKWebView.self),let answer=try? await web.evaluateJavaScript(prepare) as? [Double],answer.count==4 {click=answer;break}
            try await Task.sleep(for:.milliseconds(80))
        }
        guard let web=child(root,WKWebView.self),let click,let map=child(root,MKMapView.self),store.lineFocus?.title != ref.title else {
            throw DataError.invalid("右侧经由表未提供可点击的\(ref.title)")
        }
        let initial=map.region
        log["initialRegion"]=[initial.center.latitude,initial.center.longitude,initial.span.latitudeDelta,initial.span.longitudeDelta]
        log["panels"]=["left":store.panelVisible,"right":store.inspectorVisible,"status":store.statusVisible,"leftMode":"\(store.panelLayout)","rightMode":"\(store.inspectorLayout)"]
        log["alignment"]=store.alignment.rawValue
        try save("从右栏点选\(ref.title)")
        let local=NSPoint(x:click[0]*web.bounds.width/click[2],y:web.isFlipped ? click[1]*web.bounds.height/click[3] : web.bounds.height*(1-click[1]/click[3]))
        let point=web.convert(local,to:nil)
        let start=ProcessInfo.processInfo.systemUptime
        var fallbackMs:Double?
        func elapsed()->Double {(ProcessInfo.processInfo.systemUptime-start)*1000}
        log["clock"]="first-window-mouse-down"
        for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            if let event=NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:kind == .leftMouseDown ? 1:0) {window.sendEvent(event)}
        }
        var input="window-mouse"
        func screenFraction(_ p:CGPoint)->[Double] {
            let s=window.convertPoint(toScreen:map.convert(p,to:nil))
            return [(s.x-window.frame.minX)/window.frame.width,(window.frame.maxY-s.y)/window.frame.height]
        }
        func projection(_ c:CLLocationCoordinate2D)->[Double] { screenFraction(map.convert(c,toPointTo:map)) }
        func screenBox(_ id: String) -> [Double]? {
            guard let canvas=PanelLayoutMeasurements.frames["line-map-surface"]?.values.first(where:{ !$0.isEmpty }),
                  let rect=PanelLayoutMeasurements.frames[id]?.values.first(where:{ !$0.isEmpty }) else { return nil }
            func corner(_ x:CGFloat,_ y:CGFloat)->[Double] {
                let dx=(x-canvas.minX)*map.bounds.width/canvas.width,dy=(y-canvas.minY)*map.bounds.height/canvas.height
                return screenFraction(CGPoint(x:map.bounds.minX+dx,y:map.isFlipped ? map.bounds.minY+dy : map.bounds.maxY-dy))
            }
            return corner(rect.minX,rect.minY)+corner(rect.maxX,rect.maxY)
        }
        func pinList()->[String:[StationAnnotation]] {Dictionary(grouping:map.annotations.compactMap{$0 as? StationAnnotation},by:{$0.station.name})}
        func lineOverlay()->MKMultiPolyline? {
            guard let f=store.lineFocus,f.title==ref.title,!f.paths.isEmpty else{return nil}
            return map.overlays.compactMap{$0 as? MKMultiPolyline}.first{$0.title=="focus-rail" && $0.polylines.count==f.paths.count}
        }
        func visiblePins()->(missing:[String],noView:[String],outside:[String],positions:[[Double]]) {
            let byName=pinList()
            var missing=[String](),noView=[String](),outside=[String](),positions=[[Double]]()
            for (i,name) in ref.names.enumerated() {
                let raw=Coordinate(ref.pins[i][0],ref.pins[i][1])
                guard let pin=(byName[name] ?? []).min(by:{RailTrackJourney.metres($0.station.coordinate,raw)<RailTrackJourney.metres($1.station.coordinate,raw)}),
                      RailTrackJourney.metres(pin.station.coordinate,raw)<=250 else {missing.append(name);continue}
                guard let v=map.view(for:pin),v.window===window,!v.isHiddenOrHasHiddenAncestor,v.alphaValue>0.05,
                      v.image != nil,!v.bounds.isEmpty else {noView.append(name);continue}
                let p=map.convert(pin.coordinate,toPointTo:map)
                positions.append(screenFraction(p))
                let floatPanels=[("left-map-panel",store.panelVisible && store.panelLayout == .floating),
                                 ("right-map-inspector",store.inspectorVisible && store.inspectorLayout == .floating),
                                 ("line-status-card",true)]
                let f=screenFraction(p)
                let covered=floatPanels.contains{ id,visible in
                    guard visible,let r=screenBox(id) else {return false}
                    return f[0]>=r[0] && f[0]<=r[2] && f[1]>=r[1] && f[1]<=r[3]
                }
                if !map.visibleRect.contains(p) || covered {outside.append(name)}
            }
            return(missing,noView,outside,positions)
        }
        func projectedPaths()->[[[Double]]] {
            lineOverlay()?.polylines.map { part in
                let points=part.points()
                return (0..<part.pointCount).map { projection(points[$0].coordinate) }
            } ?? []
        }
        func closeOnScreen(_ a:[[Double]],_ b:[[Double]])->Bool {
            a.count==b.count && zip(a,b).allSatisfy { u,v in
                abs(u[0]-v[0])*window.frame.width<1 && abs(u[1]-v[1])*window.frame.height<1
            }
        }
        var frames=[[String:Any]]()
        func takeFrame(_ name:String) async throws {
            let pins=visiblePins(),before=projectedPaths(),card=screenBox("line-status-card") ?? []
            let began=elapsed()
            let method=try await OnlineUIValidation.capture(name,directory:directory,window:window)
            let ended=elapsed(),after=visiblePins(),pathsAfter=projectedPaths()
            var frame:[String:Any]=["name":name,"capture":method.rawValue,"startMs":began,"ms":ended,
                "stable":closeOnScreen(pins.positions,after.positions) && before.count==pathsAfter.count
                    && zip(before,pathsAfter).allSatisfy{closeOnScreen($0.0,$0.1)} && card==(screenBox("line-status-card") ?? []),
                "pins":pins.positions,"paths":before,"missingPins":pins.missing,"noView":pins.noView,"card":card,
                "occludedOrOutside":pins.outside,"model":store.lineFocus?.overviewStatus ?? ""]
            if let fallbackMs { frame["afterFallbackMs"]=ended-fallbackMs }
            if let o=lineOverlay(), let renderer=map.renderer(for:o) as? MKOverlayPathRenderer,
               let color=renderer.strokeColor?.usingColorSpace(.sRGB) {
                frame["inkRGB"]=[color.redComponent,color.greenComponent,color.blueComponent]
            }
            frame["edges"]=before.map { path in path.isEmpty ? [] : [0.25,0.5,0.75].map {path[Int((Double(path.count-1)*$0).rounded())]} }
            if name=="before-five" {log["early"]=frame}
            frames.append(frame)
        }
        var first=[String:Double](),last=[String:Any](),stable=0,prior=[[Double]](),trace=[[String:Any]]()
        let schedule:[(Double,String)]=[(3300,"before-five"),(4730,"deadline-pre"),(5050,"deadline-post")]
        while elapsed()<12000 {
            let ms=elapsed()
            if input=="window-mouse",ms>900,store.lineFocus?.title != ref.title,
               (try? await web.evaluateJavaScript("!!window.__lineClick") as? Bool)==false {
                // Some background WindowServer sessions ignore in-process mouse events.
                // Keep the original user clock. A fallback is a second, untrusted action.
                fallbackMs=elapsed();log["ignoredMouseMs"]=fallbackMs;input="dom-click"
                _=try await web.evaluateJavaScript("[...document.querySelectorAll('[data-directory-group=lines] details > summary')].find(s=>s.textContent.startsWith(\(jsTitle))).click()")
                continue
            }
            let focus=store.lineFocus, overlay=lineOverlay(), pins=visiblePins()
            let geometry=overlay?.polylines.reduce(0){$0+$1.pointCount} ?? 0
            let drawable=overlay.flatMap {map.renderer(for:$0)} as? MKOverlayPathRenderer
            let model=focus?.title==ref.title && focus?.overviewStatus?.hasPrefix("全线已补全")==true
            let lineReady=geometry>=2 && (drawable?.lineWidth ?? 0)>0 && (drawable?.alpha ?? 0)>0
            let pinsReady=pins.missing.isEmpty && pins.noView.isEmpty && pins.outside.isEmpty
            if model && first["modelMs"]==nil {first["modelMs"]=elapsed()}
            if lineReady && first["overlayMs"]==nil {first["overlayMs"]=elapsed()}
            if focus?.title==ref.title && pinsReady && screenBox("line-status-card") != nil && first["pinsVisibleMs"]==nil {first["pinsVisibleMs"]=elapsed()}
            last=["timeMs":elapsed(),"modelComplete":model,"overlayPoints":geometry,"renderer":drawable != nil,
                "missing":pins.missing,"noView":pins.noView,"outsideOrUnderPanel":pins.outside]
            if trace.isEmpty || first["sampleBucket"] != floor(ms/500) {
                trace.append(["ms":elapsed(),"model":model,"points":geometry,"drawable":lineReady,"pinViews":pins.positions.count,"outside":pins.outside.count])
                first["sampleBucket"]=floor(ms/500)
            }
            let steady=prior.count==ref.names.count && pins.positions.count==ref.names.count && zip(prior,pins.positions).allSatisfy{a,b in
                abs(a[0]-b[0])*window.frame.width<1 && abs(a[1]-b[1])*window.frame.height<1
            }
            stable=model && lineReady && pinsReady ? (steady ? stable+1 : 1) : 0
            prior=pins.positions
            if stable>=2 && first["twoFramesMs"]==nil {first["twoFramesMs"]=elapsed()}
            if frames.count<schedule.count, elapsed()>=schedule[frames.count].0 {try await takeFrame(schedule[frames.count].1)}
            try await Task.sleep(for:.milliseconds(30))
        }
        first.removeValue(forKey:"sampleBucket")
        log["input"]=input;log["click"]=(try? await web.evaluateJavaScript("window.__lineClick || {}")) as? [String:Any] ?? [:]
        log["timings"]=first;log["observations"]=trace;log["last"]=last;log["statusText"]=store.lineFocus?.overviewStatus ?? ""
        try save("保存真实窗口与绘图坐标")
        try await takeFrame("window")
        log["frames"]=frames
        log["capture"]=frames.last?["capture"];log["captureCompletedMs"]=frames.last?["ms"]
        let positionsAfter=visiblePins().positions
        log["frameStableAcrossCapture"]=prior.count==ref.names.count && positionsAfter.count==ref.names.count && zip(prior,positionsAfter).allSatisfy{a,b in
            abs(a[0]-b[0])*window.frame.width<1 && abs(a[1]-b[1])*window.frame.height<1
        }
        log["windowPoints"]=[window.frame.width,window.frame.height];log["pinScreen"]=positionsAfter
        log["cardScreen"]=screenBox("line-status-card") ?? []
        var maxError=0.0,wrongEdges=[Int](),probes=[[[Double]]]()
        if let overlay=lineOverlay(),let ren=map.renderer(for:overlay) as? MKOverlayPathRenderer {
            if let rgb=ren.strokeColor?.usingColorSpace(.sRGB) {log["inkRGB"]=[rgb.redComponent,rgb.greenComponent,rgb.blueComponent]}
            log["lineWidth"]=ren.lineWidth
            let runtimePaths=store.lineFocus?.paths ?? []
            log["runtimeWGSPaths"]=runtimePaths.map {$0.map {[$0.latitude,$0.longitude]}}
            for (i,part) in overlay.polylines.enumerated() {
                guard runtimePaths.indices.contains(i) else { wrongEdges.append(i);continue }
                let expected=store.alignment.displaySegments(runtimePaths[i])
                guard expected.count==1,expected[0].count==part.pointCount else {wrongEdges.append(i);probes.append([]);continue}
                let ptr=part.points()
                for k in 0..<part.pointCount {
                    let c=ptr[k].coordinate,e=RailTrackJourney.metres(Coordinate(c.latitude,c.longitude),expected[0][k])
                    maxError=max(maxError,e);if e>2 && wrongEdges.last != i {wrongEdges.append(i)}
                }
                probes.append([0.25,0.5,0.75].map{ fraction in projection(ptr[Int((Double(part.pointCount-1)*fraction).rounded())].coordinate) })
            }
        }
        log["edgeScreen"]=probes;log["mismatchedEdges"]=wrongEdges;log["maxEdgeVertexErrorMetres"]=maxError
        log["status"] = stable>=2 && !probes.isEmpty && wrongEdges.isEmpty ? "runtime-geometry-and-views-complete" : "incomplete"
        try save("结束")
    }
}
#endif
