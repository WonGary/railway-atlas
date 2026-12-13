import RailwayCore
import SwiftUI

struct PassportPartialRouteView: View {
    let coverage: PassportRouteCoverage
    var rideID: UUID?
    var kilometres = [Int]()
    var train = ""
    var onChange: (() -> Void)?

    var body: some View {
        VStack(alignment:.leading, spacing:5) {
            Text("相邻停站之间，已匹配 \(coverage.matched) / \(coverage.total) 段。")
                .font(.caption.weight(.semibold))
            ForEach(coverage.runs) { run in
                PassportPartialMap(run:run,initiallyOpen:run.id==coverage.runs.first?.id)
            }
            ForEach(coverage.gaps) { gap in
                Text("缺口：\(gap.from) → \(gap.to) · \(gap.reason)").foregroundStyle(.secondary)
                if let rideID {
                    PassportMapChoices(rideID:rideID,from:gap.from,to:gap.to,
                                       kilometres:kilometres.indices.contains(gap.id+1) ? Double(kilometres[gap.id+1]-kilometres[gap.id]) : nil,
                                       train:train,eligible:coverage.eligibleChoices[gap.id],onChange:onChange)
                }
            }
            ForEach(coverage.inferred) { part in
                if let rideID {
                    PassportMapChoices(rideID:rideID,from:part.from,to:part.to,kilometres:part.kilometres,
                                       train:train,autoID:part.choice,eligible:coverage.eligibleChoices[part.id],onChange:onChange)
                }
            }
            if !coverage.brokenJoins.isEmpty {
                Text("站内未接通：\(coverage.brokenJoins.joined(separator:"、"))。两侧分别显示。")
            }
        }.font(.caption)
    }
}

struct PassportMapChoices: View {
    let from: String, to: String
    /// 有计价里程时按自动补全的规则列候选（同类车型、里程相近）；否则列全部已收录走廊。
    var kilometres: Double?
    var train = ""
    /// 足迹里实际采用的自动候选；预览默认显示它。
    var autoID = ""
    var wholeRide: RailJourney?
    var eligible: Set<String>?
    var onChange: (() -> Void)?
    var onConfirmNext: (() -> Void)?
    @AppStorage private var choice: String
    @State private var options: [NationalJourneyPaths.MapAlternative] = []
    @State private var open = false
    @State private var preview = ""
    @State private var message = ""
    @State private var recommendedID = ""
    @State private var rationale = ""
    static func key(_ rideID: UUID, _ from: String, _ to: String) -> String {
        "passport-map-option/\(rideID.uuidString)/\(from)/\(to)"
    }
    static func riderKey(_ ride:RailJourney)->String {
        [key(ride.id,ride.from,ride.to),"rider",ride.date,ride.train,ride.departure].joined(separator:"/")
    }
    init(rideID:UUID,from:String,to:String,kilometres:Double? = nil,train:String = "",autoID:String = "",eligible:Set<String>? = nil,wholeRide:RailJourney? = nil,onConfirmNext:(() -> Void)? = nil,onChange:(() -> Void)? = nil) {
        self.from=from; self.to=to; self.kilometres=kilometres; self.train=train; self.autoID=autoID; self.onChange=onChange
        self.eligible=eligible
        self.wholeRide=wholeRide; self.onConfirmNext=onConfirmNext
        _choice = AppStorage(wrappedValue:"", wholeRide.map(Self.riderKey) ?? Self.key(rideID, from, to))
    }
    private var defaultPreview: NationalJourneyPaths.MapAlternative? {
        options.first { $0.id == autoID || $0.id == recommendedID }
            ?? NationalJourneyPaths.preferredCandidate(options, train:train)
    }
    var body: some View {
        Group {
            if onConfirmNext != nil { content }
            else {
                DisclosureGroup("参考径路 · \(from) → \(to)",isExpanded:$open) { content }
            }
        }
        .onAppear { preview=choice }
        .task(id:open || onConfirmNext != nil) {
            guard open || onConfirmNext != nil, options.isEmpty else { return }
            do {
                let atlas = NationalJourneyPaths.shared
                let candidates: [NationalJourneyPaths.MapAlternative]
                if let ride = wholeRide {
                    let result = try await atlas.passportRideOptions(ride)
                    candidates = result.options
                    recommendedID = result.automatic?.id ?? ""
                    rationale = result.reason
                } else if let kilometres {
                    candidates = try await atlas.passportCandidates(from:from,to:to,kilometres:kilometres)
                } else {
                    candidates = try await atlas.mapAlternatives(from:from,to:to)
                }
                try Task.checkCancellation()
                options = candidates.filter { candidate in
                    candidate.fitsPlan != false && (eligible?.contains(candidate.id) ?? true)
                }
                message = "本机图库缺少符合条件的连续径路。"
            } catch { if !Task.isCancelled { message=error.localizedDescription } }
        }
    }
    @ViewBuilder private var content: some View {
            if let auto = defaultPreview {
                Picker("预览走向",selection:$preview) {
                    Text("优先预览").tag("")
                    ForEach(Array(options.enumerated()),id:\.element.id) { i, option in
                        Text("方案 \(i+1) · \(Int(option.kilometres.rounded())) km · \(NationalJourneyPaths.familyName(option.kilometres > 0 && option.counts == .zero ? option.families : option.mainFamilies))").tag(option.id)
                    }
                }
                let selected = options.first { $0.id == preview } ?? auto
                JourneyContextMap(legs:[selected.points],from:from,to:to,ink:.railwayAccent,paper:Color.railwayCanvas)
                    .frame(height:180)
                Text("\(from) → \(to) · 约 \(Int(selected.kilometres.rounded())) km").font(.caption)
                if !rationale.isEmpty { Text(rationale).font(.caption).foregroundStyle(.secondary) }
                if onChange != nil || onConfirmNext != nil {
                    HStack {
                        Button(onConfirmNext != nil ? "确认并下一段" : choice==selected.id ? "已选此径路" : "确认我走的这条") {
                            if choice != selected.id { choice=selected.id; onChange?() }
                            onConfirmNext?()
                        }
                        .disabled(choice==selected.id && onConfirmNext==nil)
                        if !choice.isEmpty { Button("撤销选择") {choice="";preview="";onChange?()} }
                    }
                    if wholeRide != nil {Text("确认后，地图将标为「本人选定」。乘车日时刻待补。").font(.caption)}
                }
            } else { Text(message.isEmpty ? "读取本机轨迹…" : message).font(.caption) }
    }
}

struct PassportReviewBatch: Identifiable {
    struct Item {
        let missing: PassportFootprint.Missing
        let gap: PassportRouteCoverage.Gap?
    }
    let id = UUID()
    let items: [Item]
    init(_ missing: [PassportFootprint.Missing]) {
        items = missing.flatMap { row in
            if let gaps = row.coverage?.gaps, !gaps.isEmpty {
                return gaps.map { Item(missing:row, gap:$0) }
            }
            return [Item(missing:row, gap:nil)]
        }
    }
}

struct PassportReviewQueue: View {
    let batch: PassportReviewBatch
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    var body: some View {
        VStack(alignment:.leading, spacing:12) {
            HStack {
                Text("连续核查径路").font(.headline)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if batch.items.indices.contains(index) {
                let item = batch.items[index], row = item.missing, ride = row.journey
                Text("第 \(index+1) / \(batch.items.count) 项").font(.caption).monospacedDigit()
                Text("\(ride.date)  \(ride.train)  \(ride.from) → \(ride.to)").fontWeight(.semibold)
                ScrollView {
                    VStack(alignment:.leading, spacing:8) {
                        if let history = row.timetable {
                            Text(history.table.source.title).font(.caption).foregroundStyle(.secondary)
                            Text(history.table.stops.map(\.station).joined(separator:" → ")).font(.caption)
                        }
                        if let gap = item.gap, let history = row.timetable {
                            Text("核对区段  \(gap.from) → \(gap.to)").fontWeight(.medium)
                            Text(gap.reason).font(.caption).foregroundStyle(.secondary)
                            PassportMapChoices(rideID:ride.id,from:gap.from,to:gap.to,
                                kilometres:history.kilometres.indices.contains(gap.id+1) ? Double(history.kilometres[gap.id+1]-history.kilometres[gap.id]) : nil,
                                train:ride.train,eligible:row.coverage?.eligibleChoices[gap.id],onConfirmNext:{index+=1},onChange:changed)
                        } else if row.timetable == nil && row.coverageIssue == nil {
                            PassportMapChoices(rideID:ride.id,from:ride.from,to:ride.to,train:ride.train,wholeRide:ride,
                                               onConfirmNext:{index+=1},onChange:changed)
                        } else {
                            Text(row.coverageIssue ?? row.reason)
                            if let coverage = row.coverage {
                                PassportPartialRouteView(coverage:coverage,rideID:ride.id,kilometres:row.timetable?.kilometres ?? [],
                                                         train:ride.train,onChange:changed)
                            }
                        }
                    }.frame(maxWidth:.infinity, alignment:.leading)
                }.id(index)
                HStack {
                    Button("上一项") { index-=1 }.disabled(index==0)
                    Spacer()
                    Button("跳过") { index+=1 }
                }
            } else {
                Text("本轮已看完。跳过的行程仍保留在待核清单。")
                HStack {
                    if index>0 {Button("上一项") {index-=1}}
                    Spacer()
                    Button("完成") {dismiss()}
                }
            }
        }.padding()
        #if os(macOS)
        .frame(minWidth:490, minHeight:420, idealHeight:540)
        #endif
    }
}

private struct PassportPartialMap: View {
    @Environment(\.colorScheme) private var scheme
    let run: PassportRouteCoverage.Run
    @State private var expanded: Bool
    init(run:PassportRouteCoverage.Run,initiallyOpen:Bool) {
        self.run=run;_expanded=State(initialValue:initiallyOpen)
    }
    var body: some View {
        DisclosureGroup("\(run.from) → \(run.to)（\(run.count) 段）",isExpanded:$expanded) {
            let ink=FootprintInk(scheme)
            JourneyContextMap(legs:run.legs,from:run.from,to:run.to,ink:ink.route,paper:ink.paper)
                .frame(height:165)
                .accessibilityLabel("部分径路：\(run.from) 至 \(run.to)")
            Text(run.sources.joined(separator:"；")).font(.caption2).foregroundStyle(.secondary)
            Text("\(CardGeography.credit) · 中国铁路 GTFS / © OpenStreetMap contributors")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
