import RailwayCore
import SwiftUI

struct RailwaySimulationView: View {
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = ""
    @State private var importing = false
    @State private var error: String?
    @State private var matchedRoute: RailTrackJourney?
    @State private var routeTimetableID = ""
    @State private var preparing = false
    @State private var retry = 0
    @State private var retryTrainID = ""
    @State private var inspectionRevision = 0
    @State private var lookupTrain = ""
    @State private var lookupDate = Self.today
    @State private var lookupBusy = false
    @State private var lookupMessage: String?
    private static var today: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
    private var timetable: RailTimetable? { model.timetables.first { $0.id == selectedID } }
    var body: some View {
        VStack(alignment: .leading, spacing: AtlasMetrics.m) {
            VStack(alignment: .leading, spacing: 8) {
                Text("随附全国时刻快照").font(.headline)
                TextField("车次", text: $lookupTrain)
                    .accessibilityLabel("车次").accessibilityIdentifier("snapshot-train")
                TextField("始发日期 YYYY-MM-DD", text: $lookupDate)
                    .accessibilityLabel("始发日期").accessibilityIdentifier("snapshot-date")
                Button("查找车次") { searchDatedTrain() }
                    .disabled(lookupBusy || lookupTrain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !RailCivilDate.valid(lookupDate))
                    .accessibilityIdentifier("snapshot-find")
                if lookupBusy { ProgressView("正在查找日期车次…").controlSize(.small) }
                if let lookupMessage {
                    Text(lookupMessage).font(.caption)
                        .foregroundStyle(lookupMessage.hasPrefix("找到") ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.textFieldStyle(.roundedBorder)
            TimetableLibraryPanel(library: model.library, select: choose)
            HStack {
                if !model.timetables.isEmpty {
                    Picker("已选车次", selection: $selectedID) {
                        Text("选择车次").tag("")
                        ForEach(model.timetables) { Text("\($0.train) · \($0.serviceDate)").tag($0.id) }
                    }.frame(maxWidth: 350)
                }
                Spacer()
                Button("导入时刻包", systemImage: "square.and.arrow.down") { importing = true }
            }
            if let timetable {
                VStack(alignment: .leading, spacing: AtlasMetrics.m) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(timetable.train).atlasFont(.system(size: 26, weight: .semibold, design: .rounded))
                            Text("\(timetable.stops.first!.station) → \(timetable.stops.last!.station)").atlasFont(.headline)
                        }
                        Spacer()
                        Text("\(time(timetable.start)) — \(time(timetable.end))")
                            .font(.system(.title3, design: .monospaced))
                    }
                    Text("\(timetable.serviceDate) 始发 · \(timetable.stops.count) 站 · \(timetable.end - timetable.start) 分钟")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                    if let route = matchedRoute, routeTimetableID == timetable.id {
                        Button("在主地图沿实际铁路出发", systemImage: "map") {
                            do {
                                guard let map = model.map else { throw DataError.invalid("主地图尚未准备好，请稍后重试。") }
                                try map.journeyPlayer.start(timetable, route: route)
                                #if os(macOS)
                                openWindow(id: "main-map")
                                #else
                                dismiss()
                                #endif
                            } catch { self.error = error.localizedDescription }
                        }.buttonStyle(.borderedProminent).disabled(model.map == nil)
                        HStack(spacing: AtlasMetrics.xs) {
                            Text("已匹配 \(Int(route.distance / 1000)) km 铁路几何")
                                .atlasFont(.caption).foregroundStyle(.secondary)
                            HelpBubble(text: "主地图可跟随、停靠、拖动和倍速。沿轨道按时刻插值，非实时列车定位；没有完整到发时刻时，不会猜测停站时间。")
                        }
                        DisclosureGroup("来源") { ExperienceSourceView(source: route.source) }.atlasFont(.caption)
                    } else {
                        if preparing { ProgressView("正在按列车径路匹配沿线轨道…").atlasFont(.caption) }
                        else { Button("用沿线瓦片补查轨迹", systemImage: "arrow.clockwise") { retryTrainID=timetable.id; retry += 1 } }
                    }
                }.padding(AtlasMetrics.l).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                JourneyInspectorPanel(table: timetable, revision: inspectionRevision).id(timetable.id)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("经停站").frame(maxWidth: .infinity, alignment: .leading)
                        Text("到达").frame(width: 90, alignment: .trailing)
                        Text("出发").frame(width: 90, alignment: .trailing)
                        Text("停站").frame(width: 70, alignment: .trailing)
                    }.atlasFont(.caption).foregroundStyle(.secondary).padding(.bottom, 9)
                    ForEach(Array(timetable.stops.enumerated()), id: \.offset) { index, stop in
                        HStack {
                            Text(String(format: "%02d", index + 1)).font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary).frame(width: 25, alignment: .leading)
                            Text(stop.station).atlasFont(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            Text(time(stop.arrival)).frame(width: 90, alignment: .trailing)
                            Text(time(stop.departure)).frame(width: 90, alignment: .trailing)
                            Text(dwell(stop, endpoint: index == 0 || index == timetable.stops.count - 1))
                                .frame(width: 70, alignment: .trailing)
                        }.font(.system(.caption, design: .monospaced)).padding(.vertical, 5).padding(.horizontal, 6)
                    }
                }
                DisclosureGroup("时刻来源") { ExperienceSourceView(source: timetable.source) }.atlasFont(.caption)
            }
            if let error { Text(error).atlasFont(.caption).foregroundStyle(.orange) }
        }
        .task(id: "\(timetable?.id ?? "")/\(retry)") {
            guard let timetable else { return }
            matchedRoute = nil; error = nil; preparing = true
            do {
                let result = try await model.prepareRoute(timetable,retryMissing:retryTrainID==timetable.id)
                try Task.checkCancellation()
                matchedRoute = result; routeTimetableID = timetable.id; preparing = false
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; preparing = false }
            }
            if !Task.isCancelled && retryTrainID == timetable.id { inspectionRevision += 1 }
        }
        .onAppear {
            if selectedID.isEmpty {
                selectedID = model.timetables.first(where: { $0.id == model.selectedTrainID })?.id ?? model.timetables.first?.id ?? ""
            }
        }
        .onChange(of: selectedID) { old, id in
            if let map = model.map, map.lineFocus?.inspectionOwner == old { map.clearLineFocus() }
            model.selectedTrainID = id
        }
        .onChange(of: model.timetables.map(\.id)) { _, _ in
            if selectedID.isEmpty { selectedID = timetable?.id ?? "" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(), scope = url.startAccessingSecurityScopedResource()
                defer { if scope { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 5_000_000 else {
                    throw DataError.invalid("时刻包超过 5 MB")
                }
                let imported = try RailTimetableArchive.decode(Data(contentsOf: url)).timetables
                try model.addTimetables(imported); selectedID = imported[0].id
                error = "已保存 \(imported.count) 趟车的时刻快照。"
            } catch { self.error = error.localizedDescription }
        }
    }
    private func choose(_ item: RailTimetable) {
        if let index = model.timetables.firstIndex(where: { $0.id == item.id }) { model.timetables[index] = item }
        else { model.timetables.append(item) }
        selectedID = item.id
        model.selectedTrainID = item.id
        retry += 1
    }
    private func searchDatedTrain() {
        let number = lookupTrain.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let day = lookupDate
        lookupBusy = true
        lookupMessage = nil
        error = nil; preparing = false
        selectedID = ""
        model.selectedTrainID = ""
        matchedRoute = nil
        routeTimetableID = ""
        Task {
            defer { lookupBusy = false }
            do {
                if let table = try await NationalJourneyPaths.shared.timetable(train: number, date: day) {
                    guard !Task.isCancelled, selectedID.isEmpty, lookupTrain.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == number, lookupDate == day else { return }
                    choose(table)
                    lookupMessage = "找到 \(day) 始发的 \(number)。"
                } else {
                    guard !Task.isCancelled else { return }
                    lookupMessage = "快照里没有 \(day) 始发的 \(number)。可改查下方离线时刻库。"
                }
            } catch { if !Task.isCancelled { lookupMessage = error.localizedDescription } }
        }
    }
    private func time(_ minute: Int?) -> String {
        minute.map { RailTimetable.clock(Double($0 * 60), includeSeconds: false) } ?? "—"
    }
    private func dwell(_ stop: RailTimetable.Stop, endpoint: Bool) -> String {
        guard !endpoint, let arrival = stop.arrival, let departure = stop.departure else { return "—" }
        return "\(departure - arrival) 分"
    }
}
