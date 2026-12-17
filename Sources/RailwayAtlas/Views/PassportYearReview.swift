import RailwayCore
import SwiftUI
import UniformTypeIdentifiers

/// 年度回顾：一年的实乘次数、里程、车站、月份分布、车型构成和几条亮点，可导出一张年度卡片。
struct PassportYearReview: View {
    let rides: [RailJourney]
    let sections: [PassportFootprint.Section]
    let alignment: MapAlignment
    let map: RailwayMapStore?
    let mapped:[PassportFootprint.MapRide]
    private var yearRides:[PassportFootprint.MapRide] {mapped.filter{$0.journey.date.hasPrefix(year)}}
    @State private var year: String
    @State private var mapOpen = false
    @State private var exporting = false
    @State private var document = PostcardDocument(Data())
    @State private var message = ""
    @AppStorage("railway-atlas-footprint-heat") private var footprintHeat = true
    @AppStorage("railway-atlas-footprint-fill") private var fill = FootprintFill.together
    @Environment(\.dismiss) private var dismiss

    init(rides: [RailJourney], sections: [PassportFootprint.Section], alignment: MapAlignment,
         map: RailwayMapStore? = nil, mapped:[PassportFootprint.MapRide]?=nil) {
        self.mapped=mapped ?? sections.map(PassportFootprint.MapRide.init)
        self.rides = rides; self.sections = sections; self.alignment = alignment; self.map = map
        _year = State(initialValue: PassportYearSummary.years(rides).first ?? String(Calendar.current.component(.year, from: .now)))
    }

    private var years: [String] { PassportYearSummary.years(rides) }
    private var summary: PassportYearSummary { .init(year: year, rides: rides, sections: sections) }

    private func showOnMainMap() {
        guard !yearRides.isEmpty else { return }
        #if os(macOS)
        if let map {
            let layers = FootprintTracks(yearRides, fill: fill).layers(heat: footprintHeat)
            guard !layers.isEmpty else { return }
            map.showFootprint(layers,
                              summary: "\(yearRides.count) 程有图 · 计入里程约 \(summary.kilometres(summary.metres)) km")
            AtlasWorkspaceMode.show(.map)
            return
        }
        #endif
        mapOpen = true
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AtlasMetrics.m) {
                Text("年度回顾").font(.headline)
                if years.count > 1 {
                    Picker("年份", selection: $year) { ForEach(years, id: \.self) { Text($0).tag($0) } }
                        .labelsHidden().fixedSize()
                } else {
                    Text(year).foregroundStyle(.secondary)
                }
                Spacer()
                Button("在地图上看", systemImage: "map") { showOnMainMap() }.disabled(yearRides.isEmpty)
                Button("导出卡片", systemImage: "square.and.arrow.up") { export() }.disabled(summary.rides.isEmpty)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(AtlasMetrics.l)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: AtlasMetrics.l) {
                    if summary.rides.isEmpty {
                        ContentUnavailableView("这一年还没有实乘记录", systemImage: "calendar",
                                               description: Text("归属本人且标为“已乘坐”的记录会出现在这里。"))
                    } else {
                        tiles
                        if summary.unmatched > 0 {
                            Text("有轨迹 \(yearRides.count) 程，计入里程 \(summary.sections.count) 程。虚线为参考走向。").font(.callout).foregroundStyle(.secondary)
                        }
                        if summary.inferredMetres >= 1000 {
                            Text("里程中约 \(summary.kilometres(summary.inferredMetres)) km 是自动补全的区段，取现行公开轨迹。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if !yearRides.isEmpty {
                            PassportOverviewMap(rides:yearRides, heat: footprintHeat).frame(height: 240)
                                .contentShape(Rectangle()).onTapGesture { showOnMainMap() }
                            FootprintControls(heat: $footprintHeat, fill: $fill)
                        }
                        months
                        kinds
                        highlights
                    }
                    if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.orange) }
                }
                .padding(AtlasMetrics.l)
            }
        }
        #if os(macOS)
        .frame(minWidth: 620, idealWidth: 720, minHeight: 600, idealHeight: 760)
        #endif
        .sheet(isPresented: $mapOpen) { PassportMapView(rides:yearRides, alignment: alignment) }
        .fileExporter(isPresented: $exporting, document: document, contentType: .png,
                      defaultFilename: "铁路年度回顾-\(year).png") { result in
            if case .failure(let error) = result { message = error.localizedDescription }
        }
    }

    private var tiles: some View {
        let s = summary
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: AtlasMetrics.m)], spacing: AtlasMetrics.m) {
            tile("\(s.rides.count)", "次乘车")
            tile(s.kilometres(s.metres), "公里")
            tile("\(s.stations)", "座车站")
            tile("\(s.trains)", "个车次")
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.railwayAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var months: some View {
        let counts = summary.months, peak = max(1, counts.max() ?? 1)
        return VStack(alignment: .leading, spacing: AtlasMetrics.s) {
            Text("每月乘车").font(.subheadline.weight(.medium))
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<12, id: \.self) { index in
                    VStack(spacing: 4) {
                        Text(counts[index] > 0 ? "\(counts[index])" : " ").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(counts[index] > 0 ? Color.railwayAccent : Color.secondary.opacity(0.18))
                            .frame(height: max(4, 72 * Double(counts[index]) / Double(peak)))
                        Text("\(index + 1)").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(counts.enumerated().filter { $0.element > 0 }.map { "\($0.offset + 1) 月 \($0.element) 次" }.joined(separator: "，"))
        }
    }

    private var kinds: some View {
        let list = summary.kinds
        return Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: AtlasMetrics.s) {
                    Text("车型").font(.subheadline.weight(.medium))
                    HStack(spacing: 6) {
                        ForEach(list, id: \.name) { item in
                            Text("\(item.name) \(item.count)").font(.callout).monospacedDigit()
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(.quaternary.opacity(0.5), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var highlights: some View {
        let s = summary
        return VStack(alignment: .leading, spacing: 6) {
            if let longest = s.longest {
                row("最远一程", "\(longest.journey.train) · \(longest.journey.from) → \(longest.journey.to) · \(s.kilometres(longest.metres)) km")
            }
            if let top = s.topTrain { row("最常坐", "\(top.train) · \(top.count) 次") }
            if let route = s.topRoute { row("最常往来", "\(route.route) · \(route.count) 次") }
            if let first = s.first { row("第一程", "\(first.date) · \(first.train) · \(first.from) → \(first.to)") }
            if let last = s.last, s.rides.count > 1 { row("最后一程", "\(last.date) · \(last.train) · \(last.from) → \(last.to)") }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AtlasMetrics.m) {
            Text(label).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            Text(value).monospacedDigit().textSelection(.enabled)
        }
        .font(.callout)
    }

    @MainActor private func export() {
        let renderer = ImageRenderer(content: PassportYearCard(summary: summary, heat: footprintHeat,mapped:yearRides).environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.cgImage else { message = "年度卡片生成失败"; return }
        do { document = PostcardDocument(try PostcardOutput.png.encode(image)); exporting = true; message = "" }
        catch { message = error.localizedDescription }
    }
}

/// 导出用的年度卡片：540 × 675 点，按 2 倍渲染为 1080 × 1350 像素。
struct PassportYearCard: View {
    let summary: PassportYearSummary
    var heat = true
    var mapped:[PassportFootprint.MapRide]? = nil
    var body: some View {
        let ink = FootprintInk(.light), s = summary
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(s.year).font(.system(size: 46, weight: .bold, design: .serif)).monospacedDigit()
                Text("铁路年度回顾").font(.system(size: 20, weight: .semibold, design: .serif))
                Spacer()
                Text("铁道漫游").font(.system(size: 13, weight: .medium)).foregroundStyle(ink.city)
            }
            let routes=mapped ?? s.sections.map(PassportFootprint.MapRide.init)
            if routes.isEmpty {
                RoundedRectangle(cornerRadius: 8).fill(ink.paper).frame(height: 300)
                    .overlay(Text("本年行程尚未匹配到轨迹").font(.callout).foregroundStyle(ink.city))
            } else {
                PassportOverviewMap(rides:routes, heat: heat).frame(height: 300)
            }
            HStack(spacing: 0) {
                big("\(s.rides.count)", "次乘车"); big(s.kilometres(s.metres), "公里"); big("\(s.stations)", "座车站")
            }
            VStack(alignment: .leading, spacing: 6) {
                if let longest = s.longest {
                    line("最远一程", "\(longest.journey.train) \(longest.journey.from) → \(longest.journey.to) · \(s.kilometres(longest.metres)) km")
                }
                if let top = s.topTrain { line("最常坐", "\(top.train) · \(top.count) 次") }
                if let first = s.first, let last = s.last {
                    line("首末", "\(first.date) \(first.from) → \(first.to) ／ \(last.date) \(last.from) → \(last.to)")
                }
            }
            Spacer(minLength: 0)
            let counts = s.months, peak = max(1, counts.max() ?? 1)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<12, id: \.self) { index in
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(counts[index] > 0 ? ink.route : ink.border.opacity(0.25))
                            .frame(height: max(3, 44 * Double(counts[index]) / Double(peak)))
                        Text("\(index + 1)").font(.system(size: 9)).foregroundStyle(ink.city)
                    }.frame(maxWidth: .infinity)
                }
            }
            Text("\(s.inferredMetres >= 1000 ? "里程含自动补全约 \(s.kilometres(s.inferredMetres)) km · " : "")数据只保存在本机 · \(CardGeography.credit)")
                .font(.system(size: 9)).foregroundStyle(ink.city)
        }
        .padding(28)
        .frame(width: 540, height: 675, alignment: .topLeading)
        .background(Color(red: 0.975, green: 0.975, blue: 0.965))
        .foregroundStyle(ink.station)
    }

    private func big(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 13)).foregroundStyle(FootprintInk(.light).city)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.system(size: 12)).foregroundStyle(FootprintInk(.light).city).frame(width: 56, alignment: .leading)
            Text(value).font(.system(size: 13)).monospacedDigit().lineLimit(2)
        }
    }
}
