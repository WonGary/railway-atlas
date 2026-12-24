import ImageIO
import MapKit
import RailwayCore
import WebKit

/// Render one transparent MapLibre symbol layer over the whole viewport. MapKit
/// anchors the resulting Retina image below the app's tracks and annotations.
/// No provider's base map is loaded by the label renderer.
@MainActor
final class SatellitePlaceLabels: NSObject, WKScriptMessageHandler {
    private(set) var source: SatelliteLabelSource?
    private(set) var prefersChinese = false
    private var labelScale = 1.0
    private(set) var frame: SatelliteLabelFrame?
    private(set) var namesCount = 0
    private(set) var countryCount = 0
    private(set) var borderNames:[String] = []
    private(set) var roadNames: [String] = []
    private(set) var lastError: String?
    private weak var map: MKMapView?
    private var alignment = MapAlignment.wgs84
    private var page: WKWebView?
    private var ready = false
    private var serial = 0
    private var work: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var requestedRect = MKMapRect.null
    private var requestedSize = CGSize.zero
    private var requestedScale: CGFloat = 0
    var heading: CGVector? {
        didSet {
            if let oldValue,let heading,oldValue.dx*heading.dx+oldValue.dy*heading.dy < 0.3 {
                requestedRect = .null
                serial += 1
            }
        }
    }
    private var submitted = Date.distantPast
    private var renderedRect = MKMapRect.null

    // WKUserContentController retains its handler.
    private final class Receiver: NSObject, WKScriptMessageHandler {
        weak var target: SatellitePlaceLabels?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    func configure(source next: SatelliteLabelSource?, prefersChinese newPreference: Bool,
                   alignment newAlignment: MapAlignment, map: MKMapView, labelScale newScale:Double = 1) {
        if labelScale != newScale {
            labelScale = newScale
            // Keep the previous overlay visible until its replacement is ready.
            renderedRect = .null
            requestedRect = .null
            serial += 1
        }
        guard source != next || (next != nil && (alignment != newAlignment || prefersChinese != newPreference || self.map !== map)) else {
            if next != nil { visibleRegionChanged(map) }
            return
        }
        work?.cancel(); work = nil
        retry?.cancel(); retry = nil
        if let frame { self.map?.removeOverlay(frame) }
        frame = nil
        requestedRect = .null
        renderedRect = .null
        serial += 1
        namesCount = 0
        roadNames = []
        lastError = nil
        source = next
        prefersChinese = newPreference
        alignment = newAlignment
        self.map = map
        guard next != nil else { page = nil; ready = false; return }
        if page == nil { startPage() }
        visibleRegionChanged(map)
    }

    // The WK page requests only data files named by the bundled digest index.
    private final class CellReader:NSObject,WKScriptMessageHandlerWithReply {
        func userContentController(_ controller:WKUserContentController, didReceive message:WKScriptMessage,
                                   replyHandler:@escaping @MainActor @Sendable (Any?,String?)->Void) {
            guard message.frameInfo.isMainFrame,let name=message.body as? String,
                  name.range(of:#"^[0-9]{1,2}-[0-9]{1,2}-[a-f0-9]{16}\.json$"#,options:.regularExpression) != nil,
                  let file=Bundle.main.url(forResource:name,withExtension:nil,subdirectory:"frontiers") else {
                replyHandler(nil,"无对应边界分块");return
            }
            Task { @MainActor in
                let source=await Task.detached(priority:.utility){try? String(contentsOf:file,encoding:.utf8)}.value
                replyHandler(source,source==nil ? "边界分块读取失败":nil)
            }
        }
    }

    private func startPage() {
        let path = "Resources/SatelliteLabels"
        var file = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: path)
        #if SWIFT_PACKAGE
        if file == nil { file = Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: path) }
        #endif
        guard let file else { lastError = "地名样式资源缺失"; return }
        let configuration = WKWebViewConfiguration()
        configuration.preferences.inactiveSchedulingPolicy = .none
        let resources = file.deletingLastPathComponent().deletingLastPathComponent()
        guard let json = try? String(contentsOf: resources.appendingPathComponent("satellite-context.json"), encoding: .utf8) else {
            lastError = "卫星地名资料缺失"; return
        }
        configuration.userContentController.addUserScript(WKUserScript(
            source: "globalThis.atlasSatelliteContext=" + json, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.addScriptMessageHandler(CellReader(), contentWorld:.page, name:"atlasFrontier")
        let receiver = Receiver()
        receiver.target = self
        configuration.userContentController.add(receiver, name: "satelliteLabels")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 512, height: 512), configuration: configuration)
        web.navigationDelegate = self
        page = web
        web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    }

    func visibleRegionChanged(_ map: MKMapView) {
        guard ready, source != nil, work == nil, self.map === map else { return }
        work = Task { @MainActor [weak self, weak map] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self, let map else { return }
            self.work = nil
            self.render(map)
        }
    }

    private func render(_ map: MKMapView) {
        guard let page, let source else { return }
        var rect = map.visibleMapRect
        var size = CGSize(width: map.bounds.width.rounded(), height: map.bounds.height.rounded())
        #if os(macOS)
        let scale = map.window?.backingScaleFactor ?? 1
        #else
        let scale = map.traitCollection.displayScale
        #endif
        if let heading, size.width>1, size.height>1, rect.width>0 {
            // Keep map scale fixed and put extra pixels on the leading side.
            // Avoid invalidating an in-flight WK snapshot on every display tick.
            let unit=rect.width/size.width
            if frame != nil, !requestedRect.isNull, requestedScale==scale, requestedRect.contains(rect),
               abs(requestedRect.width/requestedSize.width/unit-1)<0.002 {return}
            if !requestedRect.isNull, !MKMapRectEqualToRect(renderedRect,requestedRect),
               requestedRect.intersects(rect), Date().timeIntervalSince(submitted)<1.9 {return}
            let pixels=size.width*size.height*scale*scale
            let budget=min(1.0,max(0,9_000_000/pixels-1))
            let dx=(heading.dx*size.width*budget*0.65).rounded()
            let dy=(heading.dy*size.height*budget*0.65).rounded()
            let backX=(size.width*0.05*budget).rounded(),backY=(size.height*0.05*budget).rounded()
            rect=rect.union(rect.offsetBy(dx:dx*unit,dy:dy*unit)).insetBy(dx:-backX*unit,dy:-backY*unit)
            size.width+=abs(dx)+2*backX;size.height+=abs(dy)+2*backY
        }
        guard size.width >= 2, size.height >= 2, !rect.isNull, rect.width > 0, rect.height > 0,
              !MKMapRectEqualToRect(rect, requestedRect) || size != requestedSize || scale != requestedScale else { return }
        // Both views are flat, north-up Web Mercator. Over a GCJ imagery viewport
        // use its WGS84 centre. At street scale the residual change across one
        // viewport is small; at small scales the entire offset is subpixel.
        let displayed = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        let center = alignment.original(Coordinate(displayed.latitude, displayed.longitude))
        let zoom = log2(MKMapRect.world.width * size.width / (512 * rect.width))
        guard zoom.isFinite, center.latitude.isFinite, center.longitude.isFinite else { return }
        serial += 1
        let revision = serial
        submitted = Date()
        requestedRect = rect
        requestedSize = size
        requestedScale = scale
        let request: [String: Any] = ["source": source.rawValue, "prefersChinese": prefersChinese, "labelScale":labelScale,
            "width": size.width, "height": size.height,
            "center": [center.longitude, center.latitude], "zoom": zoom, "scale": min(2, max(1, scale)), "revision": revision]
        page.callAsyncJavaScript("window.renderLabels(request)", arguments: ["request": request], in: nil, in: .page) {
            [weak self] result in
            if case let .failure(error) = result, self?.serial == revision { self?.lastError = error.localizedDescription }
        }
        retry?.cancel()
        retry = Task { @MainActor [weak self, weak map] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, let self, let map, self.serial == revision else { return }
            self.requestedRect = .null
            self.visibleRegionChanged(map)
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === page, message.frameInfo.isMainFrame, let map, source != nil,
              let data = message.body as? [String: Any] else { return }
        if data["ready"] as? Bool == true { ready = true; visibleRegionChanged(map); return }
        if let error = data["error"] as? String { lastError = error; return }
        guard data["revision"] as? Int == serial, let encoded = data["png"] as? String,
              encoded.utf8.count < 24_000_000, let bytes = Data(base64Encoded: encoded),
              let decoder = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(decoder, 0, nil) else { return }
        countryCount = data["countries"] as? Int ?? 0
        borderNames = data["pairs"] as? [String] ?? []
        namesCount = data["count"] as? Int ?? 0
        roadNames = data["roads"] as? [String] ?? []
        if lastError == nil || namesCount > 0 { retry?.cancel(); retry = nil }
        if namesCount > 0 { lastError = nil }
        let previous = frame
        let next = SatelliteLabelFrame(rect: requestedRect, image: image)
        frame = next
        renderedRect = requestedRect
        // The opaque satellite tiles live at the bottom of aboveLabels. The
        // remaining overlays (shade, railway geometry, and focus) stay above.
        if let base = map.overlays(in: .aboveLabels).first(where: { $0 is BasemapTileOverlay }) {
            map.insertOverlay(next, above: base)
        } else {
            map.insertOverlay(next, at: 0, level: .aboveLabels)
        }
        if let previous { map.removeOverlay(previous) }
    }

    func hasFrame(for map: MKMapView) -> Bool { frame != nil && MKMapRectEqualToRect(renderedRect, map.visibleMapRect) }
}

extension SatellitePlaceLabels: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === page, source != nil else { return }
        ready = false
        requestedRect = .null
        webView.reload()
    }
}

final class SatelliteLabelFrame: NSObject, MKOverlay {
    let boundingMapRect: MKMapRect
    let coordinate: CLLocationCoordinate2D
    let image: CGImage

    init(rect: MKMapRect, image: CGImage) {
        boundingMapRect = rect
        coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        self.image = image
    }
}

final class SatelliteLabelRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let frame = overlay as? SatelliteLabelFrame else { return }
        let dest = rect(for: frame.boundingMapRect)
        context.saveGState()
        context.translateBy(x: dest.minX, y: dest.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(frame.image, in: CGRect(origin: .zero, size: dest.size))
        context.restoreGState()
    }
}
