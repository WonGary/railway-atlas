import Foundation
import SwiftUI
import RailwayCore

struct TrainSearchSeed: Identifiable {
    let id = UUID()
    let train: String, day: String, station: String
    init(ride: RailJourney? = nil) {
        train = ride?.train ?? ""; day = ride?.date ?? ""; station = ride?.from ?? ""
    }
}

struct DatedTrainSearchSheet: View {
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.dismiss) private var dismiss
    private static let zone = TimeZone(identifier: "Asia/Shanghai")!
    private static var formatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone; f.dateFormat = "yyyy-MM-dd"; return f
    }
    @State private var train: String
    @State private var date: Date
    @State private var byStation: Bool
    @State private var station: String
    @State private var result: DatedTrainResults?
    @State private var selected: String?
    @State private var message: String?
    @State private var busy = false
    @State private var generation = 0
    @State private var task: Task<Void, Never>?
    @State private var section: PassportSectionRequest?
    @State private var didAppear = false
    private let autoSearch: Bool
    private static let hasBundledCalendar = Bundle.main.url(forResource: "public-passenger-calendar", withExtension: "sqlite") != nil

    init(seed: TrainSearchSeed) {
        _train = State(initialValue: seed.train)
        let valid = RailCivilDate.valid(seed.day)
        _date = State(initialValue: valid ? (Self.formatter.date(from: seed.day) ?? Date()) : Date())
        _byStation = State(initialValue: !seed.station.isEmpty)
        _station = State(initialValue: seed.station)
        autoSearch = valid && !seed.train.isEmpty
    }
    private var day: String { Self.formatter.string(from: date) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("按日期查车次").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("日期含义", selection: $byStation) {
                Text("始发日").tag(false); Text("上车日").tag(true)
            }.pickerStyle(.segmented).fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack { dateField; trainField; searchButton }
                VStack(alignment: .leading) { dateField; HStack { trainField; searchButton } }
            }
            if byStation {
                TextField("上车站，例如潍坊北", text: $station).textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
                Text("按这座车站的当地乘车日查询，跨夜列车会回推始发日。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if busy { ProgressView("正在查本机时刻库…").controlSize(.small) }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            Link("历年时刻档案：查版次、停站或下载离线库",
                 destination: URL(string:"https://wongary.github.io/railway-atlas/data/train-history/")!)
                .font(.callout)
            if !Self.hasBundledCalendar {
                Link("查网页版历史排图（按始发日）", destination: URL(string: "https://wongary.github.io/railway-atlas/#datedTimetable")!)
                    .font(.callout)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let result {
                        let active = result.hits.first(where: { $0.id == selected })
                        if result.hits.allSatisfy({ $0.kind != .calendar }) {
                            Text("没有查到这一天的开行日历记录。").font(.headline)
                            if result.hits.isEmpty { Text("本机资料可能未覆盖该日期或车次；查无记录不能据此判断停运。").font(.callout) }
                        }
                        ForEach(Array(result.notes.enumerated()), id: \.offset) { _, note in
                            Text(note).font(.callout).foregroundStyle(.secondary)
                        }
                        if result.hits.count > 1 {
                            Text("找到 \(result.hits.count) 份时刻，点选查看。").font(.subheadline)
                            ForEach(result.hits) { h in
                                Button { selected = h.id } label: {
                                    HStack(alignment: .firstTextBaseline) {
                                        Image(systemName: h.id == selected ? "checkmark.circle.fill" : "circle")
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(h.table.train)　\(direction(h))　\(DatedTrainQuery.clock(h.table.start)) 开")
                                            Text("\(label(h)) · \(h.table.source.title) · \(h.table.stops.count) 站")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                            Divider()
                        }
                        if let h = active { detail(h) }
                    } else if !busy && message == nil {
                        Text("只要日期和车次即可查整趟停站，不需要导入车票。").foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 585, minHeight: 420, idealHeight: 590)
        #endif
        .onChange(of: train) { _,_ in reset() }
        .onChange(of: date) { _,_ in reset() }
        .onChange(of: station) { _,_ in reset() }
        .onChange(of: byStation) { _,_ in reset() }
        .onAppear { if !didAppear { didAppear = true; if autoSearch { submit() } } }
        .onDisappear { task?.cancel() }
        .sheet(item: $section) { request in PassportSectionPicker(request: request) }
    }
    private var dateField: some View {
        DatePicker(byStation ? "上车日期" : "始发日期", selection: $date, displayedComponents: .date)
            .environment(\.timeZone, Self.zone).environment(\.calendar, Calendar(identifier: .gregorian))
            .accessibilityIdentifier("passport-lookup-date")
    }
    private var trainField: some View {
        TextField("车次，如 G337", text: $train).textFieldStyle(.roundedBorder).onSubmit { submit() }
            .frame(minWidth: 106).accessibilityIdentifier("passport-lookup-number")
    }
    private var searchButton: some View {
        Button("查询") { submit() }.buttonStyle(.borderedProminent)
            .disabled(busy || train.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("passport-lookup-submit")
    }
    private func reset() {
        generation += 1; task?.cancel(); busy = false; result = nil; selected = nil; message = nil
    }
    private func submit() {
        reset()
        do {
            let boardingStation = station.trimmingCharacters(in: .whitespacesAndNewlines)
            if byStation && boardingStation.isEmpty { throw DataError.invalid("按上车日查询时，请填写上车站。") }
            let q = try DatedTrainQuery(train: train, day: day, boardingAt: byStation ? boardingStation : "")
            guard let root = Bundle.main.resourceURL else { throw DataError.invalid("找不到本机时刻资源。") }
            let ticket = generation, library = model.library
            busy = true
            task = Task {
                do {
                    let response = try await PassportTimetableSearch.run(q, resources: root, paths: .shared, archived: library.archived,
                        current: library.lulu, saved: library.archive?.timetables ?? [], history: model.historicalPassengerRoutes, crtransfer: library.crtransfer)
                    guard !Task.isCancelled, ticket == generation else { return }
                    result = response; selected = response.hits.first?.id; busy = false
                } catch {
                    guard !Task.isCancelled, ticket == generation else { return }
                    message = error.localizedDescription; busy = false
                }
            }
        } catch { message = error.localizedDescription }
    }
    private func label(_ h: DatedTrainHit) -> String {
        switch h.kind {
        case .calendar: "当日有排图"
        case .conditional: "具体开行日待核"
        case .reference: "版次参考"
        }
    }
    private func direction(_ h: DatedTrainHit) -> String {
        "\(h.table.stops.first?.stationKey ?? "—") → \(h.table.stops.last?.stationKey ?? "—")"
    }
    @ViewBuilder private func detail(_ h: DatedTrainHit) -> some View {
        Text("\(h.table.train)　\(direction(h))").font(.headline).textSelection(.enabled)
        Text("\(label(h)) · \(h.kind == .reference ? "版次" : "始发日") \(h.table.serviceDate) · \(h.table.stops.count) 站")
            .font(.callout).foregroundStyle(.secondary)
        if let url = URL(string: h.table.source.url) { Link(h.table.source.title, destination: url).font(.callout) }
        if !h.table.source.note.isEmpty { Text(h.table.source.note).font(.caption).textSelection(.enabled) }
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
            GridRow { Text("序"); Text("停站"); Text("到站"); Text("发车") }.foregroundStyle(.secondary)
            ForEach(Array(h.table.stops.enumerated()), id: \.offset) { i, stop in
                GridRow {
                    Text("\(i+1)").foregroundStyle(.secondary)
                    Text(h.table.stopLabel(at: i))
                    Text(DatedTrainQuery.clock(stop.arrival)); Text(DatedTrainQuery.clock(stop.departure))
                }
            }
        }.font(.callout.monospacedDigit()).textSelection(.enabled).accessibilityIdentifier("passport-lookup-stops")
        if h.kind == .calendar {
            Button("选择乘车区间…") { section = PassportSectionRequest(h.table) }
        }
    }
}
