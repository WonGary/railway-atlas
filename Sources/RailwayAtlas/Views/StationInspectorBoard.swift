import Foundation
import RailwayCore

enum NationalDirectoryPins {
    static let all: [RailStation] = {
        let bundled = Bundle.main.url(
            forResource: "map-points",
            withExtension: "json",
            subdirectory: "station-directory"
        )
        let checkout = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidates = [
            bundled,
            checkout.appendingPathComponent("Web/station-directory/map-points.json")
        ].compactMap { $0 }

        for file in candidates {
            guard let data = try? Data(contentsOf: file),
                  let pins = try? JSONDecoder().decode([RailStation].self, from: data) else {
                continue
            }
            return pins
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
                StationInspectorWeb(name: name, revision: localRevision, action: handle, report: { message = $0 })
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

    private func handle(_ event: StationBoardAction) {
        if event.mode == "line" {
            if let title = event.line, let names = event.names {
                focusedLine = title
                map.focusDirectoryLine(title, names: Array(names.prefix(1000)), fit: event.fit == true)
            }
            return
        }
        if event.mode == "endLine" {
            endLine(event.line)
            return
        }
        guard let number=event.train, let date=event.date, let stops=event.stops,
              let from=event.from, let to=event.to, from >= 0, from < to, to < stops.count else { return }
        let model=map.journeyWorkspace
        var timetable=RailTimetable(id:event.trip.map { "national:\($0):\(date)" } ?? "board:\(number):\(date):\(stops[0].station)",train:number,serviceDate:date,
            source:.init(title:"车站排图",url:"https://github.com/wensimehrp/chinese-railway-gtfs",retrievedOn:date),stops:stops)
        timetable.routing = event.routing
        Task { @MainActor in
            do {
                try timetable.validate()
                let section = try timetable.passengerSection(indices: from...to)
                await model.load()
                var draft = section.draftJourney
                draft.timetable = timetable
                if event.mode=="postcard" {
                    model.postcardDraft=draft; model.tab = .postcard
                    AtlasWorkspaceMode.show(.experiences)
                } else if event.mode=="journey" {
                    let route: RailTrackJourney
                    if let trip = event.trip, event.routing == nil {
                        let result = try await NationalJourneyPaths.shared.relaySection(train: number,
                            origin: date, trip: trip, indices: from...to)
                        guard result.0.stops == section.stops else { throw DataError.invalid("站表与径路库的停站不一致") }
                        route = result.1
                    } else {
                        route = try await model.passengerRoute(draft)
                    }
                    try map.journeyPlayer.start(section,route:route)
                    AtlasWorkspaceMode.show(.map)
                    openWindow(id:"main-map")
                }
                message=nil
            } catch { message=error.localizedDescription }
        }
    }
}

struct StationBoardAction: Decodable {
    var mode: String
    var line: String?, fit: Bool?
    var train: String?, date: String?, station: String?, names: [String]?, stops: [RailTimetable.Stop]?
    var from: Int?, to: Int?, trip: String?, routing: LuluRoutePlan?
}

struct StationInspectorWeb: NSViewRepresentable {
    let name: String
    let revision: Int
    var action: (StationBoardAction) -> Void = { _ in }
    let report: (String?) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var selection: String
        var revision = 0
        var ready = false
        var request: Task<Void, Never>?
        let report: (String?) -> Void
        let action: (StationBoardAction) -> Void
        let page: URL?

        init(_ parent: StationInspectorWeb) {
            selection = parent.name
            report = parent.report
            action = parent.action
            // The release installer and Xcode copy the same web assets. In a SwiftPM
            // development checkout the original directory can be used directly.
            let checkout = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            page = Bundle.main.url(forResource: "native", withExtension: "html", subdirectory: "station-directory")
                ?? [checkout.appendingPathComponent("Web/station-directory/native.html")].first {
                    FileManager.default.fileExists(atPath: $0.path)
                }
        }
        func userContentController(_ controller: WKUserContentController, didReceive msg: WKScriptMessage) {
            guard msg.frameInfo.isMainFrame, msg.frameInfo.request.url?.standardizedFileURL==page?.standardizedFileURL,
                  JSONSerialization.isValidJSONObject(msg.body), let data=try? JSONSerialization.data(withJSONObject:msg.body),
                  data.count<150_000, let event=try? JSONDecoder().decode(StationBoardAction.self,from:data) else { return }
            action(event)
        }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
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
        config.userContentController.add(context.coordinator,name:"stationAction")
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
