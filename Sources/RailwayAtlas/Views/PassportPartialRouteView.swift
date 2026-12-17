import RailwayCore
import SwiftUI

struct PassportPartialRouteView: View {
    let coverage: PassportRouteCoverage
    var rideID: UUID?
    var kilometres = [Int]()
    var train = ""
    var onChange: (() -> Void)?
    var wholeRide: RailJourney? = nil
    var mainMap: RailwayMapStore? = nil
    @State private var showOriginalTracks=false

    var body: some View {
        VStack(alignment:.leading, spacing:5) {
            Text("共 \(coverage.total) 段：已核实 \(coverage.matched)，参考 \(coverage.inferred.count)，缺轨 \(coverage.gaps.count)。")
                .font(.caption.weight(.semibold))
            ForEach(coverage.routeNotes.indices,id:\.self) { i in
                Text(coverage.routeNotes[i]).foregroundStyle(.secondary)
            }
            if !coverage.drawableLegs.isEmpty {
                JourneyContextMap(legs:showOriginalTracks ? coverage.drawableLegs:coverage.overviewLegs,from:coverage.drawnFrom,to:coverage.drawnTo,
                    ink:.railwayAccent,paper:Color.railwayCanvas,dashedLegs:coverage.referenceDrawingIndices)
                    .frame(height:205)
                Text("实线 · 已核实　虚线 · 参考走向").foregroundStyle(.secondary)
                if !coverage.overviewJoinIndices.isEmpty {
                    Text("站内正线示意 · "+coverage.overviewJoinIndices.sorted().map{coverage.stopNames[$0]}.joined(separator:"、"))
                    Button {
                        showOriginalTracks.toggle()
                    } label: {
                        Label("查看原始股道端点", systemImage:showOriginalTracks ? "checkmark.square.fill":"square")
                    }.buttonStyle(.plain).accessibilityValue(showOriginalTracks ? "开":"关")
                }
                #if os(macOS)
                if let mainMap {
                    Button(showOriginalTracks ? "在主地图看原始端点" : "在主地图看已找到的区段") {
                        let references = showOriginalTracks ? coverage.inferred.map(\.points) : coverage.overviewReferenceLegs
                        mainMap.showFootprint(coverage.runs.flatMap(\.legs),references:references,
                            summary:"\(train) · \(coverage.matched) 段核实，\(coverage.inferred.count) 段参考，\(coverage.gaps.count) 段缺轨，\(coverage.brokenJoins.count) 处接续待核。")
                        AtlasWorkspaceMode.show(.map)
                    }
                }
                #endif
            }
            if !coverage.stationSeams.isEmpty {
                DisclosureGroup("站内接续与站台资料 · \(coverage.stationSeams.count) 站") {
                    VStack(alignment:.leading,spacing:6) {
                        ForEach(coverage.stationSeams,id:\.stopIndex) { seam in
                            let state = coverage.overviewJoinIndices.contains(seam.stopIndex) ? "全览示意接通":"两侧分画"
                            Text("\(seam.station) · 原始端距 \(Int(seam.metres.rounded())) 米 · \(state)").fontWeight(.medium)
                            Text(coverage.stationNotes[seam.stopIndex] ?? "暂无对应的站台资料。").foregroundStyle(.secondary)
                        }
                        Text("站台为所列版次的参考值，当次实走股道待核。").foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            ForEach(coverage.runs) { run in
                PassportPartialMap(run:run,initiallyOpen:false)
            }
            ForEach(coverage.gaps) { gap in
                Text("缺口：\(gap.from) → \(gap.to) · \(gap.reason)").foregroundStyle(.secondary)
                if let rideID {
                    PassportMapChoices(rideID:rideID,from:gap.from,to:gap.to,
                                       kilometres:kilometres.indices.contains(gap.id+1) ? Double(kilometres[gap.id+1]-kilometres[gap.id]) : nil,
                                       train:train,eligible:coverage.eligibleChoices[gap.id],supplied:coverage.referenceChoices[gap.id],onChange:onChange)
                }
            }
            ForEach(coverage.inferred) { part in
                PassportResolvedPreview(part:part)
                if let rideID {
                    PassportMapChoices(rideID:rideID,from:part.from,to:part.to,kilometres:part.kilometres,
                                       train:train,autoID:part.choice,eligible:coverage.eligibleChoices[part.id],wholeRide:wholeRide,
                                       supplied:coverage.referenceChoices[part.id],onChange:onChange)
                }
            }
            let other=coverage.brokenJoinIndices.filter{!coverage.stationSeams.map(\.stopIndex).contains($0)}.map{coverage.stopNames[$0]}
            if !other.isEmpty {
                Text("接续位置待核：\(other.joined(separator:"、"))。两侧分别显示。")
            }
        }.font(.caption)
    }
}

struct PassportResolvedPreview: View {
    let part: PassportRouteCoverage.Inferred
    var body: some View {
        DisclosureGroup("已绘参考 · \(part.from) → \(part.to)") {
            JourneyContextMap(legs:[part.points],from:part.from,to:part.to,ink:.railwayAccent,
                              paper:Color.railwayCanvas,dashedLegs:[0]).frame(height:145)
            Text(part.source).font(.caption).foregroundStyle(.secondary)
        }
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
    let supplied:[NationalJourneyPaths.MapAlternative]?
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
    init(rideID:UUID,from:String,to:String,kilometres:Double? = nil,train:String = "",autoID:String = "",eligible:Set<String>? = nil,wholeRide:RailJourney? = nil,supplied:[NationalJourneyPaths.MapAlternative]? = nil,onConfirmNext:(() -> Void)? = nil,onChange:(() -> Void)? = nil) {
        self.supplied=supplied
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
                if let supplied {
                    candidates=supplied
                } else if let ride = wholeRide {
                    let result = try await PassportLineAtlas.rideOptions(ride)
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
                message = autoID.isEmpty ? "暂未找到可用轨迹，可补查历史停站。" : "当前已按参考轨迹绘出，暂无其他走向。"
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
            } else {
                Text(message.isEmpty ? "读取本机轨迹…" : message).font(.caption)
                if !message.isEmpty,!choice.isEmpty,onChange != nil {
                    Button("撤销选择") {choice="";preview="";onChange?()}
                }
            }
    }
}

struct PassportReviewBatch: Identifiable {
    struct Item {
        let missing: PassportFootprint.Missing
        let gap: PassportRouteCoverage.Gap?
        var join: Int? = nil
    }
    let id = UUID()
    let items: [Item]
    init(_ missing: [PassportFootprint.Missing]) {
        items = missing.filter{$0.coverage?.needsReview != false}.flatMap { row in
            if let coverage = row.coverage {
                let gaps = coverage.gaps.map { Item(missing:row, gap:$0) }
                let joins = coverage.brokenJoinIndices.filter { !coverage.overviewJoinIndices.contains($0) }
                    .map { Item(missing:row,gap:nil,join:$0) }
                if !gaps.isEmpty || !joins.isEmpty { return gaps + joins }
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
                                train:ride.train,eligible:row.coverage?.eligibleChoices[gap.id],supplied:row.coverage?.referenceChoices[gap.id],onConfirmNext:{index+=1},onChange:changed)
                        } else if let i = item.join, let c = row.coverage {
                            Text("核对接续  \(c.stopNames[i-1]) → \(c.stopNames[i]) → \(c.stopNames[i+1])").fontWeight(.medium)
                            Text("两侧均有轨迹，站内接续待核。").font(.caption)
                            PassportPartialRouteView(coverage:c,rideID:ride.id,kilometres:row.timetable?.kilometres ?? [],train:ride.train,onChange:changed)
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
