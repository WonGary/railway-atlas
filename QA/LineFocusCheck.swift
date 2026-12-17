import Foundation
import MapKit
import SwiftUI
import RailwayCore
@testable import RailwayAtlas

private struct Failure: Error { let message: String; init(_ m: String) { message=m } }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(message) } }
private actor Gate {
    var pending: CheckedContinuation<Void,Never>?
    var waiting: Bool { pending != nil }
    func hold() async { await withCheckedContinuation { pending=$0 } }
    func release() { pending?.resume(); pending=nil }
}
private final class StationTSV: URLProtocol, @unchecked Sendable {
    override class func canInit(with request:URLRequest)->Bool {request.url?.host=="qlever.dev"}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading() {
        let url=request.url!
        let query=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first{$0.name=="query"}?.value ?? ""
        let ok=query.contains("\"合村线路所\"")
        let response=HTTPURLResponse(url:url,statusCode:ok ? 200 : 400,httpVersion:"HTTP/1.1",headerFields:nil)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        let tsv="?id\t?n\t?p\n<https://www.openstreetmap.org/node/9246201063>\t\"合村线路所\"\tPOINT(119.433537 35.428047)\n"
        client?.urlProtocol(self,didLoad:Data(tsv.utf8));client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

@main struct LineFocusCheck {
    struct Missing:Decodable { var i:Int, name:String
        init(from decoder:Decoder)throws {var c=try decoder.unkeyedContainer();i=try c.decode(Int.self);name=try c.decode(String.self)}
    }
    struct GapLine:Decodable {let missing:[Missing]}
    struct Fixture:Decodable {let lines:[String:GapLine]}
    struct Match:Decodable {let name:String,p:[Double],ref:String}
    struct Val:Decodable {let items:[String:Match]}
    struct Expected:Decodable {let lines:[String:Val]}
    @MainActor static func onlineCheck(reader:LineOverviewReader,store:RailwayMapStore,catalog:[InspectionLine]) async throws {
        let line=try catalog.first{$0.title=="青盐线"}.unwrap("缺少青盐线")
        let names=line.stops.map(\.name),i=6
        var base=try await reader.load(line.title,requested:names).unwrap("缺少分片")
        try check(names[i]=="合村所" && base.pins.count==19,"对照数据已变")
        let sampleID="line:青盐线:6"
        base.pins.removeAll{$0.id==sampleID};base.lookupMissing=[i]
        let fixture=base
        if let kun=try await reader.load("昆河线",requested:nil) {
            try check(kun.note.contains("待定位：广卫村、跑马山"),"缺站状态应显示站名")
        } else {throw DataError.invalid("找不到昆河线分片")}
        do {
            let config=URLSessionConfiguration.ephemeral; config.protocolClasses=[StationTSV.self]
            let provider=LineStationLookup(session:URLSession(configuration:config))
            for (mode,ref,p,expected) in [
                ("remote","node/1",[39.9,116.4],1),
                ("local","node/2",[35.428047,119.433537],0),
                ("held-id","node/9246201063",[39.9,116.4],0)
            ] {
                var trial=fixture; trial.lookupHeld=["\(i)":[.init(ref:ref,p:p)]]
                let hits=try await provider.resolve(trial,line)
                try check(hits.count==expected,"同名旧候选处理异常：\(mode)")
            }
            print("native-station: unrelated previous result allows a new site; local ambiguity and rejected ID stay unplaced")
        }
        for action in ["late","switch","offline"] {
            let gate=Gate()
            let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[StationTSV.self]
            let provider=LineStationLookup(session:URLSession(configuration:config))
            let subject=RailwayMapStore(loadOverview:{title,names in
                if title==line.title {return fixture};return try await reader.load(title,requested:names)
            },lookupStations:{a,b in
                let answers=try await provider.resolve(a,b)
                await gate.hold();return answers
            })
            subject.passportActivity=store.passportActivity
            subject.mapMode = action=="offline" ? .cached : .apple
            let start=ContinuousClock.now
            subject.focusDirectoryLine(line.title,names:names,fit:true)
            try await until {subject.stationBoardPins.count==18}
            if action=="offline" {
                try await Task.sleep(for:.milliseconds(120))
                let waiting=await gate.waiting
                try check(!waiting && subject.stationBoardPins.count==18,"离线模式不应发出查询")
                print("native-station offline: existing=18; external request=0");continue
            }
            while !(await gate.waiting) {
                try check(start.duration(to:.now) < .seconds(5),"原生站所查询未启动");try await Task.sleep(for:.milliseconds(5))
            }
            if action=="late" {
                try await until {subject.lineFocus?.overviewStatus?.contains("仍在后台")==true}
                subject.releaseLineFit();let camera=subject.cameraRevision
                await gate.release()
                try await until {subject.stationBoardPins.count==19}
                try check(subject.cameraRevision==camera && subject.stationBoardPins.contains{$0.id==sampleID &&
                    $0.tags["atlas:stationRef"]=="node/9246201063"},"晚到站所或相机不正确")
                print("native-station late \(start.duration(to:.now)) 18→19")
            } else {
                let other=try catalog.first{$0.title=="京沪高速线"}.unwrap("缺少对照线路")
                subject.focusDirectoryLine(other.title,names:other.stops.map(\.name),fit:true)
                try await until{subject.stationBoardPins.count==27}
                await gate.release();try await Task.sleep(for:.milliseconds(120))
                try check(subject.lineFocus?.title==other.title && !subject.stationBoardPins.contains{$0.id==sampleID},"旧站回画")
                print("native-station switch: old reply ignored")
            }
        }
    }
    @MainActor static func verifyGaps(folder:URL,catalog:[InspectionLine],store:RailwayMapStore,map:MKMapView?) async throws {
        let decoder=JSONDecoder()
        let base=try decoder.decode(Fixture.self,from:Data(contentsOf:folder.appendingPathComponent("station-gaps-20261124.json")))
        let expected=try decoder.decode(Expected.self,from:Data(contentsOf:folder.appendingPathComponent("station-matches.json")))
        let dir=Dictionary(uniqueKeysWithValues:catalog.map{($0.title,$0)})
        var times:[(String,Double)]=[],total=0,zero=0
        store.mapMode = .cached
        for title in base.lines.keys.sorted() {
            let row=base.lines[title]!, found=expected.lines[title]?.items ?? [:]
            let stops=try dir[title].unwrap("无此线路").stops
            let absent=Set(row.missing.filter{found[String($0.i)]==nil}.map(\.name))
            let clock=ContinuousClock(),start=clock.now
            store.focusDirectoryLine(title,names:stops.map(\.name),fit:true)
            try await until {
                guard store.lineFocus?.title==title,store.lineFocus?.overviewStatus?.contains("个区间")==true,
                      store.stationBoardPins.count==stops.count-absent.count else {return false}
                let displayed=map?.annotations.compactMap{($0 as? StationAnnotation)?.station} ?? store.visibleStations
                let pins=displayed.filter{$0.id.hasPrefix("line:\(title):")}
                return found.allSatisfy{ i,item in
                    pins.contains{p in p.id=="line:\(title):\(i)" && p.name==item.name && p.tags["atlas:stationRef"]==item.ref &&
                        RailTrackJourney.metres(p.coordinate,Coordinate(item.p[0],item.p[1]))<2}
                } && !pins.contains{absent.contains($0.name)}
            }
            #if os(macOS)
            map?.displayIfNeeded()
            #endif
            let duration=start.duration(to:clock.now).components
            let ms=Double(duration.seconds)*1000+Double(duration.attoseconds)/1e15
            if !found.isEmpty {times.append((title,ms));total+=found.count} else {zero+=1}
            if ["青盐线","京沪高速线","昆河线"].contains(title) {print("station map sample \(title) \(ms) ms recovered=\(found.count)")}
            store.clearLineFocus()
        }
        times.sort{$0.1<$1.1}
        print("station-gaps map=\(map != nil) inspected=\(base.lines.count) improved=\(times.count) recovered=\(total) none=\(zero) p50=\(times[Int(ceil(Double(times.count)*0.50))-1]) p95=\(times[Int(ceil(Double(times.count)*0.95))-1]) slowest=\(times.last!)")
        if let file=ProcessInfo.processInfo.environment["RAILWAY_MAPKIT_BENCH"] {
            let body:[String:Any]=["mapKit":map != nil,"inspected":base.lines.count,"improved":times.count,"recovered":total,"zero":zero,
                                   "times":times.map{["line":$0.0,"ms":$0.1] as [String:Any]}]
            try JSONSerialization.data(withJSONObject:body,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:file),options:.atomic)
        }
        try check(times.allSatisfy{$0.1<5000},"有已核实站所超过五秒才上图")
    }
    @MainActor static func until(_ predicate: () -> Bool, seconds: Int = 10) async throws {
        let end = ContinuousClock.now.advanced(by:.seconds(seconds))
        while !predicate() {
            try check(.now < end, "等待超过 \(seconds) 秒")
            try await Task.sleep(for:.milliseconds(3))
        }
    }
    @MainActor static func main() async throws {
        let folder=MapContextFiles.directory
        struct Contents: Decodable { let lines: [InspectionLine] }
        let directory=try InspectionDirectory.read(Contents.self).lines
        let sample=CommandLine.arguments.dropFirst().first ?? "富西线"
        let names=try directory.first { $0.title==sample }.map { $0.stops.map(\.name) }.unwrap("找不到验收线路")
        let expected=sample=="富西线" ? 56 : 83
        let testFolder=FileManager.default.temporaryDirectory.appendingPathComponent("atlas-focus-check-\(UUID().uuidString)")
        let reader=LineOverviewReader(folder:folder.appendingPathComponent("overviews"))
        // Keep the real station/track pipeline; isolate the test's browse history.
        let store=RailwayMapStore(loadOverview:{ try await reader.load($0,requested:$1) })
        store.passportActivity=PassportActivityStore(directory:testFolder)
        defer { try? FileManager.default.removeItem(at:testFolder) }
        #if os(macOS)
        var window:NSWindow?, mapView:MKMapView?
        if CommandLine.arguments.contains("--mapkit") {
            _=NSApplication.shared
            let w=NSWindow(contentRect:CGRect(x:0,y:0,width:1100,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
            let host=NSHostingView(rootView:AppleRailwayMap(store:store))
            w.contentView=host;w.alphaValue=0;w.orderBack(nil);window=w
            func map(in view:NSView) -> MKMapView? {
                if let m=view as? MKMapView { return m }
                return view.subviews.lazy.compactMap{map(in:$0)}.first
            }
            try await until { host.layoutSubtreeIfNeeded();mapView=map(in:host);return mapView != nil }
        }
        defer {window?.orderOut(nil)}
        if let i=CommandLine.arguments.firstIndex(of:"--station-gaps"),CommandLine.arguments.indices.contains(i+1) {
            try await verifyGaps(folder:URL(fileURLWithPath:CommandLine.arguments[i+1]),catalog:directory,store:store,map:mapView)
            try await onlineCheck(reader:reader,store:store,catalog:directory)
            return
        }
        #endif
        let clock=ContinuousClock()
        for pass in 1...6 {
            let start=clock.now
            store.focusDirectoryLine(sample,names:names,fit:true)
            try await until { store.lineFocus?.overviewStatus?.contains("个区间")==true }
            let focus=try store.lineFocus.unwrap("没有选中线路")
            let coords=Set(store.stationBoardPins.map(\.name))
            try check(store.stationBoardPins.count==expected && coords==Set(names),"地图缺少站所")
            try check(Set(store.visibleStations.map(\.name)).isSuperset(of:coords),"全览没有显示所有站所")
            try check(focus.paths.count>=expected-1 && focus.paths.allSatisfy{$0.count>=2},"缺少区间几何")
            try check(focus.overviewStatus?.hasPrefix("全线已补全")==true,focus.overviewStatus ?? "")
            #if os(macOS)
            if let mapView {
                try await until {
                    let rendered=Set(mapView.annotations.compactMap{($0 as? StationAnnotation)?.station.name})
                    return rendered.isSuperset(of:coords) && mapView.overlays.compactMap{$0 as? MKMultiPolyline}
                        .contains{$0.title=="focus-rail" && $0.polylines.count>=expected-1}
                }
                mapView.displayIfNeeded()
            }
            #endif
            let dt=start.duration(to:clock.now)
            print("\(sample) \(pass==1 ? "cold":"hot") \(dt) \(focus.overviewStatus ?? "") \(focus.paths.count) polylines")
            try check(dt < .seconds(5),"当次完整补全超过 5 秒")
            store.clearLineFocus()
            #if os(macOS)
            if let mapView { try await until { !mapView.overlays.compactMap{$0 as? MKMultiPolyline}.contains{$0.title=="focus-rail"} } }
            #endif
        }
        guard sample=="富西线" else { return }
        let alias=try await reader.load("富嫩线",requested:nil)
        try check(alias?.title==sample && alias?.complete==true && alias?.pins.count==56,"点选轨道别名未找到全线")
        print("physical alias PASS")
        let other=try directory.first{$0.title=="陇海线"}.map{$0.stops.map(\.name)}.unwrap("缺少换线对照")
        for action in ["late","switch","clear"] {
            let gate=Gate()
            let slow=RailwayMapStore(loadOverview:{ title,requested in
                // The old I/O deliberately ignores cancellation to exercise the selection token.
                let answer=try await reader.load(title,requested:requested)
                if title==sample { await gate.hold() }
                return answer
            })
            slow.passportActivity=PassportActivityStore(directory:testFolder)
            let start=clock.now
            slow.focusDirectoryLine(sample,names:names,fit:true)
            while !(await gate.waiting) {
                try check(start.duration(to:clock.now)<(.seconds(5)),"测试读取未启动")
                try await Task.sleep(for:.milliseconds(2))
            }
            if action=="late" {
                try await until { slow.lineFocus?.overviewStatus?.contains("仍在后台")==true }
                let selection=slow.lineFocus?.revision
                slow.focusDirectoryLine(sample,names:names,fit:true)
                try check(slow.lineFocus?.revision==selection,"同线重复点击重启了查询")
                try await Task.sleep(for:.milliseconds(550))
                slow.releaseLineFit()
                let camera=slow.cameraRevision
                await gate.release()
                try await until { slow.lineFocus?.overviewStatus?.hasPrefix("全线已补全")==true }
                try check(slow.cameraRevision==camera && slow.stationBoardPins.count==56,"迟到回填改变了相机或丢站")
                print("late \(start.duration(to:clock.now)) \(slow.lineFocus?.overviewStatus ?? "")")
            } else {
                if action=="switch" {
                    slow.focusDirectoryLine("陇海线",names:other,fit:true)
                    try await until { slow.stationBoardPins.count==83 }
                } else { slow.clearLineFocus() }
                await gate.release()
                try await Task.sleep(for:.milliseconds(50))
                try check(action=="switch" ? slow.lineFocus?.title=="陇海线" && slow.stationBoardPins.count==83 :
                            slow.lineFocus==nil && slow.stationBoardPins.isEmpty,"旧选择污染地图：\(action)")
                print("\(action) PASS")
            }
        }
    }
}
private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped { guard let self else { throw Failure(message) }; return self }
}
