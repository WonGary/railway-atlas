import RailwayCore
import SwiftUI

struct RailwayTimeMachineView: View {
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var selected = "hongkong"
    @State private var history: RailHistoricalGeometry.Chronology?
    @State private var extra: RailHistoryRegion?
    @State private var routeName = ""
    @State private var city = "上海"
    @State private var lookup = ""
    @State private var rate = 1.0
    @State private var months = 0
    @State private var problem: String?
    @State private var year = 0
    private var choices: [RailHistoricalGeometry.Chronology.City] {
        history?.cities.filter { $0.file != nil } ?? []
    }
    private var original: RailHistoryRegion? {
        if let extra, extra.id == selected { return extra }
        return model.historyRegions.first { $0.id == selected }
    }
    private var region: RailHistoryRegion? {
        guard var region = original else { return nil }
        if !routeName.isEmpty { region.segments = region.segments.filter { $0.name == routeName } }
        return region
    }

    private static func file(_ name: String) throws -> URL {
        if let url=Bundle.main.resourceURL?.appendingPathComponent("games").appendingPathComponent(name),
           FileManager.default.isReadableFile(atPath: url.path) { return url }
        #if DEBUG
        return URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Web/games").appendingPathComponent(name)
        #else
        throw DataError.invalid("缺少时光机资料")
        #endif
    }

    private var cities: some View {
        PassportFlow {
            Picker("地区", selection: $selected) {
                ForEach(model.historyRegions) { Text($0.title).tag($0.id) }
                ForEach(choices) { Text($0.name).tag($0.id) }
            }.fixedSize()
            Button("当前地图区域", systemImage: "scope") {
                Task { if let region = await model.historyForCurrentMap() { selected = region.id } }
            }.disabled(model.map == nil)
            if let original {
                Picker("线路", selection: $routeName) {
                    Text("全部线路").tag("")
                    ForEach(Set(original.segments.filter { $0.opened != nil }.map(\.name)).sorted(),id:\.self) { name in
                        Text(name).tag(name)
                    }
                }.frame(maxWidth: 220)
            }
            HelpBubble(text: "日期来自 OSM 区段标签。仅有年份或月份的记录在年末或月末纳入。线路年表单列关系日期。")
        }
    }

    private var journal: some View {
        DisclosureGroup("线路年表") {
            if let history {
                HStack {
                    Picker("城市", selection: $city) {
                        ForEach(Set(history.routes.map(\.city)).sorted(),id:\.self) { Text($0).tag($0) }
                    }.fixedSize()
                    TextField("线路名称",text:$lookup).textFieldStyle(.roundedBorder)
                }
                LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(history.routes.filter { $0.city == city && (lookup.isEmpty || $0.name.localizedCaseInsensitiveContains(lookup)) }) { item in
                        if let url=URL(string:"https://www.openstreetmap.org/"+item.id) {
                            Link(item.day+" · "+item.name,destination:url).font(.callout)
                        }
                    }
                    Text("© OpenStreetMap contributors · 线路关系日期，延伸区段另计").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func controls(_ region: RailHistoryRegion) -> some View {
        PassportFlow {
            Picker("起始年", selection: $year) {
                Text("从头播放").tag(0)
                ForEach(Set(region.dates.compactMap { Int($0.prefix(4)) }).sorted(),id:\.self) { y in
                    Text(String(y)).tag(y)
                }
            }.fixedSize()
            Picker("步长", selection: $months) {
                Text("按事件").tag(0); Text("季度").tag(3); Text("一年").tag(12); Text("五年").tag(60)
            }.fixedSize()
            Picker("倍速", selection: $rate) {
                Text("1×").tag(1.0); Text("2×").tag(2.0); Text("4×").tag(4.0)
            }.pickerStyle(.segmented).fixedSize()
        }.onChange(of:routeName) { _,_ in year=0 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            cities
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
            if let region {
                controls(region)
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
                        if let player = model.map?.journeyPlayer {
                            player.historyRate=rate
                            player.historyMonths=months
                            player.start(region)
                            if year>0, let i=player.historyDates.firstIndex(where:{ $0.hasPrefix(String(year)) }) { player.seek(Double(i)) }
                            player.play()
                        }
                        #if os(macOS)
                        AtlasWorkspaceMode.show(.map)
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
            } else if choices.contains(where: { $0.id == selected }) && problem == nil {
                ProgressView("正在读取轨道和日期…")
            } else {
                ContentUnavailableView("当前没有区段日期", systemImage: "clock.arrow.circlepath",
                    description: Text("需要带逐段开通日期的铁路几何数据。"))
            }
            journal
        }.task {
            do {
                let url=try Self.file("chronology.json")
                history=try await Task.detached {try JSONDecoder().decode(RailHistoricalGeometry.Chronology.self,from:Data(contentsOf:url))}.value
            } catch { problem=error.localizedDescription }
        }.task(id:selected) {
            let id=selected
            routeName="";year=0;extra=nil;problem=nil
            guard let file = choices.first(where: { $0.id == id })?.file else { return }
            do {
                let url=try Self.file(file)
                let loaded=try await Task.detached {try RailHistoricalGeometry.datedWays(Data(contentsOf:url),id:id)}.value
                guard !Task.isCancelled, selected==id else { return }
                extra=loaded
            } catch { if !Task.isCancelled { problem=error.localizedDescription } }
        }
    }
    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}
