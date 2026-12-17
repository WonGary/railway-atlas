import RailwayCore
import SwiftUI

struct PassengerRouteView: View {
    @EnvironmentObject private var model: ExperienceStore
    @Environment(\.dismiss) private var dismiss
    let journey: RailJourney
    @State private var route: RailTrackJourney?
    @State private var error: String?
    @State private var retry = 0
    @State private var localRevision = 0
    @State private var lastLookup = 0
    @State private var loading = true
    @State private var coverage: PassportRouteCoverage?
    @State private var evidence: HistoricalPassengerRoutes.Evidence?
    @State private var lookup = ""
    private func changedRoute() {
        localRevision += 1
        model.passportRouteRevision += 1
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(journey.from) → \(journey.to)").font(.title2.weight(.semibold))
            Text("\(journey.date) · \(journey.train) · 乘车区间").font(.subheadline).foregroundStyle(.secondary)
            if let route {
                JourneyContextMap(legs:route.legs,from:journey.from,to:journey.to,ink:.railwayAccent,paper:Color.railwayCanvas,stations:route.stations,referenceLegs:route.referenceLegs ?? [])
                    .frame(height: 290).accessibilityLabel("沿\(journey.train)径路，从\(journey.from)至\(journey.to)")
                Text("\(route.stations.joined(separator: " → "))").font(.caption).fixedSize(horizontal: false, vertical: true)
                Text("地图轨道约 \(Int(route.distance / 1000)) km · \(CardGeography.credit) · © OpenStreetMap contributors").font(.caption).foregroundStyle(.secondary)
                ExperienceSourceView(source: route.source)
            } else if loading {
                ProgressView("正在按车次匹配乘车区间…").frame(maxWidth: .infinity, minHeight: 220)
            }
            if let error, coverage == nil { Text(error).font(.caption).foregroundStyle(.orange) }
            if !lookup.isEmpty { Text(lookup).font(.caption).foregroundStyle(.secondary) }
            if let coverage {
                ScrollView {
                    PassportPartialRouteView(coverage:coverage,rideID:journey.id,kilometres:evidence?.kilometres ?? [],train:journey.train,
                        onChange:changedRoute,wholeRide:evidence == nil ? journey : nil)
                }.frame(maxHeight:280)
            } else if !loading && route == nil && evidence == nil {
                PassportMapChoices(rideID:journey.id,from:journey.from,to:journey.to,train:journey.train,wholeRide:journey,onChange:changedRoute)
            }
            HStack {
                Button("补查全程缺段并刷新") { retry += 1 }.disabled(loading)
                Button("制成明信片") { model.makePostcard(journey); dismiss() }.disabled(route == nil)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24)
        #if os(macOS)
        .frame(width: 620)
        #endif
        .task(id: [retry,localRevision]) {
            let refresh = retry != lastLookup
            lastLookup = retry
            error = nil; loading = true; lookup = ""; route = nil; coverage = nil; evidence = nil
            if refresh, model.map?.mapMode != .offline {
                do {
                    let n = try await model.historicalPassengerRoutes.prepare([journey])
                    try Task.checkCancellation()
                    lookup = "公开车次快照：找到 \(n.found) 份，未收录 \(n.empty) 份，查询失败 \(n.unavailable) 份。"
                } catch { if Task.isCancelled { return }; lookup = error.localizedDescription }
            }
            do {
                let value = try await model.passengerRoute(journey,allowNetwork:refresh,retryMissing:refresh)
                try Task.checkCancellation(); route = value; coverage = nil; loading = false
            } catch {
                guard !Task.isCancelled else {return}
                self.error = error.localizedDescription
                do {
                    let ev = try await model.historicalPassengerRoutes.evidence(for:journey)
                    try Task.checkCancellation()
                    evidence = ev
                    let partial: PassportRouteCoverage?
                    if let ev { partial = try await model.passportPartialRoute(journey,evidence:ev) }
                    else { partial = try await model.passportRiderRoute(journey) }
                    try Task.checkCancellation()
                    coverage = partial
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = error.localizedDescription
                }
                if !Task.isCancelled { loading = false }
            }
        }
    }
}
