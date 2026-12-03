import RailwayCore
import SwiftUI

struct RailwayTimeMachineView: View {
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var selected = "hongkong"
    private var region: RailHistoryRegion? {
        model.historyRegions.first { $0.id == selected } ?? model.historyRegions.first
    }
    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            HStack(spacing: AtlasMetrics.s) {
                Picker("地区", selection: $selected) {
                    ForEach(model.historyRegions) { Text($0.title).tag($0.id) }
                }.frame(maxWidth: 260)
                Button("当前地图区域", systemImage: "scope") {
                    Task { if let region = await model.historyForCurrentMap() { selected = region.id } }
                }.disabled(model.map == nil).help("读取主地图当前范围内有日期的区段")
                Spacer(minLength: 0)
                HelpBubble(text: "来源：OSM 具体轨道区段的 start_date / opening_date。只重放有日期的现存几何；未收录的旧线、改线和拆除记录仍有缺口。日期未知的轨道可另行显示，不会提前计入路网。")
            }
            if let region {
                SilhouetteCanvas(silhouette: RailSilhouette(coordinates: region.segments
                    .filter { $0.opened != nil }.map(\.coordinates)))
                    .frame(height: 240)
                    .background(Color(red: 0.06, green: 0.14, blue: 0.17), in: RoundedRectangle(cornerRadius: 12))
                HStack(alignment: .firstTextBaseline, spacing: AtlasMetrics.xl) {
                    metric("\(region.segments.count - region.unknownCount)", "有区段日期")
                    metric("\(region.dates.count)", "时间步")
                    metric("\(region.unknownCount)", "日期未知")
                    Spacer(minLength: 0)
                    Text("\(region.dates.first ?? "—") – \(region.dates.last ?? "—")")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: AtlasMetrics.s) {
                    Button("在主地图播放线路建设", systemImage: "play.fill") {
                        model.map?.journeyPlayer.start(region)
                        #if os(macOS)
                        openWindow(id: "main-map")
                        #else
                        dismiss()
                        #endif
                    }.buttonStyle(.borderedProminent).disabled(model.map == nil)
                    HelpBubble(text: "拖动主地图下方的时间轴，已开通区段会逐步叠加；有施工起始日期的区段先以橙色虚线出现。播放和缩放都在原地图完成。")
                }
                DisclosureGroup("区段日期和来源") {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(region.segments.filter { $0.opened != nil }.prefix(100)) { segment in
                            HStack {
                                Text(segment.opened ?? "").font(.caption.monospacedDigit()).frame(width: 90, alignment: .leading)
                                if let url = URL(string: segment.sourceURL) {
                                    Link(segment.name, destination: url).font(.caption).lineLimit(1)
                                }
                            }
                        }
                        Text("最多列出 100 个来源；全部区段参与地图播放。").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.top, 8)
                }
            } else {
                ContentUnavailableView("当前没有区段日期", systemImage: "clock.arrow.circlepath",
                    description: Text("需要带逐段开通日期的铁路几何数据。"))
            }
        }
    }
    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}
