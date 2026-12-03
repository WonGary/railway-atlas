import RailwayCore
import SwiftUI

struct PassportPartialRouteView: View {
    let coverage: PassportRouteCoverage
    var rideID: UUID?

    var body: some View {
        VStack(alignment:.leading, spacing:5) {
            Text("相邻停站之间，已匹配 \(coverage.matched) / \(coverage.total) 段。")
                .font(.caption.weight(.semibold))
            ForEach(coverage.runs) { run in
                PassportPartialMap(run:run,initiallyOpen:run.id==coverage.runs.first?.id)
            }
            ForEach(coverage.gaps) { gap in
                Text("缺口：\(gap.from) → \(gap.to) · \(gap.reason)").foregroundStyle(.secondary)
                if let rideID { PassportMapChoices(rideID:rideID,from:gap.from,to:gap.to) }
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
    var onChange: (() -> Void)?
    @AppStorage private var choice: String
    @State private var options: [NationalJourneyPaths.MapAlternative] = []
    @State private var open = false
    @State private var message = ""
    static func key(_ rideID: UUID, _ from: String, _ to: String) -> String {
        "passport-map-option/\(rideID.uuidString)/\(from)/\(to)"
    }
    init(rideID:UUID,from:String,to:String,kilometres:Double? = nil,train:String = "",autoID:String = "",onChange:(() -> Void)? = nil) {
        self.from=from; self.to=to; self.kilometres=kilometres; self.train=train; self.autoID=autoID; self.onChange=onChange
        _choice = AppStorage(wrappedValue:"", Self.key(rideID, from, to))
    }
    private var automatic: NationalJourneyPaths.MapAlternative? {
        kilometres == nil ? options.first
            : options.first { $0.id == autoID } ?? NationalJourneyPaths.preferredCandidate(options, train:train)
    }
    var body: some View {
        DisclosureGroup("\(kilometres == nil ? "参考径路" : "改选径路") · \(from) → \(to)",isExpanded:$open) {
            if let auto = automatic {
                Picker("显示径路",selection:$choice) {
                    Text(kilometres == nil ? "自动 · 最短候选" : "自动 · 按车型与里程").tag("")
                    ForEach(Array(options.enumerated()),id:\.element.id) { i, option in
                        Text("方案 \(i+1) · \(Int(option.kilometres.rounded())) km · \(NationalJourneyPaths.familyName(option.kilometres > 0 && option.counts == .zero ? option.families : option.mainFamilies))").tag(option.id)
                    }
                }
                let selected = options.first { $0.id == choice } ?? auto
                JourneyContextMap(legs:[selected.points],from:from,to:to,ink:.railwayAccent,paper:Color.railwayCanvas)
                    .frame(height:180)
                Text(kilometres == nil ? "取自其他列车的公开轨迹，供参考，不计入已核实行程里程。"
                     : "取自现行公开排图中其他列车的轨迹，不是乘车当日实测。改选后足迹和里程随之更新。").font(.caption)
            } else { Text(message.isEmpty ? "读取本机轨迹…" : message).font(.caption) }
        }
        .onChange(of: choice) { onChange?() }
        .task(id:open) {
            guard open, options.isEmpty else { return }
            do {
                if let kilometres {
                    options = try await NationalJourneyPaths.shared.passportCandidates(from:from,to:to,kilometres:kilometres)
                } else {
                    options = try await NationalJourneyPaths.shared.mapAlternatives(from:from,to:to)
                }
                message = "本机图库没有连接这两站的连续径路。"
                if !choice.isEmpty && !options.contains(where:{$0.id == choice}) { choice="" }
            } catch { if !Task.isCancelled { message=error.localizedDescription } }
        }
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
