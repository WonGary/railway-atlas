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
    @AppStorage private var choice: String
    @State private var options: [NationalJourneyPaths.MapAlternative] = []
    @State private var open = false
    @State private var message = ""
    init(rideID:UUID,from:String,to:String) {
        self.from=from; self.to=to
        _choice = AppStorage(wrappedValue:"", "passport-map-option/\(rideID.uuidString)/\(from)/\(to)")
    }
    var body: some View {
        DisclosureGroup("参考径路 · \(from) → \(to)",isExpanded:$open) {
            if let first = options.first {
                Picker("显示径路",selection:$choice) {
                    Text("自动 · 最短候选").tag("")
                    ForEach(Array(options.enumerated()),id:\.element.id) { i, option in
                        Text("方案 \(i+1) · \(Int(option.kilometres.rounded())) km").tag(option.id)
                    }
                }
                let selected = options.first { $0.id == choice } ?? first
                JourneyContextMap(legs:[selected.points],from:from,to:to,ink:.railwayAccent,paper:Color.railwayCanvas)
                    .frame(height:180)
                Text("取自其他列车的公开轨迹，供参考，不计入已核实行程里程。").font(.caption)
            } else { Text(message.isEmpty ? "读取本机轨迹…" : message).font(.caption) }
        }.task(id:open) {
            guard open, options.isEmpty else { return }
            do {
                options = try await NationalJourneyPaths.shared.mapAlternatives(from:from,to:to)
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
