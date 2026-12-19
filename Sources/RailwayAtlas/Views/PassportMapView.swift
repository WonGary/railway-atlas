import MapKit
import RailwayCore
import SwiftUI

/// 护照足迹的交互地图：所有已匹配的实乘区间画在 Apple 地图上，可缩放、拖动，
/// 在旁边的列表里选一段即放大并高亮。坐标在 MapKit 边界按主地图的对齐方式换算。
struct PassportMapView: View {
    private struct Trace: Identifiable {
        let id: UUID
        let journey: RailJourney
        let metres: Double
        let from, to: String
        let partial: Bool
        let paths: [[CLLocationCoordinate2D]]
        /// 与 `paths` 对应：自动补全的区段画虚线。
        let dashed: [Bool]
        let start: CLLocationCoordinate2D?
        let end: CLLocationCoordinate2D?
        let rect: MKMapRect
    }

    private let traces: [Trace]
    private struct Stroke: Identifiable {
        let id: Int
        let path: [CLLocationCoordinate2D]
        let style: RailStroke
    }
    private let strokes: [Stroke]
    private let total: Double
    private let inferred: Double
    @State private var focus: UUID?
    @State private var position: MapCameraPosition
    @Environment(\.dismiss) private var dismiss

    init(sections: [PassportFootprint.Section], alignment: MapAlignment, focus: UUID? = nil) {
        self.init(rides: sections.map(PassportFootprint.MapRide.init), alignment: alignment, focus: focus)
    }

    init(rides: [PassportFootprint.MapRide], alignment: MapAlignment, focus: UUID? = nil) {
        let fill = FootprintFill(rawValue: UserDefaults.standard.string(forKey: "railway-atlas-footprint-fill") ?? "") ?? .together
        let heat = UserDefaults.standard.object(forKey: "railway-atlas-footprint-heat") as? Bool ?? true
        var strokes = [Stroke]()
        for layer in FootprintTracks(rides, fill: fill).layers(heat: heat) {
            for leg in layer.parts {
                for run in alignment.displaySegments(leg) {
                    let path = run.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    strokes.append(Stroke(id: strokes.count, path: path, style: layer.stroke))
                }
            }
        }
        self.strokes = strokes
        let traces = rides.map { section -> Trace in
            let guessed = section.dashed
            var paths = [[CLLocationCoordinate2D]](), dashed = [Bool]()
            for (index, leg) in section.legs.enumerated() {
                if fill == .hide && guessed.contains(index) { continue }
                for part in alignment.displaySegments(leg) {
                    paths.append(part.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                    dashed.append(guessed.contains(index))
                }
            }
            let flat = paths.flatMap { $0 }
            return Trace(id: section.id, journey: section.journey, metres: section.drawMetres, from: section.from, to: section.to,
                         partial: section.partial, paths: paths, dashed: dashed,
                         start: flat.first, end: flat.last, rect: Self.rect(flat))
        }.sorted { $0.journey.date > $1.journey.date }
        self.traces = traces
        total = rides.reduce(0) { $0 + $1.drawMetres }
        inferred = rides.reduce(0) { $0 + $1.referenceMetres }
        _focus = State(initialValue: focus)
        let target = traces.first { $0.id == focus }?.rect ?? traces.reduce(MKMapRect.null) { $0.union($1.rect) }
        _position = State(initialValue: target.isNull ? .automatic : .rect(Self.padded(target)))
    }

    private static func rect(_ points: [CLLocationCoordinate2D]) -> MKMapRect {
        points.reduce(MKMapRect.null) { rect, c in
            rect.union(MKMapRect(origin: MKMapPoint(c), size: MKMapSize(width: 1, height: 1)))
        }
    }

    private static func padded(_ rect: MKMapRect) -> MKMapRect {
        let pad = max(rect.size.width, rect.size.height) * 0.15 + 2_000
        return rect.insetBy(dx: -pad, dy: -pad)
    }

    private func kilometres(_ metres: Double) -> String {
        (metres / 1000).formatted(.number.precision(.fractionLength(0)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AtlasMetrics.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("我的实乘地图").font(.headline)
                    Text("\(traces.count) 程 · 已绘约 \(kilometres(total)) km\(inferred >= 1000 ? "，其中参考轨迹约 \(kilometres(inferred)) km（虚线）" : "")")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if focus != nil {
                    Button("全部区间", systemImage: "arrow.up.left.and.arrow.down.right") { select(nil) }
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(AtlasMetrics.l)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    map.frame(minWidth: 480)
                    Divider()
                    list.frame(width: 300)
                }
                VStack(spacing: 0) {
                    map.frame(minHeight: 320)
                    Divider()
                    list.frame(maxHeight: 240)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 860, idealWidth: 1080, minHeight: 600, idealHeight: 760)
        #endif
    }

    private var map: some View {
        Map(position: $position) {
            ForEach(strokes) { stroke in
                MapPolyline(coordinates: stroke.path)
                    .stroke(stroke.style.color.tint.opacity(focus == nil ? 1 : 0.35),
                            style: StrokeStyle(lineWidth: stroke.style.width, lineCap: .round, lineJoin: .round,
                                               dash: stroke.style.dash.map { CGFloat($0) }))
            }
            if let trace = traces.first(where: { $0.id == focus }) {
                ForEach(trace.paths.indices, id: \.self) { index in
                    MapPolyline(coordinates: trace.paths[index])
                        .stroke(Color.orange,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round,
                                                   dash: trace.dashed[index] ? [8, 6] : []))
                }
            }
            ForEach(stations) { station in
                Annotation(station.name, coordinate: station.coordinate, anchor: .center) {
                    Circle().fill(.white)
                        .overlay(Circle().stroke(station.highlighted ? Color.orange : Color.railwayAccent, lineWidth: 2))
                        .frame(width: station.highlighted ? 10 : 7, height: station.highlighted ? 10 : 7)
                }
                .annotationTitles(station.highlighted || traces.count <= 6 ? .automatic : .hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            #if os(macOS)
            MapZoomStepper()
            #endif
            MapCompass()
        }
        .accessibilityLabel("实乘区间地图，共 \(traces.count) 段")
    }

    private struct Station: Identifiable {
        let name: String
        let coordinate: CLLocationCoordinate2D
        let highlighted: Bool
        var id: String { name }
    }

    /// 上下车站去重；选中区间的两端排在最后，叠在其他点之上。
    private var stations: [Station] {
        var seen = [String: Station]()
        for trace in traces {
            let selected = trace.id == focus
            for (name, point) in [(trace.from, trace.start), (trace.to, trace.end)] {
                guard let point else { continue }
                if selected || seen[name] == nil { seen[name] = Station(name: name, coordinate: point, highlighted: selected) }
            }
        }
        return seen.values.sorted { !$0.highlighted && $1.highlighted }
    }

    private var list: some View {
        List(traces) { trace in
            Button { select(trace.id == focus ? nil : trace.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: AtlasMetrics.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(trace.journey.from) → \(trace.journey.to)").fontWeight(trace.id == focus ? .semibold : .regular)
                        Text("\(trace.journey.date) · \(trace.journey.train)\(trace.partial ? " · 未接全" : "")\(trace.dashed.contains(true) ? " · 虚线为参考" : "")")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: AtlasMetrics.s)
                    Text("\(kilometres(trace.metres)) km").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(trace.id == focus ? Color.orange.opacity(0.12) : Color.clear)
        }
        .listStyle(.plain)
    }

    private func select(_ id: UUID?) {
        focus = id
        let target = traces.first { $0.id == id }?.rect ?? traces.reduce(MKMapRect.null) { $0.union($1.rect) }
        guard !target.isNull else { return }
        withAnimation(.easeInOut(duration: 0.35)) { position = .rect(Self.padded(target)) }
    }
}
