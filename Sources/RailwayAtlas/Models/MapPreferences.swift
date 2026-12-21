import Foundation
import MapKit
import Network
import RailwayCore
import SwiftUI

enum BasemapStyle: String, CaseIterable, Identifiable {
    case standard, satellite, hybrid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: "标准地图"
        case .satellite: "仅卫星影像"
        case .hybrid: "卫星与地名"
        }
    }
    var mapType: MKMapType {
        switch self {
        case .standard: .standard
        case .satellite: .satellite
        case .hybrid: .hybrid
        }
    }
}

extension SatelliteLabelSource {
    var title: String {
        switch self {
        case .automatic: "自动"
        case .openFreeMap: "OpenFreeMap · Liberty"
        case .versaTiles: "VersaTiles"
        }
    }
}

enum BasemapSource: String, CaseIterable, Identifiable {
    case apple
    case esri
    case gaode
    case openStreetMap
    case openFreeMap
    case versaTiles
    case custom

    var id: String { rawValue }

    static let esriImagery = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"

    var title: String {
        switch self {
        case .apple: "Apple 地图"
        case .esri: "Esri World Imagery"
        case .gaode: "高德地图"
        case .openStreetMap: "OpenStreetMap"
        case .openFreeMap: "OpenFreeMap · 矢量"
        case .versaTiles: "VersaTiles · 矢量"
        case .custom: "自定义栅格瓦片"
        }
    }

    var detail: String {
        switch self {
        case .apple: "MapKit 原生底图"
        case .esri: "全球卫星与航空影像"
        case .gaode: "高德公开栅格瓦片"
        case .openStreetMap: "OSM 标准栅格地图"
        case .openFreeMap, .versaTiles: "街道、建筑和中文地名"
        case .custom: "填写带 {z}、{x}、{y} 的 HTTPS 地址"
        }
    }

    var defaultAlignment: MapAlignment {
        switch self {
        case .esri, .openStreetMap, .openFreeMap, .versaTiles, .custom: .wgs84
        case .apple: .mainlandGCJ
        case .gaode: .mainlandOnlyGCJ
        }
    }

    var attributionTitle: String {
        switch self {
        case .apple: "Apple 地图"
        case .esri: "Esri, Vantor, Earthstar Geographics, and the GIS User Community"
        case .gaode: "高德地图"
        case .openStreetMap: "© OpenStreetMap contributors"
        case .openFreeMap: "OpenFreeMap"
        case .versaTiles: "VersaTiles"
        case .custom: "自定义底图"
        }
    }

    var attributionURL: URL? {
        switch self {
        case .apple: URL(string: "https://www.apple.com/maps/")
        case .esri: URL(string: "https://www.arcgis.com/home/item.html?id=10df2279f9684e4a9f6a7f08febac2a9")
        case .gaode: URL(string: "https://lbs.amap.com/")
        case .openStreetMap: URL(string: "https://www.openstreetmap.org/copyright")
        case .openFreeMap: URL(string:"https://openfreemap.org/")
        case .versaTiles: URL(string:"https://versatiles.org/")
        case .custom: nil
        }
    }

    var isVector: Bool { self == .openFreeMap || self == .versaTiles }
    static let standardChoices: [BasemapSource] = [.apple, .gaode, .openStreetMap, .versaTiles, .openFreeMap, .custom]
    static let satelliteChoices: [BasemapSource] = [.esri, .apple, .gaode, .custom]

    func template(for style: BasemapStyle, customStandard: String, customSatellite: String) -> String? {
        switch self {
        case .apple, .openFreeMap, .versaTiles:
            return nil
        case .esri:
            return style == .standard ? nil : Self.esriImagery
        case .gaode:
            switch style {
            case .standard:
                return "https://webrd01.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=7&x={x}&y={y}&z={z}"
            case .satellite, .hybrid:
                return "https://webst01.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=6&x={x}&y={y}&z={z}"
            }
        case .openStreetMap:
            guard style == .standard else { return nil }
            return "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
        case .custom:
            let value = style == .standard ? customStandard : customSatellite
            return Self.validatedTemplate(value)
        }
    }

    static func validatedTemplate(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return AtlasConfiguration.validStreetTemplate(value) ? value : nil
    }
}

/// The image determines the datum of its *own* labels, independently of the
/// railway overlay's alignment preference. Unknown custom grids can be set manually.
struct SatelliteLayers: Equatable {
    let nativeType: MKMapType
    let externalImagery: Bool
    let labelDatum: MapAlignment?

    init(_ source: BasemapSource, _ style: BasemapStyle, _ template: String?, customDatum: MapAlignment) {
        externalImagery = style != .standard && template != nil
        nativeType = externalImagery ? .satellite : style == .standard ? .standard : style.mapType
        guard externalImagery, style == .hybrid else { labelDatum = nil; return }
        if source == .custom {
            labelDatum = template == BasemapSource.esriImagery ? .wgs84 : customDatum
        } else { labelDatum = source.defaultAlignment }
    }
}

@MainActor
final class Connectivity: ObservableObject {
    @Published var available = true
    @Published private(set) var checkedPath = false
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in self?.available = available; self?.checkedPath = true }
        }
        monitor.start(queue: DispatchQueue(label: "app.railwayatlas.connectivity"))
    }
}

/// Overall zoom stays compatible with earlier profiles. Ratios tune each group
/// independently, without changing display density, map zoom or exported images.
struct InterfaceSizing: Equatable, Sendable {
    var fontScale=1.0, buttonScale=1.0, panelScale=1.0, spacingScale=1.0
    var assistantFontScale = 1.0, satelliteLabelScale = 1.0
    var stationLabelScale=1.0, transitLabelScale=1.0, highlightLabelScale=1.0, platformLabelScale=1.0, stationLabelDensity=1.0
    static let compact = Self(fontScale:1.20, buttonScale:0.80, panelScale:0.95, spacingScale:0.75,
                              assistantFontScale:1.30, satelliteLabelScale:1.25,
                              stationLabelScale:1.3, transitLabelScale:1.15, highlightLabelScale:1.35, platformLabelScale:1.2, stationLabelDensity:1)
    func station(_ kind:StationKind, highlighted:Bool, base:Double)->Double {
        let transit = kind == .metro || kind == .tram || kind == .interchange
        return base * (highlighted ? highlightLabelScale : transit ? transitLabelScale : stationLabelScale)
    }
    func assistant(_ base:Double) -> Double { min(2.4, max(0.70,base * assistantFontScale)) }
    static let presets:[(String,Self)] = [
        ("超小",.init(fontScale:0.85,buttonScale:0.75,panelScale:0.80,spacingScale:0.65,assistantFontScale:0.85)),
        ("小",.init(fontScale:0.95,buttonScale:0.85,panelScale:0.90,spacingScale:0.80,assistantFontScale:0.95)),
        ("中",.init()),
        ("大",.init(fontScale:1.15,buttonScale:1.10,panelScale:1.10,spacingScale:1.10,assistantFontScale:1.15)),
        ("超大",.init(fontScale:1.30,buttonScale:1.20,panelScale:1.25,spacingScale:1.20,assistantFontScale:1.30)),
        ("大字紧凑",.compact)
    ]
    func font(_ base: Double) -> Double { min(2, max(0.70,base * fontScale)) }
    func controls(_ base: Double) -> Double { min(1.7,max(0.65,base * buttonScale)) }
    func panels(_ base: Double) -> Double { min(1.6,max(0.75,base * panelScale)) }
    func spacing(_ base: Double) -> Double { min(1.8,max(0.55,base * spacingScale)) }
}
private struct InterfaceSizingKey: EnvironmentKey {
    static let defaultValue = InterfaceSizing()
}
extension EnvironmentValues {
    var atlasSizing:InterfaceSizing {
        get {self[InterfaceSizingKey.self]}
        set {self[InterfaceSizingKey.self]=newValue}
    }
}

private struct AtlasUIScaleKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    var atlasUIScale: Double {
        get { self[AtlasUIScaleKey.self] }
        set { self[AtlasUIScaleKey.self] = newValue }
    }
}

/// Change layout metrics, never the render surface or its displayScale.
/// MapKit, text and Canvas keep the window's native backing pixel density.
struct AtlasInterface<Content: View>: View {
    let scale: Double
    @Environment(\.atlasSizing) private var inherited
    var sizing:InterfaceSizing?=nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        let factors=sizing ?? inherited
        let controls=factors.controls(scale)
        content()
            .font(AtlasFont.body.resolved(factors.font(scale)))
            .controlSize(controls >= 1.25 ? .large : controls < 0.9 ? .small : .regular)
            .environment(\.atlasSizing,factors)
            .environment(\.atlasUIScale, scale)
    }
}

struct AtlasFont {
    var size: Double
    var weight: Font.Weight = .regular
    var design: Font.Design = .default
    var digits = false
    static func system(size: Double, weight: Font.Weight = .regular, design: Font.Design = .default) -> Self {
        Self(size: size, weight: weight, design: design)
    }
    #if os(macOS)
    static let callout = Self(size: 12)
    static let body = Self(size: 13)
    static let headline = Self(size: 13, weight: .semibold)
    static let subheadline = Self(size: 12)
    static let caption = Self(size: 11)
    static let caption2 = Self(size: 10)
    static let title2 = Self(size: 17)
    static let title3 = Self(size: 15)
    #else
    static let callout = Self(size: 16)
    static let body = Self(size: 17)
    static let headline = Self(size: 17, weight: .semibold)
    static let subheadline = Self(size: 15)
    static let caption = Self(size: 12)
    static let caption2 = Self(size: 11)
    static let title2 = Self(size: 22)
    static let title3 = Self(size: 20)
    #endif
    func weight(_ value: Font.Weight) -> Self { var result = self; result.weight = value; return result }
    func bold() -> Self { weight(.bold) }
    func monospaced() -> Self { var result = self; result.design = .monospaced; return result }
    func monospacedDigit() -> Self { var result = self; result.digits = true; return result }
    func resolved(_ scale: Double) -> Font {
        let font = Font.system(size: size * scale, weight: weight, design: design)
        return digits ? font.monospacedDigit() : font
    }
}

private struct AtlasFontModifier: ViewModifier {
    @Environment(\.atlasSizing) private var sizing
    @Environment(\.atlasUIScale) private var scale
    let font: AtlasFont
    func body(content: Content) -> some View { content.font(font.resolved(sizing.font(scale))) }
}
private struct AtlasPadding: ViewModifier {
    @Environment(\.atlasSizing) private var sizing
    @Environment(\.atlasUIScale) private var scale
    let edges: Edge.Set
    let length: Double
    func body(content: Content) -> some View { content.padding(edges, length * sizing.spacing(scale)) }
}
private struct AtlasFrame: ViewModifier {
    @Environment(\.atlasUIScale) private var scale
    let width: Double?
    let height: Double?
    let alignment: Alignment
    func body(content: Content) -> some View {
        content.frame(width: width.map { $0 * scale }, height: height.map { $0 * scale }, alignment: alignment)
    }
}
private struct AtlasControlSize: ViewModifier {
    @Environment(\.atlasSizing) private var sizing
    @Environment(\.atlasUIScale) private var scale
    let size: ControlSize
    func body(content: Content) -> some View {
        let zoom=sizing.controls(scale)
        content.controlSize(zoom >= 1.2 ? (size == .mini ? .small : size == .small ? .regular : .large)
            : zoom <= 0.85 ? (size == .large ? .regular : size == .regular ? .small : .mini) : size)
    }
}
extension View {
    func atlasFont(_ font: AtlasFont) -> some View { modifier(AtlasFontModifier(font: font)) }
    func atlasPadding(_ edges: Edge.Set = .all, _ length: Double = 16) -> some View {
        modifier(AtlasPadding(edges: edges, length: length))
    }
    func atlasPadding(_ length: Double) -> some View { atlasPadding(.all, length) }
    func atlasFrame(width: Double? = nil, height: Double? = nil, alignment: Alignment = .center) -> some View {
        modifier(AtlasFrame(width: width, height: height, alignment: alignment))
    }
    func atlasControlSize(_ size: ControlSize) -> some View { modifier(AtlasControlSize(size: size)) }
}
extension Text {
    // Canvas needs Text, not an opaque ModifiedContent. It resolves glyphs at
    // the target point size directly into the native-resolution draw context.
    func atlasFont(_ font: AtlasFont, scale: Double) -> Text { self.font(font.resolved(scale)) }
}

struct AtlasSheetLayout: ViewModifier {
    @Environment(\.atlasSizing) private var sizing
    let scale: Double
    let width: Double
    let height: Double
    func body(content: Content) -> some View {
        AtlasInterface(scale: scale) { content }
        #if os(macOS)
            .frame(width: min(width * sizing.panels(scale), (NSScreen.main?.visibleFrame.width ?? 1200) - 80),
                   height: min(height * sizing.panels(scale), (NSScreen.main?.visibleFrame.height ?? 900) - 90))
        #endif
    }
}
