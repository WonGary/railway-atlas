#if os(macOS)
import AppKit
import Foundation
import MapKit
import RailwayCore
import ScreenCaptureKit
import SwiftUI
import WebKit

/// Explicit QA mode with an isolated cache. It never runs in a normal launch.
@MainActor
enum OnlineUIValidation {
    private static var started = false

    static func runIfRequested(store: RailwayMapStore, assistant: AssistantStore) async {
        let arguments = CommandLine.arguments
        guard !started, let index = arguments.firstIndex(of: "--ui-smoke"), arguments.count > index + 1 else { return }
        started = true
        // Keep the isolated stores available for interactive checks through the normal windows.
        if arguments.contains("--interactive-check") { return }
        let directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        var observations: [String] = []
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if arguments.contains("--corridor-check") {
                try await checkCorridors(store, directory: directory)
                NSApp.terminate(nil);return
            }
            if arguments.contains("--international-journey-check") {
                try await checkInternational(store,directory:directory)
                NSApp.terminate(nil);return
            }
            if arguments.contains("--major-board-check") {
                var notes=[String]()
                let tests=[("柏林","de:8011160"),("KGX","gb:KGX"),("巴黎里昂站","fr:StopArea:OCE87686006"),
                    ("阿姆斯特丹中央站","nl:stoparea:18188"),("东京","jr:1039"),("京都","tokaido:13"),("NYP","us:NYP")]
                let w=NSWindow(contentRect:NSRect(x:25,y:52,width:444,height:752),styleMask:[.titled],backing:.buffered,defer:false)
                w.isReleasedWhenClosed=false
                defer{w.orderOut(nil)}
                for (text,code) in tests {
                    store.searchText=text
                    guard let item=store.results.first(where:{$0.tags["atlas:providerID"]==code}) else{throw DataError.invalid("没有找到 "+text)}
                    let secondary=code=="tokaido:13"
                    if code=="us:NYP"{try await MajorReader.shared.installAmtrak()}
                    var last:MajorBoard?
                    try await MajorReader.shared.read(item:item,online:true,offset:0,link:nil,secondary:secondary){value,_ in last=value}
                    guard let last else{throw DataError.invalid("未读到 "+text)}
                    let detail=last.notes.joined(separator:" · ")
                    notes.append("\(code) \(item.name) entries=\(last.departures.count) options=\(last.options.count) "+detail)
                    if code=="us:NYP",let row=last.departures.first(where:{$0.shape != nil}),let id=row.shape{
                        let pts=try await MajorReader.shared.shape(id)
                        store.focusScheduledPath(row.service,points:pts)
                        guard store.lineFocus?.paths.first?.count==pts.count else{throw DataError.invalid("计划线显示失配")}
                        notes.append("Amtrak: "+row.service+" shape="+id+" points="+String(pts.count))
                    }
                    let pane=MajorPanel(item:item,online:true,refresh:0,search:"",services:[],secondary:secondary).environmentObject(store)
                    w.contentView=NSHostingView(rootView:ScrollView{pane.padding(16)}.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.windowBackgroundColor)))
                    w.orderFront(nil)
                    try await Task.sleep(for:.milliseconds(1100))
                    _=try await capture("major-"+code.components(separatedBy:":")[0],directory:directory,window:w)
                    try notes.joined(separator:"\n").write(to:directory.appendingPathComponent("major.txt"),atomically:true,encoding:.utf8)
                }
                NSApp.terminate(nil);return
            }
            if arguments.contains("--station-operations-check") {
                let sample=RailStation(id:"node/2459919675",name:"Berlin Hauptbahnhof (tief)",
                    coordinate:Coordinate(52.5246361,13.3698609),tags:["railway":"station","operator":"DB InfraGO AG"])
                store.searchText="Berlin Hauptbahnhof (tief)"
                guard let pin=store.results.first(where:{$0.osmReference==sample.id}) else {throw DataError.invalid("全球站表未找到柏林")}
                store.searchText="Zürich Hauptbahnhof"
                guard store.results.contains(where:{$0.osmReference=="node/1236383343"}) else {throw DataError.invalid("全球站表未找到苏黎世")}
                store.searchText=""
                let test=StationOperationsPanel(item:pin).environmentObject(store)
                let view=NSHostingView(rootView:ScrollView {test.padding(16)})
                let window=NSWindow(contentRect:NSRect(x:22,y:55,width:405,height:680),styleMask:[.titled],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false
                window.contentView=view
                window.orderFront(nil)
                defer {window.orderOut(nil)}
                try await Task.sleep(for:.milliseconds(400))
                var checked=[String]()
                for (name,y,x,id,live) in [
                    ("新宿",35.688433,139.698418,"",false),("恵那",35.455222,137.408518,"",false),
                    (sample.name,sample.coordinate.latitude,sample.coordinate.longitude,sample.id,true)] {
                    var snapshot:StationOperationResult?
                    try await StationOperationReader.shared.read(name:name,lat:y,lon:x,id:id,tags:[:],online:live) {result in snapshot=result}
                    guard let board=snapshot, live ? board.routes.contains(where:{$0.agency=="FlixTrain"}) : !board.departures.isEmpty else{
                        throw DataError.invalid("本站运营资料未通过 · "+name)
                    }
                    checked.append("\(name) routes=\(board.routes.count) departures=\(board.departures.count)")
                }
                try await Task.sleep(for:.milliseconds(900))
                _=try await capture("station-operations",directory:directory,window:window)
                try checked.joined(separator:"\n").write(to:directory.appendingPathComponent("station-operations.txt"),atomically:true,encoding:.utf8)
                NSApp.terminate(nil);return
            }
            if arguments.contains("--rail-speed-check") {
                try await RailwaySpeedValidation.run(directory)
                NSApp.terminate(nil); return
            }
            if arguments.contains("--crtransfer-sync-check") || arguments.contains("--crtransfer-reopen-check") {
                let sync = arguments.contains("--crtransfer-sync-check")
                let probe = directory.appendingPathComponent(sync ? "cr-sync.json" : "cr-reopen.json")
                do {
                    store.mapMode = .offline
                    let model = store.journeyWorkspace, library = model.library
                    guard let root = Bundle.main.resourceURL,
                          let edition = library.crtransfer.editions.first(where: { $0.day == "2026-04-03" }),
                          !FileManager.default.fileExists(atPath: probe.path) else {
                        throw DataError.invalid("未找到包内版次或已有同名回执")
                    }
                    let q = try DatedTrainQuery(train: "4070", day: edition.day)
                    if sync {
                        guard try await library.crtransfer.references(q).isEmpty else { throw DataError.invalid("首次同步需要空的测试资料目录") }
                        library.updateURL = edition.url.absoluteString
                        await library.synchronize()
                    }
                    let result = try await PassportTimetableSearch.run(q, resources: root, paths: .shared, archived: library.archived,
                        current: library.lulu, saved: library.archive?.timetables ?? [], history: model.historicalPassengerRoutes, crtransfer: library.crtransfer)
                    let hits = result.hits.filter { $0.kind == .reference && $0.table.id.hasPrefix("cr-file:") }
                    guard hits.count == 1, let table = hits.first?.table, table.serviceDate == edition.day,
                          table.stops.map(\.station) == ["牡丹江","宁安","东京城"], table.stops.map(\.departure) == [895,943,nil],
                          table.stops.map(\.arrival) == [nil,941,978],
                          try await library.crtransfer.references(DatedTrainQuery(train:"4070",day:"2026-04-18")).isEmpty else {
                        throw DataError.invalid(library.message ?? "历史查询未得到预期的三站或超期结果未排除")
                    }
                    let receipt: [String: Any] = ["passed":true,"syncRequested":sync,"pid":ProcessInfo.processInfo.processIdentifier,
                        "bundle":Bundle.main.bundleURL.path,"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") ?? "",
                        "edition":edition.day,"sha256":edition.sha256,"referenceOnly":true,"stops":table.stops.map(\.station)]
                    try JSONSerialization.data(withJSONObject:receipt, options:.sortedKeys).write(to:probe,options:.withoutOverwriting)
                } catch {
                    let receipt: [String: Any] = ["passed":false,"syncRequested":sync,"error":error.localizedDescription]
                    try JSONSerialization.data(withJSONObject:receipt).write(to:probe,options:.withoutOverwriting)
                }
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--paper-seat-check") {
                try PostcardDeliveryValidation.seatProof(in:directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--type-specimen-check") {
                try PostcardDeliveryValidation.specimenProof(in:directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--ticket-vault-proof") {
                do { try PostcardDeliveryValidation.checkVaultLaunch(arguments,in:directory) }
                catch { try Data(error.localizedDescription.utf8).write(to:directory.appendingPathComponent("vault-failure.txt")) }
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--dated-train-lookup-check") {
                store.mapMode = .offline
                try await DatedTrainLookupValidation.run(model: store.journeyWorkspace, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--passport-loop-check") {
                store.mapMode = .offline
                try await DatedTrainLookupValidation.repeatedCalls(model:store.journeyWorkspace,directory:directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--passport-copy-audit") {
                store.mapMode = .offline
                await PassportCopyAcceptance.run(store.journeyWorkspace, at: directory)
                NSApp.terminate(nil)
                return
            }
            NSApp.appearance = NSAppearance(named: .aqua)
            try await Task.sleep(for: .seconds(1))
            let window = NSApp.windows.first { $0.contentView != nil && $0.isVisible }
            window?.setContentSize(NSSize(width: 1240, height: 820))
            window?.center()
            window?.title = "铁道漫游 · 本地验证"
            if arguments.contains("--full-ride-check"),let window,let root=window.contentView {
                let local=arguments.contains("--local-board")
                let midnight=arguments.contains("--xian"),boardHere=arguments.contains("--board-here")
                let station=midnight ? "西安":arguments.contains("--west") ? "成都西":"成都龙泉驿"
                let player=store.journeyPlayer
                func record(_ s:String) {
                    let f=directory.appendingPathComponent("click.log")
                    try? (( (try? String(contentsOf:f,encoding:.utf8)) ?? "")+s+"\n").write(to:f,atomically:true,encoding:.utf8)
                }
                func board(_ view:NSView)->WKWebView?{
                    if let w=view as? WKWebView,w.url?.lastPathComponent=="native.html"{return w}
                    return view.subviews.lazy.compactMap{board($0)}.first
                }
                guard let pin=NationalDirectoryPins.byName[station] else{throw DataError.invalid("无车站")}
                store.panelVisible=false
                store.select(RailwayMapStore.item(pin))
                guard let selectionID=store.selection?.id else{throw DataError.invalid("无选中项")}
                try await Task.sleep(for:.milliseconds(600))
                try await toggleStationDirectory(for:selectionID,in:root)
                for _ in 0..<80 where board(root)==nil{try await Task.sleep(for:.milliseconds(100))}
                guard let web=board(root) else{throw DataError.invalid("无站卡")}
                for _ in 0..<80 {
                    if (try? await web.evaluateJavaScript("!!document.querySelector('input[type=date]')") as? Bool)==true{break}
                    try await Task.sleep(for:.milliseconds(100))
                }
                if local {
                    let file=directory.appendingPathComponent("experiences/TimetableLibrary/lulutong.json")
                    let archive=try String(contentsOf:file,encoding:.utf8)
                    _=try await web.callAsyncJavaScript("nativeStation(name, archive)",arguments:["name":station,"archive":archive],in:nil,contentWorld:.page)
                }
                let info=try await web.callAsyncJavaScript("""
                if(testMismatch)atlasRailDirectory.trains.find(r=>r[0]==="V546")[3]="760000V54699";
                const wait=ms=>new Promise(ok=>setTimeout(ok,ms));
                const d=document.querySelector("input[type=date]");
                d.value=day;d.dispatchEvent(new Event("change"));
                const box=document.querySelector("[data-directory-group=trains]");
                if(!box.open)box.querySelector("summary").click();
                await wait(250);
                const q=box.querySelector("input[type=search]");q.value="V546";q.dispatchEvent(new Event("input"));
                const rows=[...box.querySelectorAll('summary')].filter(s=>s.textContent.startsWith('V546'));
                const row=rows.find(s=>s.parentNode.dataset.origin==="2026-12-20")||rows[0];
                if(!row)throw Error('V546 missing');
                row.click();await wait(300);
                const btn=[...row.parentNode.querySelectorAll('button')].find(b=>b.textContent===title);
                if(!btn)throw Error('no ride action');
                btn.scrollIntoView({block:'center'});await wait(200);
                const rect=btn.getBoundingClientRect();
                const result=[document.querySelector("select").value,row.innerText,btn.disabled,rect.x,rect.y,rect.width,rect.height,document.elementFromPoint(rect.x+4,rect.y+4)?.tagName];
                window.testClicks=[];
                for (const t of ["mousedown","mouseup","click"])document.addEventListener(t,e=>testClicks.push([t,e.clientX,e.clientY,e.target.tagName,e.target.textContent.slice(0,14)]),true);
                if(!physical)btn.click();
                return JSON.stringify(result);
                """,arguments:["testMismatch":arguments.contains("--bad-trip"),"day":midnight ? "2026-12-21":"2026-12-20",
                     "title":boardHere ? "从本站上车":"看列车全程","physical":arguments.contains("--mouse")],in:nil,contentWorld:.page)
                record(String(describing:info))
                if arguments.contains("--mouse"),let text=info as? String,
                   let a=try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [Any],a.count==8,
                   let x=a[3] as? Double,let y=a[4] as? Double,let width=a[5] as? Double,let height=a[6] as? Double {
                    let target=NSPoint(x:x+width/2,y:web.isFlipped ? y+height/2 : web.bounds.height-y-height/2)
                    web.scrollToVisible(NSRect(origin:target,size:NSSize(width:1,height:1)))
                    try await Task.sleep(for:.milliseconds(250))
                    let point=web.convert(target,to:nil)
                    guard root.hitTest(point) is WKWebView else {throw DataError.invalid("站卡按钮未显示在可点击区域")}
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(web)
                    NSApp.activate()
                    try await Task.sleep(for:.milliseconds(350))
                    for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
                        guard let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                            windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseDown ? 1:0)
                        else {throw DataError.invalid("无法发送点击")}
                        NSApp.postEvent(e,atStart:false)
                        try await Task.sleep(for:.milliseconds(100))
                    }
                }
                for _ in 0..<(arguments.contains("--bad-trip") ? 25:150) where player.timetable==nil{try await Task.sleep(for:.milliseconds(100))}
                record("train=\(player.timetable?.train ?? "-") stops=\(player.timetable?.stops.count ?? 0) legs=\(store.experienceLines.filter{!$0.reference}.count) playing=\(player.playing)")
                let message=try? await web.evaluateJavaScript("document.querySelector('[data-ride-status]:not([hidden])')?.textContent ?? ''")
                record("status=\(String(describing:message))")
                let clicks=try? await web.evaluateJavaScript("JSON.stringify(testClicks)")
                record("events=\(String(describing:clicks))")
                if arguments.contains("--bad-trip") {
                    guard player.timetable==nil,let msg=message as? String,msg.contains("全国径路库没有这份排图") else{
                        throw DataError.invalid("不一致的车次标识未正确提示")
                    }
                    record("PASS");NSApp.terminate(nil);return
                }
                guard let tt=player.timetable else{throw DataError.invalid("点击后没有时刻表")}
                record("first=\(tt.stops.first?.station ?? "-") date=\(tt.serviceDate) departure=\(tt.start) last=\(tt.stops.last?.station ?? "-") arrival=\(tt.end)")
                let count=boardHere ? (midnight ? 28:43) : 44
                guard tt.stops.count==count,store.experienceLines.filter({!$0.reference}).count==count-1,
                      tt.stops.first?.station==(boardHere ? station:"成都龙泉驿"),tt.stops.last?.station=="佳木斯",player.playing,
                      tt.start==(boardHere ? (midnight ? 5:478):361),tt.serviceDate==(boardHere && midnight ? "2026-12-21":"2026-12-20") else{
                    throw DataError.invalid("播放区间或跨日日期不符合预期")
                }
                guard tt.end==(boardHere && midnight ? 2486:3926),
                      tt.train==(local ? "V546/V547":"V546") else{throw DataError.invalid("末站时刻或车次错误")}
                if !boardHere {
                    guard tt.stops[16].station=="西安",tt.stops[16].arrival==1403,tt.stops[16].departure==1445 else{
                        throw DataError.invalid("西安跨日时刻错误")
                    }
                }
                record("PASS")
                _=try? await capture("after",directory:directory,window:window)
                NSApp.terminate(nil);return
            }
            if arguments.contains("--update-center-check"),let window {
                guard let menu=NSApp.mainMenu?.items.first?.submenu else{throw DataError.invalid("未加载应用菜单")}
                menu.update()
                let titles=menu.items.map(\.title)
                try titles.joined(separator:"\n").write(to:directory.appendingPathComponent("menu.txt"),atomically:true,encoding:.utf8)
                guard let i=titles.firstIndex(of:"检查更新…"),menu.items[i].isEnabled else{throw DataError.invalid("菜单缺少检查更新")}
                menu.performActionForItem(at:i)
                for _ in 0..<100 where window.attachedSheet==nil {try await Task.sleep(for:.milliseconds(100))}
                guard store.updateSettingsRequest != nil,window.attachedSheet != nil else{throw DataError.invalid("检查更新未打开设置页")}
                let updater=DesktopUpdateState.shared
                for _ in 0..<500 where updater.busy {try await Task.sleep(for:.milliseconds(100))}
                if arguments.contains("--check-live-rail"){
                    store.syncOfflineRail(apply:false)
                    for _ in 0..<450 where store.cnDownloading {try await Task.sleep(for:.milliseconds(100))}
                }
                try await Task.sleep(for:.milliseconds(500))
                _=try await capture("updates",directory:directory,window:window)
                let result=[Bundle.main.bundleURL.path,updater.version,updater.notice,store.cnPackStatus]
                try result.joined(separator:"\n").write(to:directory.appendingPathComponent("result.txt"),atomically:true,encoding:.utf8)
                store.showSettings=false
                NSApp.terminate(nil);return
            }
            if arguments.contains("--section-card-check"), let window {
                try await DomesticLineWindowValidation.checkSectionCard(store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if let i=arguments.firstIndex(of:"--cnrail-offline-check"),arguments.indices.contains(i+1) {
                do {try await ChinaRailPackAcceptance.run(store,window:window,directory:directory,web:URL(fileURLWithPath:arguments[i+1]))}
                catch {try? Data(String(describing:error).utf8).write(to:directory.appendingPathComponent("cnrail-error.txt"))}
                NSApp.terminate(nil);return
            }
            if arguments.contains("--domestic-line-window-check") {
                try await DomesticLineWindowValidation.run(store,window:window,directory:directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--entry-window-check") {
                try await checkDirectoryEntry(store,window,directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--journey-guide-check") {
                try await RideGuideValidation.run(store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--check-v604") {
                let model=store.journeyWorkspace
                await model.load()
                let start=ProcessInfo.processInfo.systemUptime
                guard let table=try await NationalJourneyPaths.shared.timetable(train:"V604",date:"2026-11-26") else {
                    throw DataError.invalid("缺少 V604 排图")
                }
                let route=try await model.prepareRoute(table,allowNetwork:false)
                try store.journeyPlayer.start(table,route:route)
                store.journeyPlayer.pause()
                guard table.stops.count==22, route.legs.count==21, store.experienceLines.count==21,
                      store.experienceMarker != nil else {throw DataError.invalid("V604 主地图轨迹不完整")}
                window?.contentView?.layoutSubtreeIfNeeded()
                window?.displayIfNeeded()
                let mapMs=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                let cardStart=ProcessInfo.processInfo.systemUptime
                var card=table.draftJourney
                card.from="涞源"; card.to="北京西"; card.updateBoardingTime()
                guard let section=try await NationalJourneyPaths.shared.journey(table,from:card.from,to:card.to),
                      section.stations == [card.from,card.to], section.legs.count==1 else {
                    throw DataError.invalid("V604 明信片乘车区间有误")
                }
                let image=ImageRenderer(content:TicketPostcardArt(style:.map,journey:card,caption:"",legs:section.legs,stations:section.stations))
                image.scale=2
                guard let cg=image.cgImage, let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else {
                    throw DataError.invalid("V604 明信片导出失败")
                }
                try png.write(to:directory.appendingPathComponent("V604-card.png"))
                let receipt=["stops":table.stops.count,"legs":route.legs.count,"mapMs":mapMs,
                             "postcardMs":Int((ProcessInfo.processInfo.systemUptime-cardStart)*1000),"pngBytes":png.count]
                try JSONEncoder().encode(receipt).write(to:directory.appendingPathComponent("V604.json"))
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--metro-direction-check") {
                try await checkMetroDirection(store, window: window, directory: directory)
                if arguments.contains("--live-city-check"),
                   let spec=MetroCitySpec.directory.first(where:{ $0.name=="维也纳" && $0.data==nil }) {
                    let center=spec.area.center
                    store.changeMode(.apple)
                    store.goTo(AtlasPlace(name:spec.name,coordinate:center,span:0.08))
                    func findMap(_ view:NSView)->MKMapView? {
                        if let map=view as? MKMapView { return map }
                        return view.subviews.lazy.compactMap(findMap).first
                    }
                    for tick in 0..<1000 {
                        if store.directionCity?.id==spec.id {break}
                        if tick<30,tick.isMultiple(of:5),let map=window?.contentView.flatMap(findMap),
                           abs(map.region.center.longitude-center.longitude)>0.15 {
                            map.setRegion(MKCoordinateRegion(center:center.location,span:.init(latitudeDelta:0.08,longitudeDelta:0.12)),animated:false)
                        }
                        try await Task.sleep(for:.milliseconds(150))
                    }
                    guard let city=store.directionCity,city.id==spec.id,
                          let route=city.routes.first(where:{$0.stops.count>=5 && !$0.parts.isEmpty}) else {
                        throw DataError.invalid("维也纳视野自动加载失败 \(store.directionStatus)")
                    }
                    let offline=try await MetroCityReader().load(spec,online:false,refresh:false)
                    guard offline.routes.count==city.routes.count else {throw DataError.invalid("离线站序缺失")}
                    store.showMetroDirection(.init(city:city.name,date:city.sourceDate,direction:route),fit:true)
                    _ = try await capture("vienna-live",directory:directory,window:window)
                    try Data("\(city.name) \(city.sourceDate) · \(city.routes.count) 个方向 · \(route.name) \(route.stops.count) 站 · 已从独立读取器离线回读\n".utf8)
                        .write(to:directory.appendingPathComponent("live-city.txt"))
                }
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--line-focus-check") {
                try await checkFocusAndCards(store, window:window, directory:directory)
                NSApp.terminate(nil)
                return
            }
            if let flag = arguments.firstIndex(of:"--journey-frame-benchmark"), arguments.indices.contains(flag+1) {
                try await benchmarkJourneyFrames(store, window:window, directory:directory, libraryFile:arguments[flag+1])
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--station-directory-check") {
                try await checkStationDirectory(store, assistant: assistant, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--station-layout-check") {
                try await checkStationLayouts(store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--world-stations-check") {
                try await checkWorldStationTiles(RailwayMapStore(), directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--scale-check") {
                try await ViewportValidation.scaleCheck(store: store, directory: directory, window: window)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--urban-lifecycle-check") {
                try await ViewportValidation.urbanLifecycleCheck(store: store, directory: directory, window: window)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--follow-check") {
                try await AssistantSubmissionValidation.run(map:store,directory:directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains(ExperienceValidation.flag) {
                try await ExperienceValidation.run(directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains(NationalMetroUIValidation.flag) {
                try await NationalMetroUIValidation.run(store: store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains(InterchangeUIValidation.flag) {
                try await InterchangeUIValidation.run(store: store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains(AssistantUIValidation.flag) {
                try await AssistantUIValidation.run(store: store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--assistant-personalization-check") {
                try await AssistantPersonalizationValidation.run(map: store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains(PanelLayoutValidation.flag) {
                try await PanelLayoutValidation.run(store: store, assistant: assistant, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--v020-discovery-check") {
                try await SeriesUIValidation.discovery(store: store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--v020-check") {
                try await SeriesUIValidation.run(store: store, assistant: assistant, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--panels-check") {
                try await PanelUIValidation.run(store: store, assistant: assistant, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--render-performance") {
                try await RenderPerformanceValidation.run(store: store, directory: directory)
                if arguments.contains("--expect-render-optimized") {
                    try await RenderPipelineValidation.run(store: store, directory: directory)
                }
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--beijing-check") {
                try await MetroCoverageValidation.run(store: store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if let index = arguments.firstIndex(of: "--hongkong-check"), arguments.count > index + 1 {
                try await BorderUIValidation.inspectMacao(data: URL(fileURLWithPath: arguments[index + 1]), directory: directory,
                                                        hongKong: true, satellite: arguments.contains("--satellite-probe"))
                NSApp.terminate(nil)
                return
            }
            if let index = arguments.firstIndex(of: "--manzhouli-check"), arguments.count > index + 1 {
                try await BorderUIValidation.inspectManzhouli(data: URL(fileURLWithPath: arguments[index + 1]), directory: directory)
                NSApp.terminate(nil)
                return
            }
            if let index = arguments.firstIndex(of: "--macao-check"), arguments.count > index + 1 {
                try await BorderUIValidation.inspectMacao(data: URL(fileURLWithPath: arguments[index + 1]), directory: directory,
                                                        satellite: arguments.contains("--satellite-probe"))
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--interface-check") {
                try await InterfaceValidation.run(directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--viewport-check") {
                try await ViewportValidation.run(store: store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--sizing-check") {
                try await InterfaceScreens.checkSizing(store:store,directory:directory,window:window)
                NSApp.terminate(nil);return
            }
            if arguments.contains(InterfaceScreens.flag) {
                try await InterfaceScreens.run(store: store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--settings-check") {
                try await SettingsValidation.run(store: store, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--loading-check") {
                let notes = try await MetroLoadingValidation.run()
                try Data(notes.utf8).write(to: directory.appendingPathComponent("loading-qa.txt"))
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--retina-check") {
                try await RetinaUIValidation.run(store: store, window: window, directory: directory)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--border-check") {
                let notes = try await BorderUIValidation.run(repository: store.tileRepository, directory: directory)
                try Data(notes.joined(separator: "\n").utf8).write(to: directory.appendingPathComponent("border-ui.txt"))
                print(notes.joined(separator: "\n"))
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--v013-check") {
                try await renderingRevisionCheck(store, directory: directory, window: window)
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--metro-check") {
                store.changeMode(.cached)
                store.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.57, longitude: 127.01),
                                                   span: MKCoordinateSpan(latitudeDelta: 0.18, longitudeDelta: 0.24))
                store.cameraRevision += 1
                store.refreshViewport()
                try await settle(store, seconds: 30)
                try await waitAssembly(store)
                store.selectedTab = 1
                guard store.urbanRoutes.filter({ $0.color != nil }).count >= 10 else {
                    throw DataError.invalid("Seoul actual cached coloured routes missing")
                }
                try await capture("seoul-cache-colours", directory: directory, window: window)
                let rows = store.urbanRoutes.map { "\($0.visibilityKey): \($0.color?.hex ?? "unknown") · \($0.name)" }
                let note = "Seoul real cache, no network needed: \(store.urbanRoutes.count) line identities, \(store.onlineStations.count) independent station objects.\n" + rows.joined(separator: "\n")
                try Data(note.utf8).write(to: directory.appendingPathComponent("metro-qa.txt"))
                NSApp.terminate(nil)
                return
            }
            if arguments.contains("--revision-check") {
                try await revisionCheck(store, directory: directory, window: window)
                NSApp.terminate(nil)
                return
            }
            store.fitDataset()
            try await settle(store, seconds: 150)
            try await capture("01-national-online", directory: directory, window: window)
            guard store.onlineLines.count > 1000 else { throw DataError.invalid("Nationwide map did not load: \(store.onlineStatus)") }
            observations.append("National view: \(store.onlineLines.count) fragments; \(store.tilesReady)/\(store.tilesExpected) tiles; \(store.failedTiles) failures.")

            for name in ["北京", "广州"] {
                store.goTo(AtlasPlace.presets.first { $0.name == name }!)
                if store.mapMode != .apple { store.changeMode(.apple) }
                try await settle(store, seconds: 150)
                try await capture(name == "北京" ? "02-beijing-online" : "03-guangzhou-online", directory: directory, window: window)
                guard store.onlineLines.contains(where: { $0.category == .urban }) else {
                    throw DataError.invalid("\(name) urban tracks did not load")
                }
                guard store.urbanRoutes.count >= 2 else {
                    throw DataError.invalid("\(name) route colours did not load; a grey metro map is not a colour-test pass")
                }
                observations.append("\(name): \(store.onlineLines.count) fragments, \(store.onlineStations.count) stations, \(store.urbanRoutes.count) coloured routes; \(store.tilesReady)/\(store.tilesExpected) tiles.")
                store.selectedTab = 1
                store.changeMode(.cached)
                try await settle(store, seconds: 10)
                try await capture(name == "北京" ? "02b-beijing-cached-colours" : "03b-guangzhou-cached-colours",
                                  directory: directory, window: window)
                guard store.renderGroups.contains(where: { !$0.appearance.colors.isEmpty }) else {
                    throw DataError.invalid("Cached metro colours were lost")
                }
            }
            store.selectedTab = 1
            store.networks = [.metro]
            store.showsStations = false
            store.showsLabels = false
            guard !store.visibleLines.isEmpty, store.visibleLines.allSatisfy({ RailNetwork.classify($0.tags) == .metro }),
                  store.visibleStations.isEmpty else { throw DataError.invalid("Network/station filters failed") }
            try await Task.sleep(for: .seconds(1))
            try await capture("04-metro-filter", directory: directory, window: window)
            observations.append("Metro-only filter excludes railways and station markers.")
            store.showsMetroColors = false
            guard store.renderGroups.allSatisfy({ $0.appearance.colors.isEmpty }) else {
                throw DataError.invalid("Metro colour toggle failed")
            }
            store.showsMetroColors = true
            guard store.renderGroups.contains(where: { !$0.appearance.colors.isEmpty }) else {
                throw DataError.invalid("Metro colours were not restored")
            }
            observations.append("Beijing/Guangzhou coloured metro geometry survives cache reload and colour toggle.")

            store.networks = Set(RailNetwork.allCases)
            store.showsStations = true
            store.showsLabels = true
            store.selectedTab = 2
            store.changeMode(.cached)
            try await settle(store, seconds: 10)
            guard !store.onlineLines.isEmpty, !store.onlineLoading else { throw DataError.invalid("Offline cache reload failed") }
            try await capture("05-cached-offline", directory: directory, window: window)
            observations.append("Cached mode reloaded \(store.onlineLines.count) fragments.")
            NSApp.appearance = NSAppearance(named: .darkAqua)
            try await Task.sleep(for: .milliseconds(500))
            try await capture("06-dark-cache", directory: directory, window: window)

            let database = directory.appendingPathComponent("Nationwide-and-cities.railcache")
            try await store.tileRepository.exportCache(to: database)
            let report = "UI smoke passed (network completeness recorded below):\n" + observations.joined(separator: "\n")
                + "\nScreenshots still require visual inspection. The cache covers these views and zooms, not every level of China.\n"
            try Data(report.utf8).write(to: directory.appendingPathComponent("ui-smoke.txt"), options: .atomic)
            print(report)
            NSApp.terminate(nil)
        } catch {
            let report = "UI smoke FAILED: \(error.localizedDescription)\n" + observations.joined(separator: "\n")
                + "\n" + store.sourceStates.map { "\($0.name): \($0.status)" }.joined(separator: "\n")
                + "\n" + (store.onlineError ?? "")
            try? Data(report.utf8).write(to: directory.appendingPathComponent("ui-smoke.txt"), options: .atomic)
            print(report)
            exit(1)
        }
    }

    private static func checkCorridors(_ store: RailwayMapStore, directory: URL) async throws {
        var lines = [String]()
        let samples: [(String,String,String,String,Int,Int,Int)] = [
            ("阿拉木图","ALM","001Х","2026-12-26",9,1125,2218),
            ("阿拉木图","ALM","001Х","2026-12-31",9,1125,2218),
            ("Shymkent","SYM","001Х","2027-01-01",4,390,778),
            ("Orenburg","ORE","317Щ","2027-01-04",18,1084,2768),
            ("Dushanbe","DUS","329Щ","2027-01-02",12,785,3480),
            ("Shymkent","SYM","001Х","2026-12-27",4,390,778),
            ("Ташкент","TAS","001Ь","2026-12-27",8,881,2005),
            ("阿斯塔纳","NUR","004Т","2026-12-26",4,787,1970),
            ("Bishkek","BIS","317Щ","2026-12-26",43,1272,5828),
            ("Orenburg","ORE","317Щ","2026-12-28",18,1084,2768),
            ("Dushanbe","DUS","329Щ","2026-12-26",12,785,3480),
            ("明斯克","MIN","722Б","2026-12-26",5,376,795),
            ("Москва","MBE","717М","2026-12-26",5,378,818),
            ("圣彼得堡","SPB","755А","2026-12-26",5,400,651),
            ("撒马尔罕","SMK","762Ж","2026-12-27",3,513,610)
        ]
        for (name,key,train,day,count,start,end) in samples {
            store.searchText=name
            guard let selection=store.results.first(where:{$0.tags["atlas:providerID"]=="sample:"+key}),
                  let board=CorridorIndex.board(selection),board.station==key,
                  let row=board.rows.first(where:{$0.train==train && $0.date==day && !$0.terminal}) else {
                throw DataError.invalid("没有找出 \(key) \(train) 的上车记录")
            }
            let (table,route) = try await CorridorPlayer.shared.section(row,end:row.calls.count-1)
            guard table.train==train,table.serviceDate==day,table.start==start,table.end==end,
                  table.stops.count==count,route.legs.count==count-1 else {
                throw DataError.invalid("上车后时刻或站数与参考不符 \(key) \(train)")
            }
            try store.journeyPlayer.start(table,route:route)
            let wasPlaying=store.journeyPlayer.playing
            store.journeyPlayer.pause()
            let a=store.experienceMarker
            store.journeyPlayer.seek(Double(start+end)*30)
            guard wasPlaying, !store.journeyPlayer.playing,let a,let b=store.experienceMarker,a != b,
                  store.experienceLines.count==count-1 else {throw DataError.invalid("地图进度未更新 \(train)")}
            lines.append("PASS \(key) \(day) \(train) calls=\(count) \(start)..\(end) \(table.timeZone) start/pause/seek/marker")
            store.journeyPlayer.stop()
        }
        let pin=CorridorIndex.pins.first(where:{$0.code=="ALM"})!
        guard let b=CorridorIndex.board(pin.selection()),let r=b.rows.first(where:{$0.train=="001Х" && $0.date=="2026-12-26"}) else{throw DataError.invalid("缺少选段样例")}
        let (short,track)=try await CorridorPlayer.shared.section(r,end:5)
        guard track.legs.count==5,short.end==1818,short.stops.last?.station=="奇姆肯特" else{throw DataError.invalid("途中下车失败")}
        lines.append("PASS 001Х ALM to SYM only, five intervals")
        guard CorridorIndex.find("舒").contains(where:{$0.tags["atlas:providerID"]=="sample:SHU"}),
              let site=CorridorIndex.pins.first(where:{$0.code=="ATY"}) else{
            throw DataError.invalid("单字站名或阿特劳缺失")
        }
        let click=RailwaySelection(id:site.osm,name:site.name,subtitle:"OSM",
                                   tags:["railway":"station"],coordinate:site.selection().coordinate)
        guard CorridorIndex.board(click)?.rows.allSatisfy(\.terminal)==true else{
            throw DataError.invalid("阿特劳区间止点被误作上车站")
        }
        lines.append("PASS single-character station and OSM terminal selection")
        store.mapMode = .cached
        store.showsStations = true
        store.networks.insert(.railway)
        var onMap=0
        for pin in CorridorIndex.pins {
            let item=pin.selection()
            store.region=MKCoordinateRegion(center:item.coordinate.location,
              span:MKCoordinateSpan(latitudeDelta:0.018,longitudeDelta:0.024))
            store.rebuildVisible()
            guard let visible=store.visibleStations.first(where:{$0.tags["atlas:osm"]==pin.osm || $0.id==pin.osm}),
                  CorridorIndex.board(RailwayMapStore.item(visible))?.station==pin.code else{
                throw DataError.invalid("离线视野没有可查询的站点 "+pin.code)
            }
            onMap+=1
        }
        guard onMap==107 else{throw DataError.invalid("国际列车索引不完整")}
        store.showsStations=false
        guard !store.visibleStations.contains(where:{$0.id.hasPrefix("service/sample:")}) else{
            throw DataError.invalid("关闭车站图层后仍显示车站")
        }
        store.showsStations=true
        lines.append("PASS \(onMap) station annotations and station boards with cached map, hidden layer respected")
        if CommandLine.arguments.contains("--corridor-live") || CommandLine.arguments.contains("--corridor-reopen") {
            if CommandLine.arguments.contains("--corridor-live"){
                let value=try await CorridorPlayer.shared.fetch(train:"001Х",station:"SYM",date:"2027-01-06")
                guard try CorridorIndex.add(value,train:"001Х",station:"SYM",date:"2027-01-06") else {
                    throw DataError.invalid("已核对计划，但缓存写入失败")
                }
            }
            guard let p=CorridorIndex.pins.first(where:{$0.code=="SYM"}),
                  let middle=CorridorIndex.board(p.selection())?.rows.first(where:{$0.train=="001Х" && $0.date=="2027-01-06"}),
                  let start=CorridorIndex.board(pin.selection())?.rows.first(where:{$0.train=="001Х" && $0.date=="2027-01-05"}),
                  start.id==middle.id,middle.when=="06:30",start.when=="18:45" else{
                throw DataError.invalid("补查的跨日计划未在两个车站同时显示")
            }
            let (dated,path)=try await CorridorPlayer.shared.section(middle,end:8)
            guard dated.serviceDate=="2027-01-06",dated.start==390,dated.end==778,path.legs.count==3 else{
                throw DataError.invalid("补查日期的途中上车和终点不符")
            }
            try store.journeyPlayer.start(dated,route:path)
            guard store.journeyPlayer.playing else{throw DataError.invalid("新日期未能播放")}
            store.journeyPlayer.stop()
            lines.append("PASS 001Х 2027-01-05 at ALM, 2027-01-06 at SYM via dated index, 06:30 to 12:58, three legs")
        }
        if CommandLine.arguments.contains("--corridor-views") {
            let win=NSWindow(contentRect:NSRect(x:65,y:80,width:392,height:644),
                             styleMask:[.titled],backing:.buffered,defer:false)
            win.isReleasedWhenClosed=false
            win.title="国际列车 · 本地试验"
            defer { win.orderOut(nil) }
            for (key,train,date) in [("ALM","001Х","2026-12-26"),("SYM","001Х","2026-12-27"),("BIS","317Щ","2026-12-26")] {
                guard let pin=CorridorIndex.pins.first(where:{$0.code==key}) else {
                    throw DataError.invalid("测试站点缺失")
                }
                let item=pin.selection(train:train,date:date)
                let pane=CorridorStationView(item:item).environmentObject(store)
                let view=NSHostingView(rootView:ScrollView{VStack(alignment:.leading,spacing:10){
                    Text(pin.name).font(.title2.weight(.semibold))
                    pane
                }.frame(maxWidth:.infinity,alignment:.leading).padding(18)})
                win.contentView=view
                win.orderFront(nil)
                try await Task.sleep(for:.milliseconds(750))
                view.layoutSubtreeIfNeeded()
                _=try await capture("station-"+key,directory:directory,window:win)
            }
        }
        try (lines.joined(separator:"\n")+"\n").write(to:directory.appendingPathComponent("corridors.txt"),atomically:true,encoding:.utf8)
    }

    /// Exercise the released station reader and map player using an OSM fixture
    /// supplied by the QA caller. Nothing is read from the user's library.
    private static func checkInternational(_ store:RailwayMapStore, directory:URL) async throws {
        var report=[String]()
        let date="2026-12-24"
        let instant=Date(timeIntervalSince1970:1798124400)
        let profileURL=directory.appendingPathComponent("osm-route-c13-22786191.geojson")
        let profile=try RailRouteProfile.decode(Data(contentsOf:profileURL),relationID:"relation/22786191")
        func play(_ table:RailTimetable,_ route:RailTrackJourney) throws {
            try route.validate(for:table)
            try store.journeyPlayer.start(table,route:route)
            guard store.journeyPlayer.playing else{throw DataError.invalid("列车未开始播放")}
            store.journeyPlayer.pause()
            let start=store.experienceMarker
            store.journeyPlayer.seek(Double(table.start+table.end)*30)
            guard let first=start,let marker=store.experienceMarker,first != marker,
                  store.experienceLines.count==route.legs.count,!store.journeyPlayer.playing else{
                throw DataError.invalid("播放进度与地图轨迹不符")
            }
            report.append("PASS \(table.train) \(table.serviceDate) \(table.stops.count) stops, \(route.legs.count) legs, start/pause/seek/map marker")
            store.journeyPlayer.stop()
        }
        for (query,provider,no) in [("Beaulieu-sur-Mer","fr:StopArea:OCE87756379","86075"),("阿姆斯特丹中央站","nl:stoparea:18188","8121")] {
            store.searchText=query
            guard let pin=store.results.first(where:{$0.tags["atlas:providerID"]==provider}) else{
                throw DataError.invalid("站码未找到 \(provider)")
            }
            var output:MajorBoard?
            try await MajorReader.shared.read(item:pin,online:false,offset:0,link:nil,sampleTime:instant){value,_ in output=value}
            guard let row=output?.departures.first(where:{$0.no==no}),
                  let trip=row.id,let day=row.day,let stop=row.stop,day=="20261224" else{
                throw DataError.invalid("站牌未返回 \(no)")
            }
            let full=try await MajorReader.shared.timetable(provider:String(provider.prefix(2)),trip:trip,day:day,boardingStop:stop,stopIndex:row.index)
            guard let range=full.selectedSection else{throw DataError.invalid("站序缺失")}
            let table=try full.passengerSection(indices:range)
            try table.validate()
            guard table.train==no,table.serviceDate==date,table.hasCompleteDwellTimes else{
                throw DataError.invalid("日期、车次或到发时刻不符")
            }
            if no=="86075" {
                guard full.stops.count==23,table.stops.count==7,table.start==1265,table.end==1297,
                      table.stops.first?.station=="Beaulieu-sur-Mer",table.stops.last?.station=="Menton",
                      let hit=try await MajorReader.shared.route(table,profile:profile) else{
                    throw DataError.invalid("C13 连续区间未匹配")
                }
                try play(table,hit.route)
                if CommandLine.arguments.contains("--verify-live-members") {
                    let route=RailRoute(id:"relation/22786191",name:"C13 · Menton",tags:["route":"train"])
                    let ordered=try await RailWayLookup.shared.journeyProfile(route)
                    guard let loaded=try await MajorReader.shared.route(table,profile:ordered) else{
                        throw DataError.invalid("C13 在线轨道成员不连续")
                    }
                    report.append("PASS live C13 \(ordered.parts.count) ordered members")
                    try play(table,loaded.route)
                }
            }else{
                guard table.start==395,table.end==418,table.stops.last?.station=="Hoofddorp" else{
                    throw DataError.invalid("8121 时刻失配")
                }
                report.append("PASS 8121 \(table.serviceDate) Amsterdam Centraal to Hoofddorp 06:35-06:58")
            }
        }
        await store.journeyWorkspace.load()
        for train in ["G1","G6580"] {
            guard let table=try await NationalJourneyPaths.shared.timetable(train:train,date:date) else{
                throw DataError.invalid("全国快照缺少 \(train)")
            }
            let route=try await store.journeyWorkspace.prepareRoute(table,allowNetwork:false)
            try play(table,route)
        }
        try report.joined(separator:"\n").write(to:directory.appendingPathComponent("international.txt"),atomically:true,encoding:.utf8)
    }


    private static func checkDirectoryEntry(_ store:RailwayMapStore,_ window:NSWindow?,_ dir:URL) async throws {
        struct Ref:Decodable {let title:String,station:String,names:[String],pins:[[Double]],edges:[[[Double]]] }
        let ref=try JSONDecoder().decode(Ref.self,from:Data(contentsOf:dir.appendingPathComponent("reference.json")))
        guard let window,let root=window.contentView,let i=ref.names.firstIndex(of:ref.station),
              ref.pins.count==ref.names.count,ref.pins.allSatisfy({$0.count==2}) else {throw DataError.invalid("无有效的窗口或对照站表")}
        func child<T:NSView>(_ v:NSView,_ t:T.Type)->T? {(v as? T) ?? v.subviews.lazy.compactMap{child($0,t)}.first}
        var rec:[String:Any]=["title":ref.title,"station":ref.station,"pid":ProcessInfo.processInfo.processIdentifier]
        func save(_ s:String)throws{rec["stage"]=s;try JSONSerialization.data(withJSONObject:rec,options:[.prettyPrinted,.sortedKeys]).write(to:dir.appendingPathComponent("entry-window.json"),options:.atomic)}
        try save("当前视野外搜索")
        store.changeMode(.apple);store.selectedTab=0;store.panelVisible=true
        rec["startLocation"]=[store.region.center.latitude,store.region.center.longitude]
        try await JourneyInspectionValidation.enter("rail-entry-search",placeholder:"搜索城市、车站、线路",value:ref.station+"站",window)
        guard let hit=store.results.first,hit.name==ref.station,
              RailTrackJourney.metres(hit.coordinate,Coordinate(ref.pins[i][0],ref.pins[i][1]))<5 else {throw DataError.invalid("未找到同址的首条搜索结果")}
        rec["search"]=store.searchText;rec["hitID"]=hit.id
        try await JourneyInspectionValidation.press("rail-entry-result/"+hit.id,label:"",window)
        guard store.selection?.id==hit.id else {throw DataError.invalid("搜索结果点击未打开该站")}
        try await JourneyInspectionValidation.press("station-directory-disclosure/"+hit.id,label:"",window)
        let title=String(decoding:try JSONEncoder().encode(ref.title+" ·"),as:UTF8.self)
        let js="""
        (()=>{const g=document.querySelector('[data-directory-group=lines]');if(!g)return null;
        if(!g.open)g.querySelector('summary').click();const s=[...g.querySelectorAll('details>summary')].find(x=>x.textContent.startsWith(\(title)));
        if(!s||s.parentElement.open)return null;s.scrollIntoView({block:'center',behavior:'instant'});const r=s.getBoundingClientRect(),x=r.x+r.width/2,y=r.y+r.height/2;
        if(!s.contains(document.elementFromPoint(x,y)))return null;s.onclick=e=>{window.__entryTrusted=e.isTrusted};return [x,y,innerWidth,innerHeight]})()
        """
        var pos:[Double]?
        for _ in 0..<80 {if let w=child(root,WKWebView.self),let v=try? await w.evaluateJavaScript(js) as? [Double],v.count==4{pos=v;break};try await Task.sleep(for:.milliseconds(75))}
        guard let xy=pos,let w=child(root,WKWebView.self),let map=child(root,MKMapView.self) else {throw DataError.invalid("车站经由表没有能点选的对应线路")}
        let p=w.convert(NSPoint(x:xy[0]*w.bounds.width/xy[2],y:w.isFlipped ? xy[1]*w.bounds.height/xy[3] : w.bounds.height*(1-xy[1]/xy[3])),to:nil)
        try save("点击经由线路")
        let start=ProcessInfo.processInfo.systemUptime
        func ms()->Double {(ProcessInfo.processInfo.systemUptime-start)*1000}
        for k in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            if let e=NSEvent.mouseEvent(with:k,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:k == .leftMouseDown ? 1:0){window.sendEvent(e)}
        }
        rec["trusted"]=(try? await w.evaluateJavaScript("!!window.__entryTrusted") as? Bool) ?? false
        var settled=0,last:[CGPoint]=[]
        while ms()<12000 {
            if let focus=store.lineFocus,focus.title==ref.title,focus.overviewStatus?.hasPrefix("全线已补全")==true,
               let overlay=map.overlays.compactMap({$0 as? MKMultiPolyline}).first(where:{$0.title=="focus-rail" && $0.polylines.count==ref.edges.count}),
               let renderer=map.renderer(for:overlay) as? MKOverlayPathRenderer,renderer.lineWidth>0,renderer.alpha>0 {
                let exact=zip(overlay.polylines,ref.edges).allSatisfy { line,path in
                    let expected=store.alignment.displaySegments(path.map{Coordinate($0[0],$0[1])})
                    guard expected.count==1,expected[0].count==line.pointCount else{return false}
                    return (0..<line.pointCount).allSatisfy {i in let c=line.points()[i].coordinate;return RailTrackJourney.metres(Coordinate(c.latitude,c.longitude),expected[0][i])<2}
                }
                let all=map.annotations.compactMap{$0 as? StationAnnotation}
                let shown=ref.names.enumerated().compactMap { (i,n)->CGPoint? in
                    guard let pin=all.first(where:{ $0.station.name==n && RailTrackJourney.metres($0.station.coordinate,Coordinate(ref.pins[i][0],ref.pins[i][1]))<250 }),
                          let v=map.view(for:pin),v.window===window,!v.isHiddenOrHasHiddenAncestor,v.image != nil,v.alphaValue>0.05 else{return nil}
                    let pos=map.convert(pin.coordinate,toPointTo:map);return map.visibleRect.contains(pos) ? pos : nil
                }
                if exact && shown.count==ref.names.count && !shown.isEmpty {
                    if last.count==shown.count && zip(last,shown).allSatisfy({hypot($0.x-$1.x,$0.y-$1.y)<1}) {settled+=1}else{settled=1}
                    if settled>=2 {
                        rec["stableMs"]=ms();rec["stationViews"]=shown.count;rec["geometryParts"]=ref.edges.count
                        rec["pinScreen"]=shown.map {p in let s=window.convertPoint(toScreen:map.convert(p,to:nil));return [(s.x-window.frame.minX)/window.frame.width,(window.frame.maxY-s.y)/window.frame.height]}
                        break
                    }
                }else{settled=0}
                last=shown
            }else{settled=0;last=[]}
            try await Task.sleep(for:.milliseconds(35))
        }
        rec["modelStatus"]=store.lineFocus?.overviewStatus ?? ""
        rec["capture"]=try await capture("selected-line",directory:dir,window:window).rawValue
        rec["captureMs"]=ms()
        try save("结束")
    }

    private static func checkMetroDirection(_ store: RailwayMapStore, window: NSWindow?, directory: URL) async throws {
        let expected = ["马连洼","上地软件园","东北旺","龙泽西","回龙观西大街","文华路","回龙观东大街","霍营东","天通苑","太平庄","天通苑东"]
        func load(_ id:String) async throws -> MetroDirectionCatalog.City {
            guard let city=MetroCitySpec.directory.first(where:{ $0.id==id }) else {throw DataError.invalid("城市目录缺少 \(id)")}
            store.chooseDirectionCity(city,centerMap:true)
            for _ in 0..<200 {
                if let loaded=store.directionCity, loaded.id==id {return loaded}
                try await Task.sleep(for:.milliseconds(50))
            }
            throw DataError.invalid(store.directionStatus)
        }
        var counts=[String]()
        for id in ["shanghai","paris","singapore","beijing"] {
            let city=try await load(id)
            guard let route=city.routes.first(where:{ $0.stops.count>3 && !$0.parts.isEmpty }) else {throw DataError.invalid("线路详情缺失：\(id)")}
            store.focusRelation(route.route)
            guard store.lineFocus?.directionID == route.id, store.stationBoardPins.count>3 else { throw DataError.invalid("选线失败：\(id)") }
            counts.append("\(city.name) \(city.routes.count)")
        }
        guard let entry = store.directions.entries["relation/20010805"],
              entry.direction.stops.map(\.name) == expected,
              let reverse = store.directions.reverse(of:entry),
              reverse.stops.map(\.name) == Array(expected.reversed()),
              MetroCitySpec.directory.count > 80 else { throw DataError.invalid("随包线路或站序缺失") }
        store.focusRelation(entry.direction.route)
        guard let stop = store.stationBoardPins.first(where: { $0.name == "东北旺" }) else { throw DataError.invalid("缺少东北旺定位点") }
        store.select(RailwayMapStore.item(stop))
        guard store.selection?.id == stop.id, store.lineFocus?.directionID == entry.direction.id,
              store.lineFocus?.pathColor?.hex.lowercased() == entry.direction.color.lowercased() else { throw DataError.invalid("点站后线路高亮丢失") }
        store.focusRelation(reverse.route)
        guard store.lineFocus?.directionID == reverse.id, store.stationBoardPins.map(\.name) == Array(expected.reversed()),
              let focus=store.lineFocus, !focus.paths.isEmpty else { throw DataError.invalid("反方向线路或站点未加载") }
        store.inspectorWidth = 380
        try await Task.sleep(for:.milliseconds(900))
        _ = try await capture("metro-direction", directory: directory, window: window)
        try Data("PASS \(MetroCitySpec.directory.count) cities; \(counts.joined(separator:", ")); Beijing 18 both directions, 11 pins, station selection, route colour and full geometry.\n".utf8)
            .write(to:directory.appendingPathComponent("metro-direction.txt"))
    }

    private static func benchmarkJourneyFrames(_ store: RailwayMapStore, window: NSWindow?, directory: URL, libraryFile: String) async throws {
        guard let view=window?.contentView else { throw DataError.invalid("主地图窗口未打开") }
        let library=try LuluTimetableSnapshot.read(Data(contentsOf:URL(fileURLWithPath:libraryFile)))
        let args = CommandLine.arguments
        func option(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.indices.contains(i+1) else { return nil }
            return args[i+1]
        }
        let day = option("--journey-day") ?? "2026-11-25", model=store.journeyWorkspace
        let sample = option("--journey-sample")?.components(separatedBy: ",") ??
            ["Z336","N147","Z58","C273","D2236","V6461","S8140","G3703","C2730","C442","G3888"]
        await model.load()
        var results=[[String:Any]]()
        for train in sample {
            let rows=library.services.filter { $0.validFrom<=day && day<=$0.validThrough && LuluRouteDatabase.trainNames($0.train).contains(train) }
            store.journeyPlayer.stop()
            let start=DispatchTime.now().uptimeNanoseconds
            var row:[String:Any]=["train":train]
            do {
                let timetable:RailTimetable?
                if rows.count==1 { timetable=try library.timetable(rows[0],on:day) }
                else { timetable=try await NationalJourneyPaths.shared.timetable(train:train,date:day) }
                if let timetable {
                    let route=try await model.prepareRoute(timetable,allowNetwork:false)
                    try store.journeyPlayer.start(timetable,route:route)
                    store.journeyPlayer.pause()
                    guard store.experienceLines.count==route.legs.count, store.experienceMarker != nil else {
                        throw DataError.invalid("主地图缺少车次轨迹")
                    }
                    try await Task.sleep(for:.milliseconds(34))
                    view.layoutSubtreeIfNeeded(); window?.displayIfNeeded()
                    guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {
                        throw DataError.invalid("主地图画面读取失败")
                    }
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    row["ms"]=Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
                    row["legs"]=route.legs.count; row["status"]="full"
                    let midLeg = route.legs.count / 2
                    let departure = timetable.stops[midLeg].departure!, arrival = timetable.stops[midLeg+1].arrival!
                    let moment = Double(departure + arrival) * 30
                    store.journeyPlayer.seek(moment)
                    guard let marker = store.experienceMarker, let expected = route.coordinate(at:timetable.position(at:moment)),
                          RailTrackJourney.metres(marker, expected) < 1 else { throw DataError.invalid("播放位置偏离轨迹") }
                    let cardStart = ProcessInfo.processInfo.systemUptime
                    var card = timetable.draftJourney
                    let a: Int, b: Int
                    if train == "D174", let i=timetable.stops.firstIndex(where:{ $0.station == "陇南" }) { a=i; b=i+1 }
                    else if train == "V571", let i=timetable.stops.firstIndex(where:{ $0.station == "菏泽" }),
                            let j=timetable.stops.firstIndex(where:{ $0.station == "浠水" }) { a=i; b=j }
                    else { a=midLeg; b=midLeg+1 }
                    card.from=timetable.stops[a].station; card.to=timetable.stops[b].station; card.updateBoardingTime()
                    let section = try await model.passengerRoute(card,allowNetwork:false)
                    guard section.legs == Array(route.legs[a..<b]) else { throw DataError.invalid("明信片与主地图的区间不同") }
                    let art=ImageRenderer(content:TicketPostcardArt(style:.map,journey:card,caption:"",legs:section.legs,stations:section.stations))
                    art.scale = 2
                    guard let image=art.cgImage, let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
                        throw DataError.invalid("明信片 PNG 导出失败")
                    }
                    try png.write(to:directory.appendingPathComponent("\(train)-section.png"))
                    row["cardMs"]=Int((ProcessInfo.processInfo.systemUptime-cardStart)*1000)
                    row["section"]=[card.from,card.to]; row["pngBytes"]=png.count
                    if train=="Z58" { try bitmap.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent("Z58-map.png")) }
                } else { row["status"]="absent" }
            } catch { row["status"]="unavailable";row["detail"]=error.localizedDescription }
            if row["ms"]==nil {row["ms"]=Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000}
            results.append(row)
        }
        try JSONSerialization.data(withJSONObject:results,options:[.prettyPrinted,.sortedKeys])
            .write(to:directory.appendingPathComponent("native-window.json"),options:.atomic)
    }

    private static func toggleStationDirectory(for id: String, in root: NSView) async throws {
        guard let window = root.window else { throw DataError.invalid("未找到车站所在窗口") }
        try await JourneyInspectionValidation.press("station-directory-disclosure/\(id)", label: "", window)
    }

    private static func checkFocusAndCards(_ store: RailwayMapStore, window: NSWindow?, directory: URL) async throws {
        guard let root = window?.contentView else { throw DataError.invalid("未找到主窗口") }
        func child<T:NSView>(_ v:NSView,_ t:T.Type) -> T? { (v as? T) ?? v.subviews.lazy.compactMap { child($0,t) }.first }
        guard let west = NationalDirectoryPins.all.first(where: { $0.name == "北京西" }) else { throw DataError.invalid("缺少北京西站坐标") }
        store.changeMode(.apple); store.panelVisible=false; store.select(RailwayMapStore.item(west))
        try await toggleStationDirectory(for: west.id, in: root)
        var board: WKWebView?
        for _ in 0..<65 {
            try await Task.sleep(for:.milliseconds(150))
            if let web = child(root,WKWebView.self), (try? await web.evaluateJavaScript("!!document.querySelector('details summary')") as? Bool) == true {
                board=web; break
            }
        }
        guard let board else { throw DataError.invalid("车站侧栏未载入") }
        _ = try await board.evaluateJavaScript("""
            document.querySelector('[data-directory-group=lines] > summary').click();
            [...document.querySelectorAll('summary')].find(s=>s.textContent.startsWith('京九线 ·')).click()
            """)
        for _ in 0..<60 where store.lineFocus?.title != "京九线" || store.lineFocus?.paths.isEmpty != false { try await Task.sleep(for:.milliseconds(80)) }
        guard let focus=store.lineFocus, !focus.paths.isEmpty, focus.includes(west), !store.stationBoardPins.isEmpty else {
            throw DataError.invalid("从车站展开线路后缺少轨迹或站点")
        }
        store.region=MKCoordinateRegion(center:.init(latitude:35.4,longitude:115.6),span:.init(latitudeDelta:2.4,longitudeDelta:3.0))
        store.cameraRevision += 1
        try await Task.sleep(for:.milliseconds(650))
        guard let map=child(root,MKMapView.self),
              let veil=map.overlays.compactMap({$0 as? MKPolygon}).first(where:{$0.title=="focus-shade"}),
              let base=map.overlays.compactMap({$0 as? MKPolygon}).first(where:{$0.title=="basemap-shade"}),
              let track=map.overlays.compactMap({$0 as? MKMultiPolyline}).first(where:{$0.title=="focus-rail" && $0.polylines.count>1})
        else { throw DataError.invalid("主地图未绘出高亮") }
        let initial=map.region
        for (offset,scale) in [(0.15,0.9),(-0.35,0.7),(0,1.0)] {
            var next=initial
            next.center.longitude+=offset; next.span.longitudeDelta*=scale; next.span.latitudeDelta*=scale
            map.setRegion(next,animated:true)
            try await Task.sleep(for:.milliseconds(420))
            let layers=map.overlays(in:.aboveLabels).map(ObjectIdentifier.init)
            guard let a=layers.firstIndex(of:ObjectIdentifier(base)), let b=layers.firstIndex(of:ObjectIdentifier(veil)),
                  let c=layers.firstIndex(of:ObjectIdentifier(track)), a<b,b<c else { throw DataError.invalid("移动时替换了高亮或暗化层") }
        }
        _ = try await capture("native-line-focus",directory:directory,window:window)
        _ = try await board.evaluateJavaScript("[...document.querySelectorAll('summary')].find(s=>s.textContent.startsWith('京西联络线 ·')).click()")
        for _ in 0..<40 where store.lineFocus?.title != "京西联络线" { try await Task.sleep(for:.milliseconds(80)) }
        guard store.lineFocus?.title=="京西联络线" else { throw DataError.invalid("线路没有切换") }
        store.inspectorVisible=false
        try await Task.sleep(for:.milliseconds(180))
        guard store.lineFocus==nil,store.stationBoardPins.isEmpty,!map.overlays.contains(where:{($0 as? MKPolygon)?.title=="focus-shade"}) else { throw DataError.invalid("关闭后地图仍然暗化") }
        store.basemapDarkness=0.42
        map.setCenter(CLLocationCoordinate2D(latitude:35.5,longitude:115.9),animated:true)
        try await Task.sleep(for:.milliseconds(500))
        guard let shade=map.renderer(for:base) as? MKPolygonRenderer, abs(shade.alpha-0.42)<0.001,
              !shade.shouldRasterize else { throw DataError.invalid("移动后底图暗化失效") }
        store.basemapDarkness=0
        guard let geo = CardGeography.shared, !geo.cities.isEmpty,
              let contours = CardGeography.Contours.shared, contours.provinces.count == 34,
              !contours.provinceLines.isEmpty, !contours.coastLines.isEmpty, !contours.hainan.isEmpty,
              !contours.settled.isEmpty, !contours.undelimited.isEmpty
        else { throw DataError.invalid("乘车区间的地理轮廓或城市资料缺失") }
        var timings = [String:Double]()
        for (train,from,to) in [("G337","石家庄","武汉"),("Z58","北京西","三亚"),("S8140","海口东","海口")] {
            let start=ProcessInfo.processInfo.systemUptime
            guard let table=try await NationalJourneyPaths.shared.timetable(train:train,date:"2026-11-25"),
                  let route=try await NationalJourneyPaths.shared.journey(table,from:from,to:to),
                  route.stations.first==from,route.stations.last==to else { throw DataError.invalid("样本区间缺失") }
            var journey=table.draftJourney
            journey.from=from; journey.to=to; journey.updateBoardingTime()
            if train=="G337", journey.departure != "17:58" { throw DataError.invalid("石家庄上车时刻不符") }
            let image=ImageRenderer(content:TicketPostcardArt(style:.map,journey:journey,caption:"一路山河",legs:route.legs,stations:route.stations))
            image.scale=2
            guard let cg=image.cgImage, let data=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else { throw DataError.invalid("明信片无法导出") }
            try data.write(to:directory.appendingPathComponent("\(train)-native.png"))
            timings[train]=((ProcessInfo.processInfo.systemUptime-start)*1000).rounded()
        }
        try JSONEncoder().encode(timings).write(to:directory.appendingPathComponent("native-ms.json"))
    }

    private static func checkStationDirectory(_ store: RailwayMapStore, assistant: AssistantStore, window: NSWindow?, directory: URL) async throws {
        guard let root = window?.contentView else { throw DataError.invalid("验证窗口未打开") }
        // Set the test's presentation preference before selecting a station. Changing it
        // while clicking would itself open the assistant via ContentView.onChange.
        assistant.settings.presentation = .sidebar
        func child<T: NSView>(_ view: NSView, _ type: T.Type) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { child($0,type) }.first
        }
        store.changeMode(.apple); store.panelVisible = false; store.inspectorVisible = false
        store.showsStations = true; store.automaticDetail = false; store.networks.insert(.railway)
        var verified: [String] = []
        for (name, count) in [("成都西",78),("成都龙泉驿",32),("北京西",350),("虎门",132),("杜家坎所",0)] {
            let day = name.hasPrefix("成都") ? "2026-12-20" : "2026-11-24"
            guard let station = NationalDirectoryPins.all.first(where: { $0.name == name }) else {
                throw DataError.invalid("缺少全国站点 \(name)")
            }
            store.region = MKCoordinateRegion(center: station.coordinate.location,
                span: MKCoordinateSpan(latitudeDelta: 0.045, longitudeDelta: 0.06))
            store.cameraRevision += 1
            var picked = false
            for _ in 0..<80 {
                try await Task.sleep(for:.milliseconds(200))
                if let map = child(root,MKMapView.self),
                   let pin = map.annotations.compactMap({ $0 as? StationAnnotation }).first(where: {
                       $0.station.name == name && map.view(for: $0) != nil
                   }), let picker = map.delegate as? AppleRailwayMap.Coordinator {
                    picker.pickFeature(map.convert(pin.coordinate, toPointTo: map), map: map, touch: false)
                    if store.selection?.name == name { picked = true; break }
                }
            }
            guard picked, let selectionID = store.selection?.id else { throw DataError.invalid("地图上未找到 \(name) 的可选标记") }
            for _ in 0..<30 where child(root,WKWebView.self) != nil { try await Task.sleep(for:.milliseconds(80)) }
            guard child(root,WKWebView.self) == nil else { throw DataError.invalid("切到\(name)后经由与车次未收起") }
            try await toggleStationDirectory(for: selectionID, in: root)
            var contents = ""
            for _ in 0..<100 {
                try await Task.sleep(for:.milliseconds(200))
                guard store.selection?.name == name, let web = child(root,WKWebView.self),
                      let text = try? await web.evaluateJavaScript("""
                    (() => { const d=document.querySelector('input[type=date]'); if (!d) return '';
                      if(d.value!=='\(day)'){d.value='\(day)';d.dispatchEvent(new Event('change'));}
                      const box=document.querySelector('[data-directory-group=trains]');
                      if(box && !box.open) box.firstElementChild.click();
                      return document.body.innerText; })()
                    """) as? String, text.contains("条记录") || text.contains("没有匹配的车次记录") else { continue }
                contents = text; break
            }
            guard store.inspectorVisible, contents.contains(count == 0 ? "没有匹配的车次记录" : "\(count) 条记录") else {
                throw DataError.invalid("\(name) 右栏未显示预期站表 \(contents.prefix(200))")
            }
            if name == "北京西", let web = child(root,WKWebView.self) {
                let result = try await web.callAsyncJavaScript("""
                    const select = document.querySelector('select'), filter = document.querySelector('input[type=search]');
                    [...document.querySelectorAll('button')].find(b=>b.textContent==='末页').click();
                    if(!document.body.innerText.includes('第 12 / 12 页')) return false;
                    filter.value='G337';filter.dispatchEvent(new Event('input'));
                    const train=[...document.querySelectorAll('summary')].find(s=>s.textContent.startsWith('G337'));
                    train.click();
                    await new Promise(r=>setTimeout(r,120));
                    const stops=[...train.parentNode.querySelectorAll('.rail-sequence li span')].map(el=>el.textContent);
                    if(stops.join('/')!=='北京西/石家庄/郑州东/武汉/黄石北/庐山/南昌西') return false;
                    select.value='original';select.dispatchEvent(new Event('change'));
                    document.querySelector('[data-directory-group=lines] > summary').click();
                    [...document.querySelectorAll('summary')].find(s=>s.textContent.includes('京西联络线')).click();
                    await new Promise(r=>setTimeout(r,120));
                    return document.body.innerText.includes('杜家坎所') && document.body.innerText.includes('426 条记录');
                    """, arguments:[:],in:nil,contentWorld:.page)
                guard result as? Bool == true else { throw DataError.invalid("车次全表或原站线路缺失") }
                try await toggleStationDirectory(for: selectionID, in: root)
                for _ in 0..<20 where store.lineFocus?.directory == true { try await Task.sleep(for:.milliseconds(100)) }
                guard store.lineFocus?.directory != true else { throw DataError.invalid("收起后仍有线路高亮") }
                if let window { _ = try await capture("station-inspector-collapsed", directory: directory, window: window) }
                verified.append("收起京西联络线 → 撤销高亮")
            }
            verified.append("\(name) · \(count) 条 · 地图标记 → 右栏")
        }
        if let window {
            guard let selectionID = store.selection?.id else { throw DataError.invalid("最后点选的车站已关闭") }
            guard store.inspectorPane == .feature else { throw DataError.invalid("点击前未显示车站面板") }
            try await JourneyInspectionValidation.press("feature-inspector-ask-gpt/\(selectionID)", label: "", window)
            for _ in 0..<25 where store.inspectorPane != .assistant { try await Task.sleep(for:.milliseconds(80)) }
            guard store.inspectorPane == .assistant, assistant.reference?.title == "杜家坎所" else {
                throw DataError.invalid("顶部问答未引用所选车站：\(store.inspectorPane) / \(assistant.contextTitle)")
            }
            verified.append("顶部询问 GPT → 杜家坎所")
        }
        try verified.joined(separator:"\n").write(to: directory.appendingPathComponent("station-directory-check.txt"), atomically:true, encoding:.utf8)
    }

    private static func checkWorldStationTiles(_ store: RailwayMapStore, directory: URL) async throws {
        store.mapMode = .cached
        store.showsStationLayouts = true
        store.showsPlatforms = true
        store.showsPassengerPassages = true
        store.showsStationEntrances = true
        store.viewportWidth = 1050
        store.viewportHeight = 700
        let sites: [(String, Coordinate, StationLayoutKind, String?)] = [
            ("巴黎 Vavin", Coordinate(48.8422,2.3288), .passage,"node/790499201"),
            ("纽约 Astor Place", Coordinate(40.7301,-73.9910), .platform,"way/907561796"),
            ("东京银座", Coordinate(35.6719,139.7643), .passage,"node/1195197149"),
            ("悉尼 Crows Nest", Coordinate(-33.8268,151.201), .platform,"way/1245422813"),
            ("圣保罗 Ana Rosa", Coordinate(-23.5815,-46.6388), .entrance,nil),
            ("开罗 Sadat", Coordinate(30.04446,31.23568), .entrance,nil),
            ("新加坡 Queenstown", Coordinate(1.29485,103.80592), .entrance,"sg-lta/25149")
        ]
        var lines = ["缓存地图模式。计时从设置车站视野到图层几何可用，单位为毫秒。"]
        for visit in 1...2 {
            for (name,point,kind,id) in sites {
                let start = ProcessInfo.processInfo.systemUptime
                store.region = MKCoordinateRegion(center: point.location, span: .init(latitudeDelta: 0.0028, longitudeDelta: 0.0042))
                store.scheduleStationLayouts()
                await store.worldStationWork?.value
                let features = store.stationLayouts(in: store.viewportBounds, zoom: 18)
                guard store.stationLayoutTarget == nil, features.contains(where: { $0.kind == kind }),
                      id.map({ sample in features.contains { $0.id == sample } && !store.layoutIDs.contains(sample) }) ?? true else {
                    throw DataError.invalid("站区读取失败 \(name) \(store.worldStationKeys) \(features.count)")
                }
                let milliseconds = (ProcessInfo.processInfo.systemUptime-start)*1000
                let drawables = features.map { $0.overlay(alignment: .wgs84) }
                guard drawables.allSatisfy({ !$0.boundingMapRect.isNull }) else { throw DataError.invalid("地图形状缺失 \(name)") }
                lines.append("\(visit)\t\(name)\t\(String(format:"%.1f",milliseconds))\t\(drawables.count)")
            }
        }
        store.showsStationEntrances = false
        guard !store.stationLayouts(in: store.viewportBounds, zoom: 18).contains(where: { $0.kind == .entrance }) else {
            throw DataError.invalid("出入口开关")
        }
        store.mapMode = .offline
        store.showsStationEntrances = true
        store.uiScale = 1
        let size = CGSize(width: 1000, height: 680)
        let screen = CGRect(origin: .zero, size: size)
        let point = sites[0].1
        let span = size.width * 360 / (256 * exp2(17.0))
        let latSpan = span * size.height / size.width * cos(point.latitude * .pi / 180)
        store.viewportChanged(MKCoordinateRegion(center: point.location, span: .init(latitudeDelta: latSpan*16, longitudeDelta: span*16)),
                              width: size.width, height: size.height)
        // Enter the detail zoom using the real offline zoom command, without a manual tile refresh.
        guard store.worldStationKeys.isEmpty else { throw DataError.invalid("低倍视野应关闭站区读取") }
        store.zoom(1/16)
        await store.worldStationWork?.value
        let projection = RailProjection(region: store.region, size: size)
        let actualZoom = RailDisplayPolicy.zoom(longitudeSpan: projection.visibleRegion.span.longitudeDelta, width: size.width)
        guard abs(actualZoom - 17) < 0.1 else { throw DataError.invalid("巴黎画布实际比例尺 Z\(actualZoom)") }
        let placements = store.layoutLabels(in: projection.visibleBounds, zoom: actualZoom,
                                           screen: screen, project: projection.screen)
        let vavin: Set<String> = ["node/790498979","node/790499201","node/790499285","node/790499310"]
        let exits = placements.filter { vavin.contains($0.id) }
        guard Set(exits.map(\.text)) == Set(["1","2","3","4"]),
              exits.contains(where: { $0.leaderStart != nil }),
              exits.allSatisfy({ a in exits.allSatisfy { b in a.id == b.id || !a.frame.intersects(b.frame) } })
        else { throw DataError.invalid("Vavin 出口标签 \(exits.map(\.text))") }
        let window = NSWindow(contentRect: screen, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: OfflineRailwayMap().environmentObject(store))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        _ = try await capture("vavin-z17-offline", directory: directory, window: window)
        window.contentView = NSHostingView(rootView: AppleRailwayMap(store: store))
        try await Task.sleep(for: .milliseconds(350))
        func findMap(_ view: NSView) -> MKMapView? {
            if let map = view as? MKMapView { return map }
            return view.subviews.lazy.compactMap(findMap).first
        }
        guard let map = window.contentView.flatMap(findMap),
              let coordinator = map.delegate as? AppleRailwayMap.Coordinator else { throw DataError.invalid("缺少 MapKit 视图") }
        map.setRegion(store.displayRegion, animated:false)
        try await Task.sleep(for: .milliseconds(350))
        coordinator.updateStationLabels(map)
        guard vavin.allSatisfy({ id in
            guard let item = coordinator.platformAnnotations[id] else { return false }
            return map.view(for:item)?.image != nil
        }) else { throw DataError.invalid("MapKit 未绘出 Vavin 的四个出口圆标") }
        _ = try await capture("vavin-mapkit", directory: directory, window: window)
        lines.append("巴黎 Vavin，离线画布 Z17 和 MapKit 均显示 1、2、3、4 号出口。")
        try lines.joined(separator:"\n").write(to:directory.appendingPathComponent("world-stations.txt"),atomically:true,encoding:.utf8)
    }

    private static func checkStationLayouts(_ store: RailwayMapStore, directory: URL) async throws {
        let western = Coordinate(39.8935,116.3151), metro = Coordinate(39.9403,116.3491)
        store.showsStationLayouts = true
        store.showsStations = true
        store.historyMapActive = false
        store.networks = [.metro, .lightRail, .tram]
        store.categories.remove(.urban)
        let window = NSWindow(contentRect: CGRect(x: 100,y: 100,width: 1000,height: 690),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        // Use real Apple/Canvas renderers with the offline QA store to isolate the geometry from live track providers.
        store.mapMode = .offline
        store.viewportWidth = 1000
        store.viewportHeight = 690
        window.contentView = NSHostingView(rootView: AppleRailwayMap(store: store))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(350))
        func findMap(_ v: NSView) -> MKMapView? {
            if let map = v as? MKMapView { return map }
            return v.subviews.lazy.compactMap(findMap).first
        }
        guard let map = window.contentView.flatMap(findMap), let coordinator = map.delegate as? AppleRailwayMap.Coordinator else {
            throw DataError.invalid("Missing native map")
        }
        func focus(_ p: Coordinate, _ z: Double) async throws {
            let width = store.viewportWidth * 360 / (256 * exp2(z+0.1))
            store.region = MKCoordinateRegion(center: p.location, span: .init(latitudeDelta: width*0.53, longitudeDelta: width))
            store.cameraRevision += 1
            store.rebuildVisible()
            try await Task.sleep(for: .milliseconds(120))
            let target=store.displayRegion
            for attempt in 0..<30 {
                if attempt.isMultiple(of: 5) {
                    map.setCenter(target.center, animated: false)
                    map.setRegion(target, animated: false)
                }
                try await Task.sleep(for:.milliseconds(160))
                if abs(map.region.center.latitude-target.center.latitude) < target.span.latitudeDelta / 10 &&
                    abs(map.region.center.longitude-target.center.longitude) < target.span.longitudeDelta / 10 &&
                    abs(RailDisplayPolicy.zoom(longitudeSpan:map.region.span.longitudeDelta,width:map.bounds.width)-z)<0.4 {
                    try await Task.sleep(for:.milliseconds(350))
                    return
                }
            }
            throw DataError.invalid("MapKit camera did not reach \(target.center) at Z\(z), actual \(map.region.center)")
        }
        func counts() -> [Int] { [StationLayoutKind.outline,.concourse,.platform,.passage].map { coordinator.overlays(for: $0).count } }
        func require(_ ok: Bool, _ label: String) throws {
            if !ok { throw DataError.invalid("\(label) Z\(store.displayZoom): \(counts())") }
        }
        try await focus(western,13)
        try require(counts() == [0,0,0,0], "Z13")
        try require(coordinator.overlays(for: .entrance).isEmpty, "Z13 entrance layer hidden")
        try await focus(western,14)
        let westOutlineCount = counts()[0]
        try require(westOutlineCount >= 1 && counts() == [westOutlineCount,0,0,0], "Beijing West outline")
        try await focus(western,15)
        try require(counts()[2] >= 10 && counts()[3] == 0 && coordinator.overlays(for: .entrance).isEmpty, "Z15 platforms without entrances or passages")
        let hujialou = Coordinate(39.922,116.4555), qingdao = Coordinate(36.0641,120.3076)
        func badge(_ id: String, _ text: String) -> Bool {
            guard let a = coordinator.platformAnnotations[id] else { return false }
            return a.style.text == text && a.image != nil && map.view(for:a)?.image != nil
        }
        try await focus(hujialou,16)
        try require(badge("node/3450796157","C1") || badge("node/3450796158","C2"), "Hujialou signed entrance on native map")
        _ = try await capture("hujialou-z16-exits", directory: directory, window: window)
        try await focus(qingdao,16)
        _ = try await capture("qingdao-z16-entrances", directory: directory, window: window)
        if !(badge("node/13446134636","西进") && badge("node/13446134640","东进")) {
            let signs = coordinator.platformAnnotations.values.map(\.style.text).sorted()
            let planned = store.layoutLabels(in:store.viewportBounds,zoom:store.displayZoom,screen:map.bounds) {
                map.convert(store.alignment.display($0).location,toPointTo:map)
            }
            let point = map.convert(store.alignment.display(qingdao).location,toPointTo:map)
            try require(false,"Qingdao signs \(signs), planned \(planned.map(\.text)), shapes \(coordinator.overlays(for:.entrance).count), screen \(map.bounds), gate \(point), map \(map.region.center), requested \(store.displayRegion.center)")
        }
        store.showsStationEntrances = false
        try await Task.sleep(for: .milliseconds(250))
        try require(coordinator.overlays(for:.entrance).isEmpty && coordinator.platformAnnotations.values.allSatisfy { $0.style.kind != .entrance }, "Entrance switch")
        try await focus(Coordinate(39.98325,116.47734),16)
        try require(badge("way/330398338","→B2"), "Mapped passage to B2 at Z16")
        store.showsPassageSigns = false
        try await Task.sleep(for:.milliseconds(240))
        try require(coordinator.platformAnnotations.values.allSatisfy { $0.style.kind != .passage } &&
                    !coordinator.overlays(for:.passage).isEmpty, "Passage signs switch leaves path geometry visible")
        store.showsStationEntrances = true
        store.focusStationLayouts(at: qingdao)
        for _ in 0..<35 {
            if badge("node/13446134636","西进") && badge("node/13446134640","东进") { break }
            try await Task.sleep(for:.milliseconds(140))
        }
        try require(badge("node/13446134636","西进") && badge("node/13446134640","东进"),
                    "View station details moves the native camera between cities")
        store.showsStationEntrances = false
        try await focus(western,17)
        let west = counts()
        try require(west[0] >= 1 && west == [west[0],0,10,0], "Beijing West platforms")
        try require(coordinator.overlays(for: .platform).allSatisfy { $0 is MKPolygon }, "Platform polygons")
        _ = try await capture("beijing-west-z17", directory: directory, window: window)
        store.showsStations = false
        store.showsStationOutlines = false
        try await Task.sleep(for: .milliseconds(220))
        try require(counts() == [0,0,10,0], "Platforms independent of outlines, tracks and dots")
        store.showsStationOutlines = true
        try await focus(Coordinate(25.03385,121.52885),17)
        // Other stations' passages can enter the right edge of this viewport.
        // Check the same footprint as Portable/check-station-layouts.mjs, plus the
        // actual rendered outline and two platform polygons.
        let local = store.stationLayouts(in: store.viewportBounds, zoom: store.displayZoom).filter { item in
            item.paths.contains { path in path.contains {
                abs($0.longitude-121.52885)<0.003 && abs($0.latitude-25.03385)<0.003
            }}
        }
        let geometry = local.filter { $0.kind != .entrance }.map(\.id).sorted()
        try require(geometry == ["way/1038743831","way/1038743835","way/1058245569"] &&
                    counts().prefix(3).elementsEqual([1,0,2]) &&
                    coordinator.overlays(for: .platform).allSatisfy { $0 is MKPolygon },
                    "Dongmen station footprint and two stacked platforms")
        _ = try await capture("dongmen-z17", directory: directory, window: window)
        try await focus(Coordinate(25.0477,121.5171),17)
        let taipei = counts()
        try require(taipei[1] >= 1 && coordinator.overlays(for: .concourse).allSatisfy { $0 is MKPolygon }, "Taipei Main hall")
        _ = try await capture("taipei-hall-z17", directory: directory, window: window)
        store.showsConcourses = false
        try await Task.sleep(for: .milliseconds(220))
        try require(counts() == [taipei[0],0,taipei[2],taipei[3]], "Hall switch independent of other geometry")
        store.showsConcourses = true
        try await focus(Coordinate(39.9217,116.4960),18)
        try require(counts()[0] > 0 && counts()[3] > 0, "Shilipu outline and passenger paths")
        let passages = coordinator.overlays(for: .passage)
        try require(passages.allSatisfy { (map.renderer(for: $0) as? MKOverlayPathRenderer)?.strokeColor != nil },
                    "Shilipu passages have active path renderers")
        _ = try await capture("shilipu-z18", directory: directory, window: window)
        try await focus(Coordinate(39.922,116.4555),18)
        try require(coordinator.overlays(for: .platform).count == 2 && coordinator.overlays(for: .platform).allSatisfy { $0 is MKMultiPolyline } &&
                    coordinator.platformAnnotations.isEmpty, "Hujialou two unnumbered platform lines")
        try await focus(Coordinate(40.05829,116.3410691),18)
        try require(coordinator.overlays(for: .outline).contains { $0 is MKPolygon }, "Yuxin station footprint")
        try await focus(Coordinate(23.15491,113.30699),18)
        try require(coordinator.overlays(for: .concourse).contains { $0 is MKPolygon }, "Shahe ground-level concourse")
        try await focus(Coordinate(39.896845,116.39179),19)
        let dots = coordinator.overlays(for: .platform).compactMap { $0 as? MKCircle }
        try require(dots.count == 2 && dots.allSatisfy { map.renderer(for: $0) is MKCircleRenderer },
                    "Qianmen tram point platforms")
        let admiralty = Coordinate(22.27848,114.16602)
        func texts() -> [String] { coordinator.platformAnnotations.values.map(\.style.text).sorted() }
        try await focus(admiralty,15)
        try require(texts().isEmpty, "No platform numbers at Z15")
        try await focus(admiralty,18)
        let actualZoom = RailDisplayPolicy.zoom(longitudeSpan: map.region.span.longitudeDelta, width: map.bounds.width)
        let placement = store.layoutLabels(in: store.viewportBounds, zoom: actualZoom, screen: map.bounds) {
            map.convert(store.alignment.display($0).location, toPointTo: map)
        }
        try require(texts() == ["5/6","7","8"], "Admiralty platform numbers \(texts()), map Z\(actualZoom), projected \(placement.map(\.text)), map center \(map.region.center), requested \(store.displayRegion.center), pixels \(map.bounds), pass \(coordinator.labelPasses)")
        try require(coordinator.platformAnnotations.values.allSatisfy { $0.image != nil && map.view(for: $0)?.image != nil }, "Visible number glyphs")
        _ = try await capture("admiralty-z18", directory: directory, window: window)
        store.showsPlatforms = false
        try await Task.sleep(for: .milliseconds(220))
        try require(coordinator.overlays(for: .platform).isEmpty && texts() == ["5/6","7","8"], "Numbers alone")
        store.showsPlatformNumbers = false
        store.showsPlatforms = true
        try await Task.sleep(for: .milliseconds(220))
        try require(!coordinator.overlays(for: .platform).isEmpty && texts().isEmpty, "Shapes alone")
        store.showsPlatformNumbers = true
        try await focus(Coordinate(22.44565,114.03473),19)
        let lightRail = Set(texts())
        try require(Set(["1","2","3","4","5"]).isSubset(of: lightRail), "Yuen Long light rail \(texts())")
        _ = try await capture("yuen-long-z19", directory: directory, window: window)
        try await focus(metro,18)
        let xizhimen = counts()
        try require(xizhimen[0] > 0 && xizhimen[2] > 0 && xizhimen[3] > 0, "Xizhimen passenger passages")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(320))
        _ = try await capture("xizhimen-z18-dark", directory: directory, window: window)
        store.showsPassengerPassages = false
        try await Task.sleep(for: .milliseconds(220))
        try require(counts() == [xizhimen[0],xizhimen[1],xizhimen[2],0], "Passages off")
        store.showsPassengerPassages = true
        store.showsStationLayouts = false
        try await Task.sleep(for: .milliseconds(150))
        try require(counts() == [0,0,0,0], "Hidden detail layer")
        store.showsStationLayouts = true
        store.showsStations = false
        try await Task.sleep(for: .milliseconds(150))
        try require(counts() == xizhimen, "Station dots independent")
        try await focus(admiralty,18)
        try require(texts() == ["5/6","7","8"], "Dark map numbers")
        window.contentView = NSHostingView(rootView: OfflineRailwayMap().environmentObject(store))
        try await Task.sleep(for: .milliseconds(400))
        // The offline view now owns the viewport; set its own Z18 after the MapKit view has detached.
        store.zoom(exp2(store.displayZoom - 18.3))
        try await Task.sleep(for: .milliseconds(250))
        let canvasSize = window.contentView!.bounds.size
        let projection = RailProjection(region: store.region, size: canvasSize)
        let canvasLabels = store.layoutLabels(in: projection.visibleBounds, zoom: store.displayZoom,
            screen: CGRect(origin: .zero, size: canvasSize), project: projection.screen)
        try require(canvasLabels.map(\.text).sorted() == ["5/6","7","8"], "Offline numbers \(canvasLabels.map(\.text)), viewport \(store.viewportWidth)x\(store.viewportHeight), region \(store.region), size \(canvasSize), bounds \(projection.visibleBounds), enabled \(store.showsPlatformNumbers)")
        _ = try await capture("admiralty-z18-offline-dark", directory: directory, window: window)
        store.showsPlatformNumbers = false
        try await Task.sleep(for: .milliseconds(250))
        _ = try await capture("admiralty-z18-offline-no-numbers", directory: directory, window: window)
        store.showsStationLayouts = false
        store.mapMode = .offline
        store.focusStationLayouts(at: Coordinate(39.9217,116.4960))
        try await Task.sleep(for: .milliseconds(400))
        let focusedProjection = RailProjection(region: store.region, size: canvasSize)
        let focusedZoom = RailDisplayPolicy.zoom(longitudeSpan: focusedProjection.visibleRegion.span.longitudeDelta, width: canvasSize.width)
        let shilipu = store.stationLayouts(in: focusedProjection.visibleBounds, zoom: focusedZoom)
        try require(focusedZoom >= 16 && store.showsStationLayouts && shilipu.contains { $0.kind == .passage } &&
                    !store.showsPlatformNumbers, "View station detail action preserves individual switches")
        _ = try await capture("shilipu-offline-detail", directory: directory, window: window)
        store.showsStationEntrances = true
        store.showsPassageSigns = true
        store.focusStationLayouts(at: qingdao)
        try await Task.sleep(for: .milliseconds(300))
        let gatesProjection = RailProjection(region: store.region, size: canvasSize)
        let gates = store.layoutLabels(in: gatesProjection.visibleBounds, zoom: store.displayZoom,
            screen: CGRect(origin:.zero,size:canvasSize), project:gatesProjection.screen)
        try require(Set(["东进","西进"]).isSubset(of:Set(gates.map(\.text))), "Qingdao offline entrance badges")
        _ = try await capture("qingdao-offline-entrances", directory: directory, window: window)
        var receipt = "Dongmen Z17: 1 station, 2 metro platform polygons. Taipei Main Z17: \(taipei), hall switch passed. Yuxin Z18 station polygon. Shahe Z18 concourse polygon. Qianmen Z19 two tram platform circles with active renderers. Shilipu Z18: outlines and rendered passages, station-detail action on offline Canvas. Beijing West Z17 \(west), two unnumbered Hujialou lines, Admiralty Z18 5/6, 7, 8, Yuen Long light rail 1–5, Xizhimen Z18 \(xizhimen)."
        if CommandLine.arguments.contains("--live-station-cell") {
            // Remove the two bundled records from this isolated QA store so only a live query can restore them.
            let online = RailwayMapStore()
            online.viewportWidth = 1000
            online.region = MKCoordinateRegion(center: Coordinate(39.94013,116.45629).location,
                span: .init(latitudeDelta: 0.002, longitudeDelta: 0.004))
            online.mapMode = .apple
            guard let target = online.stationLayoutTarget else { throw DataError.invalid("Missing online test cell") }
            let stationIDs: Set<String> = ["way/120521104","way/120521110"]
            online.layoutBase.removeAll { stationIDs.contains($0.id) }
            online.rebuildStationLayouts()
            await online.layoutWork?.value
            guard let visit = online.layoutVisits[target],
                  stationIDs.isSubset(of: visit.features.filter { $0.network == .metro && $0.kind == .platform }.map(\.id)) else {
                throw DataError.invalid("Live station query: \(online.currentLayoutStatus)")
            }
            online.mapMode = .cached
            await online.layoutWork?.value
            let saved = online.stationLayouts(in: target.bounds, zoom: 18)
            guard stationIDs.isSubset(of: saved.map(\.id)) else { throw DataError.invalid("Cached map lost live platforms") }
            online.mapMode = .apple
            await online.layoutWork?.value
            guard online.layoutVisits[target]?.date == visit.date else { throw DataError.invalid("Duplicate station request") }
            receipt += "\nLive camera query at Nongye Zhanlanguan returned both metro platforms. Cached mode and revisiting the same cell retained the result."
        }
        receipt += "\nZ13 hidden, Z14 outlines, Z15 platforms, Z16 signed Hujialou and Qingdao entrances. The switch removed the entrance dots and glyphs. Offline Canvas retained both Qingdao directions."
        try receipt
            .write(to: directory.appendingPathComponent("station-layout-check.txt"), atomically: true, encoding: .utf8)
    }

    private static func renderingRevisionCheck(_ store: RailwayMapStore, directory: URL, window: NSWindow?) async throws {
        var notes: [String] = []
        store.changeMode(.cached)
        store.goTo(AtlasPlace.presets.first { $0.name == "欧洲" }!)
        try await settle(store, seconds: 30)
        try await waitAssembly(store)
        guard store.visibleLines.count > 1000 else {
            throw DataError.invalid("European actual map data missing: \(store.visibleLines.count), \(store.onlineStatus), \(store.onlineError ?? ""), \(store.region)")
        }
        guard store.renderGroups.allSatisfy({ $0.appearance.strokes(zoom: store.displayZoom).allSatisfy { $0.width < 1.3 } }),
              !store.categoryVisible(.branch), !store.categoryVisible(.urban) else {
            throw DataError.invalid("European scale detail policy failed")
        }
        notes.append("Europe actual cached geometry: \(store.visibleLines.count) visible fragments, Z\(String(format: "%.1f", store.displayZoom)); narrow continent strokes, automatic secondary/metro suppression.")
        store.selectedTab = 1
        store.statusOffset = .zero
        store.basemapDarkness = 0.3
        try await capture("01-europe-light", directory: directory, window: window)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(400))
        try await capture("02-europe-dark", directory: directory, window: window)
        store.uiScale = 1.25
        store.panelWidth = 360
        store.statusOffset = CGSize(width: -180, height: 130)
        try await Task.sleep(for: .seconds(1))
        try await capture("03-europe-scaled-panel", directory: directory, window: window)
        store.panelVisible = false; store.statusVisible = false
        try await Task.sleep(for: .seconds(1))
        try await capture("04-europe-unobstructed", directory: directory, window: window)
        notes.append("UI at 125%, panel width 360, status moved and hidden, sidebar hidden; screenshots require visual review.")
        store.uiScale = 1; store.panelVisible = true; store.panelWidth = 320
        store.statusVisible = true; store.statusOffset = .zero
        NSApp.appearance = NSAppearance(named: .aqua)
        store.goTo(AtlasPlace.presets.first { $0.name == "南昌" }!)
        try await settle(store, seconds: 15)
        try await waitAssembly(store)
        guard store.urbanRoutes.filter({ $0.color != nil }).count >= 4 else { throw DataError.invalid("Nanchang palette missing") }
        let before = Dictionary(store.urbanRoutes.map { ($0.visibilityKey, $0.color?.hex ?? "") }, uniquingKeysWith: { a, _ in a })
        store.zoom(0.65)
        try await settle(store, seconds: 15)
        try await waitAssembly(store)
        let changed = store.urbanRoutes.filter { before[$0.visibilityKey] != nil && before[$0.visibilityKey] != $0.color?.hex }
        guard changed.isEmpty else { throw DataError.invalid("Line palette changed on zoom") }
        store.zoom(1 / 0.65)
        try await settle(store, seconds: 15)
        try await waitAssembly(store)
        try await capture("05-nanchang-consistent", directory: directory, window: window)
        notes.append("Nanchang known line colours unchanged across zoom-in/out; detail visibility independent from palette.")
        let assistant = AssistantStore()
        assistant.scope = .region; assistant.prepare(map: store)
        guard assistant.context.contains("bounds"), assistant.context.contains("loaded_segment_count") else { throw DataError.invalid("Region GPT context missing") }
        if let line = store.visibleLines.first {
            store.selection = RailwayMapStore.item(line)
            assistant.scope = .feature; assistant.prepare(map: store)
            let payload = try JSONSerialization.jsonObject(with: Data(assistant.context.utf8)) as? [String: Any]
            guard (payload?["feature"] as? [String: Any])?["id"] as? String == line.id else {
                throw DataError.invalid("Feature GPT context missing")
            }
        }
        guard let route = store.assistantRoutes.first else { throw DataError.invalid("Route GPT selection missing") }
        assistant.scope = .route; assistant.routeKey = route.id; assistant.prepare(map: store)
        guard assistant.context.contains("segments") else { throw DataError.invalid("Route GPT context missing") }
        notes.append("GPT context: selected feature, viewport, and named/related railway route verified without a paid API call.")
        let assistantWindow = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 720, height: 820),
                                       styleMask: [.titled], backing: .buffered, defer: false)
        let assistantView = NSHostingView(rootView: AtlasInterface(scale: store.uiScale) {
            AtlasAssistantView()
        }.environmentObject(store).environmentObject(assistant)
            .background(Color(nsColor: .windowBackgroundColor)))
        assistantWindow.contentView = assistantView
        assistantWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1))
        _ = try RetinaUIValidation.capture(assistantView, name: "06-gpt-context", directory: directory)
        guard assistantWindow.isVisible, store.inspectorPane == .feature else {
            throw DataError.invalid("GPT window opened without preserving the feature inspector")
        }
        assistantWindow.orderOut(nil)
        try await Task.sleep(for: .milliseconds(400))
        store.showSettings = true
        try await Task.sleep(for: .seconds(1))
        try await capture("07-settings", directory: directory, window: window)
        store.showSettings = false
        store.selection = nil
        store.basemapStyle = .satellite
        store.changeMode(.apple)
        // Test MapKit's actual satellite provider; no imagery is saved to the
        // RailwayAtlas SQLite database. This file is an explicit QA snapshot.
        let options = MKMapSnapshotter.Options()
        options.region = store.displayRegion
        options.mapType = .satellite
        options.size = CGSize(width: 1200, height: 800)
        let snapshotter = MKMapSnapshotter(options: options)
        let timeout = Task { @MainActor in
            try await Task.sleep(for: .seconds(45))
            snapshotter.cancel()
        }
        defer { timeout.cancel() }
        do {
            let snapshot = try await snapshotter.start()
            if let tiff = snapshot.image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try png.write(to: directory.appendingPathComponent("08-satellite-provider.png"))
            }
            notes.append("MapKit satellite snapshot request succeeded; screenshot must be checked for actual imagery.")
        } catch { notes.append("Satellite provider snapshot unavailable: \(error.localizedDescription)") }
        store.changeMode(.cached)
        let report = notes.joined(separator: "\n")
        try Data(report.utf8).write(to: directory.appendingPathComponent("v013-ui.txt"))
        print(report)
    }

    private static func waitAssembly(_ store: RailwayMapStore) async throws {
        for _ in 0..<100 {
            if store.assemblyTask == nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard store.assemblyTask == nil else { throw DataError.invalid("Map assembly failed to settle") }
        try await Task.sleep(for: .milliseconds(600))
    }

    private static func revisionCheck(_ store: RailwayMapStore, directory: URL, window: NSWindow?) async throws {
        let started = Date()
        store.goTo(AtlasPlace.presets.first { $0.name == "南昌" }!)
        if let index = CommandLine.arguments.firstIndex(of: "--saved-metro"),
           CommandLine.arguments.count > index + 1 {
            // Explicit, deterministic rendering QA with previously fetched
            // real OSM data; never reported as a live-network success.
            store.viewportWork?.cancel()
            store.viewportGeneration = UUID()
            store.mapMode = .offline
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            var saved = try RailwayCodec.decodeOverpass(data, bounds: MapBounds(south: 28.3, west: 115.5, north: 29.0, east: 116.3),
                                                       name: "南昌 · 实际 OSM 整线数据", sourceURL: DataEndpoint.vk.rawValue)
            saved.stations = try MetroRouteDecoder.decode(data).stations
            store.dataset = saved
            store.onlineLoading = false
            store.rebuildIndex()
            store.rebuildVisible()
        }
        var firstTrack: Double?, firstColour: Double?
        for _ in 0..<160 {
            try await Task.sleep(for: .milliseconds(500))
            if firstTrack == nil && store.activeLines.count > 100 { firstTrack = Date().timeIntervalSince(started) }
            if firstColour == nil && store.urbanRoutes.filter({ $0.color != nil }).count >= 4 {
                firstColour = Date().timeIntervalSince(started)
            }
            if !store.onlineLoading { break }
        }
        let isSaved = CommandLine.arguments.contains("--saved-metro")
        var notes = ["Nanchang \(isSaved ? "saved real geometry (not live)" : "live"): first tracks \(firstTrack.map { String(format: "%.1fs", $0) } ?? "unavailable"), first 4 coloured lines \(firstColour.map { String(format: "%.1fs", $0) } ?? "unavailable").",
                     "Viewport \(store.tilesReady)/\(store.tilesExpected), \(store.onlineStations.count) station objects, \(store.onlineError ?? "no error")."]
        let missing = store.activeLines.filter { $0.category == .urban && $0.appearance.colors.isEmpty }
        notes.append("Urban segments without a known colour: \(missing.count); names: \(Set(missing.map(\.name)).sorted().prefix(12).joined(separator: ", ")).")
        store.selectedTab = 1
        store.dimsBasemap = true
        try await Task.sleep(for: .seconds(1))
        try await capture("01-nanchang-apple-dimmed", directory: directory, window: window)
        guard firstColour != nil else { throw DataError.invalid(notes.joined(separator: "\n")) }
        let p = Coordinate(28.6266186, 115.7882702)
        guard MapAlignment.distance(p, store.alignment.display(p)) > 500 else {
            throw DataError.invalid("Bundled coordinate mask did not load")
        }
        if !isSaved {
            store.changeMode(.cached)
            try await settle(store, seconds: 10)
        }
        try await capture("02-nanchang-cache-colours", directory: directory, window: window)
        guard let route = store.urbanRoutes.first else { throw DataError.invalid("No cached routes") }
        let before = store.visibleLines.count
        store.hiddenRoutes.insert(route.visibilityKey)
        guard store.visibleLines.count < before,
              store.visibleLines.allSatisfy({ !($0.routes ?? []).contains { $0.visibilityKey == route.visibilityKey } }) else {
            throw DataError.invalid("Per-route switch did not hide route geometry")
        }
        notes.append("Per-route switch removed \(before - store.visibleLines.count) fragments; no visible fragment retains hidden line.")
        try await capture("03-single-line-hidden", directory: directory, window: window)
        store.hiddenRoutes = []
        store.categories.remove(.speed350)
        guard !store.visibleLines.contains(where: { $0.category == .speed350 }) else { throw DataError.invalid("Speed switch failed") }
        store.categories = Set(RailCategory.allCases)
        store.showsMetroColors = false
        guard store.renderGroups.allSatisfy({ $0.appearance.colors.isEmpty }) else { throw DataError.invalid("Colour switch failed") }
        store.showsMetroColors = true
        if isSaved {
            store.region.span.latitudeDelta *= 0.3
            store.region.span.longitudeDelta *= 0.3
        } else {
            store.zoom(0.3)
            try await settle(store, seconds: 10)
        }
        try await capture("04-close-stations", directory: directory, window: window)
        if let line = store.visibleLines.first(where: { $0.tags["operator"] != nil }) {
            store.selection = RailwayMapStore.item(line)
            try await Task.sleep(for: .milliseconds(300))
            try await capture("05-metadata", directory: directory, window: window)
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(300))
        try await capture("06-dark", directory: directory, window: window)
        try await store.tileRepository.exportCache(to: directory.appendingPathComponent("Nanchang.railcache"))
        notes.append("Speed, colour, cached mode and bundled alignment checks passed. MapKit Metal capture requires permission; cached Canvas screenshots are available.")
        let report = notes.joined(separator: "\n")
        try Data(report.utf8).write(to: directory.appendingPathComponent("ui-smoke.txt"))
        print(report)
    }

    private static func settle(_ store: RailwayMapStore, seconds: Int) async throws {
        try await Task.sleep(for: .seconds(2))
        for _ in 0..<seconds {
            if !store.onlineLoading && !store.metroLoading { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw DataError.invalid("Viewport loading exceeded QA deadline: \(store.onlineStatus)")
    }

    enum CaptureMethod: String {
        case compositor
        case viewSnapshot
    }

    @discardableResult
    static func capture(_ name: String, directory: URL, window: NSWindow?) async throws -> CaptureMethod {
        let window = window?.attachedSheet ?? window
        // Metal-backed MapKit cannot be captured by NSView.cacheDisplay.
        // Prefer the compositor for MapKit. A locked or headless session may
        // expose the window but decline capture; retain the view snapshot then.
        if let window {
            let content: SCShareableContent?
            if #available(macOS 14.4, *) {
                content = try? await SCShareableContent.currentProcess
            } else if CGPreflightScreenCaptureAccess() {
                content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            } else {
                content = nil
            }
            if let target = content?.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) {
                let configuration = SCStreamConfiguration()
                configuration.width = Int(target.frame.width * window.backingScaleFactor)
                configuration.height = Int(target.frame.height * window.backingScaleFactor)
                configuration.showsCursor = false
                if let image = try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration),
                   let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    try data.write(to: directory.appendingPathComponent("\(name).png"))
                    return .compositor
                }
            }
        }
        guard let view = window?.contentView,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw DataError.invalid("No visible app window")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        guard let data = image.representation(using: .png, properties: [:]) else {
            throw DataError.invalid("Window capture failed")
        }
        try data.write(to: directory.appendingPathComponent("\(name).png"))
        return .viewSnapshot
    }
}
#endif
