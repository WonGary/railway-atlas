import Foundation
import RailwayCore

enum NationalDirectoryPins {
    private struct EntryFile: Decodable {
        struct Row: Decodable { let n:String, p:[Double], k:String, r:String }
        let schema:Int, edition:String, rows:[Row]
    }
    private struct Edition: Decodable { let edition:String }
    static let all: [RailStation] = {
        let bundled = Bundle.main.url(
            forResource: "map-points",
            withExtension: "json",
            subdirectory: "station-directory"
        )
        #if ATLAS_STANDALONE_MAC
        let candidates = [bundled].compactMap { $0 }
        #else
        let checkout = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidates = [
            bundled,
            checkout.appendingPathComponent("Web/station-directory/map-points.json")
        ].compactMap { $0 }
        #endif

        for file in candidates {
            guard let data = try? Data(contentsOf: file),
                  let pins = try? JSONDecoder().decode([RailStation].self, from: data) else {
                continue
            }
            let root=file.deletingLastPathComponent()
            guard let summary=try? JSONDecoder().decode(Edition.self,from:Data(contentsOf:root.appendingPathComponent("overviews/index.json"))),
                  let extra=try? JSONDecoder().decode(EntryFile.self,from:Data(contentsOf:root.appendingPathComponent("line-entry-pins.json"))),
                  extra.schema==1,extra.edition==summary.edition else { return pins }
            var seen=Set(pins.map(\.name))
            let entries:[RailStation]=extra.rows.compactMap { row in
                guard row.p.count==2,!row.n.isEmpty,seen.insert(row.n).inserted else { return nil }
                let p=Coordinate(row.p[0],row.p[1]);guard p.isValid else {return nil}
                let source=row.r.hasPrefix("Q") ? "Wikidata: \(row.r)" : "OpenStreetMap: \(row.r)"
                return RailStation(id:"line-entry:"+row.n,name:row.n,coordinate:p,
                                   tags:["railway":row.k,"source":source,"atlas:stationRef":row.r,"atlas:directoryEntry":"yes"])
            }
            return pins+entries
        }
        return []
    }()

    static let byName = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
}

#if os(macOS)
import AppKit
import MapKit
import SwiftUI
import WebKit

struct StationInspectorBoard: View {
    let name: String
    @EnvironmentObject private var map: RailwayMapStore
    @Environment(\.openWindow) private var openWindow
    @State private var online = false
    @State private var localRevision = 0
    @State private var message: String?
    @State private var focusedLine: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("车站资料", selection: $online) {
                Text("线路与车次").tag(false)
                Text("原站查询").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if let link = PostcardRouteShare.place(name,type:"station") {
                ShareLink("分享车站地图", item:link).font(.caption)
            }
            if online {
                StationDirectoryView(name: name, inline: true).frame(height: 465)
            } else {
                StationInspectorWeb(name: name, revision: localRevision, sizing:map.sizing, zoom:map.uiScale, action: handle, report: { message = $0 })
                    .frame(maxWidth: .infinity).frame(height: 465)
                Button("读取本机时刻库与列车径路") { endLine(); localRevision += 1 }
                    .accessibilityIdentifier("station-load-local-library")
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }.accessibilityIdentifier("geo-station-directory")
        .onDisappear { endLine() }
        .onChange(of: online) { _, _ in endLine() }
    }
    private func endLine(_ title: String? = nil) {
        guard let focusedLine, title == nil || title == focusedLine else { return }
        if map.lineFocus?.directory == true, map.lineFocus?.inspectionOwner == nil, map.lineFocus?.title == focusedLine {
            map.clearLineFocus()
        }
        self.focusedLine = nil
    }

    private func handle(_ event: StationBoardAction) async throws -> String {
        if event.mode == "line" {
            if let title = event.line, let names = event.names {
                focusedLine = title
                map.focusDirectoryLine(title, names: Array(names.prefix(1000)), fit: event.fit == true, serviceDay:event.date)
            }
            return ""
        }
        if event.mode == "endLine" {
            endLine(event.line)
            return ""
        }
        guard ["journey","postcard"].contains(event.mode),let number=event.train, let date=event.date, let stops=event.stops,
              let from=event.from, let to=event.to, from >= 0, from < to, to < stops.count else { throw DataError.invalid("车次区间或时刻不完整") }
        let model=map.journeyWorkspace
        var timetable=RailTimetable(id:event.trip.map { "national:\($0):\(date)" } ?? "board:\(number):\(date):\(stops[0].station)",train:number,serviceDate:date,
            source:.init(title:"车站排图",url:"https://github.com/wensimehrp/chinese-railway-gtfs",retrievedOn:date),stops:stops)
        timetable.routing = event.routing
        if let id=event.serviceID {
            guard event.trip==nil,event.routing==nil,let library=model.library.lulu,library.edition==event.edition,
                  let service=library.services.first(where:{$0.id==id}),service.train==number,
                  service.stops.elementsEqual(stops,by:{$0.sameCall(as:$1)}) else {
                throw DataError.invalid("本机时刻库和站卡不一致，请重新读取本机时刻库。")
            }
            timetable=try library.timetable(service,on:date)
        }
        try timetable.validate()
        await model.load()
        let draft = try PassportActivity.segment(timetable, indices: from...to)
        if event.mode=="postcard" {
            model.postcardDraft=draft; model.tab = .postcard
            AtlasWorkspaceMode.show(.experiences)
        } else if event.mode=="journey" {
            let section = try timetable.passengerSection(indices: from...to)
            let route: RailTrackJourney
            if let trip = event.trip, event.routing == nil {
                let result = try await NationalJourneyPaths.shared.relaySection(train: number,
                    origin: date, trip: trip, indices: from...to)
                guard result.0.stops.elementsEqual(section.stops, by: { $0.sameCall(as: $1) }) else {
                    throw DataError.invalid("站表与径路库的停站不一致")
                }
                route = result.1
            } else {
                route = try await model.passengerRoute(draft)
            }
            try map.journeyPlayer.start(section,route:route)
            AtlasWorkspaceMode.show(.map)
            openWindow(id:"main-map")
        }
        message=nil
        return event.mode=="postcard" ? "已打开明信片" : "已开始播放 "+number
    }
}

struct StationBoardAction: Decodable {
    var mode: String
    var serviceID:Int?, edition:String?
    var line: String?, fit: Bool?
    var train: String?, date: String?, station: String?, names: [String]?, stops: [RailTimetable.Stop]?
    var from: Int?, to: Int?, trip: String?, routing: LuluRoutePlan?
}

struct StationInspectorWeb: NSViewRepresentable {
    let name: String
    let revision: Int
    let sizing:InterfaceSizing
    let zoom:Double
    let action: @MainActor (StationBoardAction) async throws -> String
    let report: (String?) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        var selection: String
        var revision = 0
        var ready = false
        var request: Task<Void, Never>?
        let report: (String?) -> Void
        let action: @MainActor (StationBoardAction) async throws -> String
        let page: URL?
        var sizing:InterfaceSizing
        var zoom:Double
        func updateSize(_ view:WKWebView) {
            let font=sizing.font(zoom),button=sizing.controls(zoom)
            view.evaluateJavaScript("""
                document.documentElement.style.fontSize='\(13*font)px';
                document.documentElement.style.setProperty('--board-controls','\(button)');
                """)
        }

        init(_ parent: StationInspectorWeb) {
            sizing=parent.sizing;zoom=parent.zoom
            selection = parent.name
            report = parent.report
            action = parent.action
            #if ATLAS_STANDALONE_MAC
            page = Bundle.main.url(forResource: "native", withExtension: "html", subdirectory: "station-directory")
            #else
            // The release installer and Xcode copy the same web assets. In a SwiftPM
            // development checkout the original directory can be used directly.
            let checkout = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            page = Bundle.main.url(forResource: "native", withExtension: "html", subdirectory: "station-directory")
                ?? [checkout.appendingPathComponent("Web/station-directory/native.html")].first {
                    FileManager.default.fileExists(atPath: $0.path)
                }
            #endif
        }
        func userContentController(_ controller: WKUserContentController, didReceive msg: WKScriptMessage,
                                   replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
            guard msg.frameInfo.isMainFrame, msg.frameInfo.request.url?.standardizedFileURL==page?.standardizedFileURL,
                  JSONSerialization.isValidJSONObject(msg.body), let data=try? JSONSerialization.data(withJSONObject:msg.body),
                  data.count<150_000, let event=try? JSONDecoder().decode(StationBoardAction.self,from:data) else {
                replyHandler(nil,"站卡无法读取这份车次资料，请重新载入站表。")
                return
            }
            Task { @MainActor in
                do {replyHandler(try await action(event),nil)}
                catch {replyHandler(nil,error.localizedDescription)}
            }
        }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            updateSize(view)
            render(view)
        }
        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report("站表未能打开：\(error.localizedDescription)")
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if url.isFileURL, url.standardizedFileURL == page?.standardizedFileURL { return .allow }
            if action.navigationType == .linkActivated, ["http","https"].contains(url.scheme),
               ["cnrail.geogv.org","github.com","creativecommons.org","www.openstreetmap.org"].contains(url.host) {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }
        func render(_ view: WKWebView) {
            guard ready else { return }
            request?.cancel()
            let station = RailJourneyMatcher.normalized(selection), useLibrary = revision > 0
            request = Task { @MainActor [weak self, weak view] in
                guard let self, let view else { return }
                do {
                    var args: [String: Any] = ["name":station, "archive":NSNull()]
                    if useLibrary {
                        let text = try await Task.detached(priority: .userInitiated) { try Self.readLibrary() }.value
                        args["archive"] = text
                    }
                    try Task.checkCancellation()
                    _ = try await view.callAsyncJavaScript("nativeStation(name, archive);", arguments: args, in: nil, contentWorld: .page)
                    if !Task.isCancelled { report(nil) }
                } catch {
                    if !Task.isCancelled { report(error.localizedDescription) }
                }
            }
        }
        nonisolated private static func readLibrary() throws -> String {
            let args = CommandLine.arguments
            let directory: URL
            if let i = args.firstIndex(of: "--ui-smoke"), args.indices.contains(i+1) {
                directory = URL(fileURLWithPath: args[i+1]).appendingPathComponent("experiences/TimetableLibrary")
            } else {
                directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: false).appendingPathComponent("RailwayAtlas/Experiences/TimetableLibrary")
            }
            for file in ["lulutong.json","library.json"] {
                let url = directory.appendingPathComponent(file)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 80_000_000 else {
                    throw DataError.invalid("本机时刻库超过 80 MB。")
                }
                return try String(contentsOf: url, encoding: .utf8)
            }
            throw DataError.invalid("请先在「铁道漫游 → 沿线旅行」同步或导入时刻库。")
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.addScriptMessageHandler(context.coordinator,contentWorld:.page,name:"stationAction")
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.setAccessibilityIdentifier("station-inspector-web")
        if let url = context.coordinator.page {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent().deletingLastPathComponent())
        } else {
            Task { @MainActor in report("安装包缺少车站资料。") }
        }
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let c = context.coordinator
        if c.sizing != sizing || c.zoom != zoom {
            c.sizing=sizing;c.zoom=zoom
            if c.ready{c.updateSize(view)}
        }
        guard c.selection != name || c.revision != revision else { return }
        c.selection = name; c.revision = revision
        c.render(view)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.request?.cancel()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"stationAction")
        view.navigationDelegate = nil
        view.stopLoading()
    }
}
#endif
