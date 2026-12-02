import RailwayCore
import SwiftUI

struct PassportPartialRouteView: View {
    let coverage: PassportRouteCoverage

    var body: some View {
        VStack(alignment:.leading, spacing:5) {
            Text("相邻停站之间，已匹配 \(coverage.matched) / \(coverage.total) 段。")
                .font(.caption.weight(.semibold))
            ForEach(coverage.runs) { run in
                PassportPartialMap(run:run,initiallyOpen:run.id==coverage.runs.first?.id)
            }
            ForEach(coverage.gaps) { gap in
                Text("缺口：\(gap.from) → \(gap.to) · \(gap.reason)").foregroundStyle(.secondary)
            }
            if !coverage.brokenJoins.isEmpty {
                Text("站内未接通：\(coverage.brokenJoins.joined(separator:"、"))。两侧分别显示。")
            }
        }.font(.caption)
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
