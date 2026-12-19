import RailwayCore
import SwiftUI

struct PassportTrainLookup: View {
    var select: (RailTimetable) -> Void
    @State private var train = ""
    @State private var date: String = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "Asia/Shanghai")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: Date())
    }()
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("随附全国时刻快照").font(.headline)
            TextField("车次", text: $train).accessibilityLabel("车次").accessibilityIdentifier("snapshot-train")
                .inspectionProbe("snapshot-train")
            TextField("始发日期 YYYY-MM-DD", text: $date).accessibilityLabel("始发日期").accessibilityIdentifier("snapshot-date")
                .inspectionProbe("snapshot-date")
            Button("查找车次") {
                let number = train.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), day = date
                busy = true; message = nil
                Task {
                    defer { busy = false }
                    do {
                        if let table = try await NationalJourneyPaths.shared.timetable(train: number, date: day) {
                            select(table)
                        } else { message = "快照里没有 \(day) 始发的 \(number)。可改查下方离线时刻库。" }
                    } catch { message = error.localizedDescription }
                }
            }.disabled(busy || train.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !RailCivilDate.valid(date))
            .accessibilityIdentifier("snapshot-find")
            .inspectionProbe("snapshot-find")
            if busy { ProgressView().controlSize(.small) }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }.textFieldStyle(.roundedBorder)
    }
}

struct PassportSectionRequest: Identifiable {
    let id = UUID()
    let table: RailTimetable
    let limits: ClosedRange<Int>
    let source: String
    init(_ table: RailTimetable) {
        self.table = table
        limits = 0...max(0, table.stops.count - 1)
        source = "时刻表区间"
    }
    init?(_ journey: RailJourney) {
        guard let table = journey.timetable, let range = table.passengerRange(for: journey)
        else { return nil }
        self.table = table; limits = range; source = journey.source
    }
}

struct PassportSectionPicker: View {
    enum Sheet: Identifiable {
        case route(RailJourney), review(JourneyImportBatch)
        var id: UUID {
            switch self { case .route(let journey): journey.id; case .review(let batch): batch.id }
        }
    }
    @EnvironmentObject private var model: ExperienceStore
    @EnvironmentObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    let request: PassportSectionRequest
    @State private var first: Int
    @State private var last: Int
    @State private var sheet: Sheet?
    @State private var error: String?

    init(request: PassportSectionRequest) {
        self.request = request
        _first = State(initialValue: request.limits.lowerBound)
        _last = State(initialValue: request.limits.upperBound)
    }

    var body: some View {
        let stops = request.table.stops
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(request.table.train) · 选择区间").font(.title2.weight(.semibold))
                Text("\(request.table.serviceDate) 始发").foregroundStyle(.secondary)
                if stops.indices.contains(first), stops.indices.contains(last), first < last {
                    Picker("上车站", selection: Binding(get: { first }, set: { next in
                        if next >= last { last = request.limits.upperBound }
                        first = next; error = nil
                    })) {
                        ForEach(request.limits.dropLast().filter { stops[$0].departure != nil }, id: \.self) { i in
                            Text(request.table.stopLabel(at: i, withTime: true)).tag(i)
                        }
                    }
                    Picker("下车站", selection: $last) {
                        ForEach(request.limits.filter { $0 > first && stops[$0].arrival != nil }, id: \.self) { i in
                            Text(request.table.stopLabel(at: i, withTime: true)).tag(i)
                        }
                    }
                    if let a = stops[first].departure, let b = stops[last].arrival {
                        Text("\(dayTime(a)) 上车\n\(dayTime(b)) 下车").font(.subheadline.monospacedDigit())
                    }
                    Text((first...last).map { request.table.stopLabel(at: $0) }.joined(separator: " → "))
                        .font(.caption).foregroundStyle(.secondary)
                    Button("查看区间路线", systemImage: "map") { choose(review: false) }
                    Button("导入护照待核对", systemImage: "book") { choose(review: true) }
                        .buttonStyle(.borderedProminent).disabled(passport.readOnly)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 480, minHeight: 350)
        #endif
        .sheet(item: $sheet) { page in
            switch page {
            case .route(let journey): PassengerRouteView(journey: journey).environmentObject(model)
            case .review(let batch): JourneyImportReviewView(batch: batch).environmentObject(passport)
            }
        }
    }

    private func dayTime(_ minute: Int) -> String {
        let date = RailCivilDate.addingDays(minute / 1440, to: request.table.serviceDate) ?? request.table.serviceDate
        return "\(date) \(RailTimetable.clock(Double((minute % 1440) * 60), includeSeconds: false))"
    }

    private func choose(review: Bool) {
        do {
            var section = try PassportActivity.segment(request.table, indices: first...last)
            section.source = request.source
            if review { sheet = .review(.section(section)) }
            else {
                model.passportActivity.record(section, as: .browsed)
                sheet = .route(section)
            }
        } catch { self.error = error.localizedDescription }
    }
}

/// Wrap whole controls. A compressed HStack can turn Chinese button titles into vertical text.
struct PassportFlow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var rows = [[(Int, CGSize)]]()
        var used: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width {
                size = view.sizeThatFits(.init(width: width, height: nil))
            }
            if rows.isEmpty || used + spacing + size.width > width {
                rows.append([])
                used = 0
            }
            rows[rows.count - 1].append((i, size))
            used += size.width + (used == 0 ? 0 : spacing)
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let groups = rows(subviews, width: proposal.width ?? .infinity)
        var w: CGFloat = 0, h: CGFloat = 0
        for row in groups {
            let controls = row.reduce(CGFloat.zero) { $0 + $1.1.width }
            w = max(w, controls + CGFloat(max(0, row.count - 1)) * spacing)
            h += row.map { $0.1.height }.max() ?? 0
        }
        return CGSize(width: w, height: h + CGFloat(max(0, groups.count - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for group in rows(subviews, width: bounds.width + 0.5) {
            let height = group.map { $0.1.height }.max() ?? 0
            var x = bounds.minX
            for (i, size) in group {
                subviews[i].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading, proposal: .init(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }
}

struct PassportGrid<Content: View>: View {
    var minimum: CGFloat = 308
    @ViewBuilder var content: () -> Content
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let n = typeSize.isAccessibilitySize ? 1 : min(3, max(1, Int((width + 10) / (minimum + 10))))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10, alignment: .topLeading), count: n),
                  alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct PassportActivityList: View {
    @ObservedObject var store: PassportActivityStore
    var kind: PassportActivityKind
    var review: (RailJourney) -> Void
    var adjust: (PassportSectionRequest) -> Void
    var preview: (RailJourney) -> Void
    var canImport: Bool
    @State private var removing: PassportActivity?

    var body: some View {
        let entries = store.entries.filter { $0.kind == kind }
        LazyVStack(alignment: .leading, spacing: 14) {
            Text(kind == .browsed ? "在主地图点过的站线、查看过的乘车区间都保存在这里。"
                  : "这里记录你在主地图启动过的列车和区间。").font(.subheadline).foregroundStyle(.secondary)
            if let message = store.message { Text(message).font(.caption).foregroundStyle(.orange) }
            if entries.isEmpty {
                ContentUnavailableView("还没有\(kind.title)记录", systemImage: kind == .browsed ? "map" : "tram")
            }
            PassportGrid {
              ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(entry.opened, format: .dateTime.year().month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(role: .destructive) { removing = entry } label: { Image(systemName: "trash") }
                            .accessibilityLabel("移除这条\(kind.title)记录").buttonStyle(.borderless).disabled(store.readOnly)
                    }
                    switch entry.subject {
                    case let .feature(_, name, station):
                        Label(name, systemImage: station ? "tram" : "point.topleft.down.to.point.bottomright.curvepath")
                    case .segment(let segment):
                        Text("\(segment.from) → \(segment.to)").font(.headline)
                        Text("\(segment.train) · \(segment.date) \(segment.departure) 上车").font(.caption)
                        PassportFlow { segmentActions(entry, segment) }.controlSize(.small)
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(12).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
              }
            }
        }.confirmationDialog("移除这条\(kind.title)记录？", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { entry in
                Button("移除记录", role: .destructive) { store.remove(entry) }
            }
    }

    @ViewBuilder private func segmentActions(_ entry: PassportActivity, _ segment: RailJourney) -> some View {
        Button("查看路线") {
            store.record(segment, as: .browsed)
            preview(segment)
        }
        if let request = PassportSectionRequest(segment) { Button("调整区间") { adjust(request) } }
        Button("导入护照待核对") { if let candidate = entry.candidate { review(candidate) } }
            .disabled(!canImport)
    }
}
