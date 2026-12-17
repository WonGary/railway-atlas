import RailwayCore
import SwiftUI
import UniformTypeIdentifiers

struct PassportFootprintPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var model: ExperienceStore
    let rides: [RailJourney]
    @ObservedObject var activity: PassportActivityStore
    @ObservedObject var library: TimetableLibraryStore
    @State private var snapshot: PassportFootprint?
    @State private var retry = 0
    @State private var focus: UUID?
    @State private var syncingHistory=false
    @State private var importingHistory=false
    @State private var historyMessage=""
    @State private var mapOpen = false
    @State private var yearOpen = false
    @State private var reviewBatch: PassportReviewBatch?
    @State private var reviewChanged = false
    @AppStorage("railway-atlas-footprint-heat") private var footprintHeat = true
    @AppStorage("railway-atlas-footprint-fill") private var fill = FootprintFill.together
    private struct Input: Equatable {
        let rides: [RailJourney]
        let catalogueCount, trackCount, retry, selectionRevision: Int
        let lulu, archive: String?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实乘足迹").font(.headline)
                Spacer()
                if let snapshot, snapshot.confirmed == rides, !rides.isEmpty {
                    Button("年度回顾", systemImage: "calendar") { yearOpen = true }
                        .accessibilityIdentifier("passport-year-review")
                    if !snapshot.mapRides.isEmpty {
                        Button("在地图上看", systemImage: "map") { showMapRides(snapshot.selectedRides(focus)) }
                            .accessibilityIdentifier("passport-open-map")
                    }
                }
            }
            if rides.isEmpty {
                Text("归属本人且标为“已乘坐”的记录会出现在这里。给别人兑换的票可以留在账本。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if let snapshot, snapshot.confirmed == rides {
                let auto = snapshot.sections.filter(\.assembled)
                if !snapshot.mapRides.isEmpty {
                    Text("累计约 \(km(snapshot.metres)) km").font(.title3.weight(.semibold)).monospacedDigit()
                    let partialCount=snapshot.mapRides.filter(\.partial).count
                    let completeCount=snapshot.mapRides.count-partialCount
                    Text("全览连续 \(completeCount) 程 · 部分绘出 \(partialCount) 程 · 暂无轨迹 \(rides.count-snapshot.mapRides.count) 程")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("计入里程 \(snapshot.sections.count) 程，含参考轨迹约 \(km(snapshot.inferredMetres)) km。")
                        .font(.caption).foregroundStyle(.secondary)
                    if completeCount>snapshot.sections.count {
                        Text("另有 \(completeCount-snapshot.sections.count) 程已按参考径路接通，仅展示，不计里程。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if snapshot.mapRides.count > 1 {
                        Picker("地图区间", selection: $focus) {
                            Text("全部实乘区间").tag(Optional<UUID>.none)
                            ForEach(snapshot.mapRides) { s in
                                Text("\(s.journey.date) · \(s.journey.train) · \(s.journey.from) → \(s.journey.to)").tag(Optional(s.id))
                            }
                        }
                    }
                    let sections = snapshot.selectedRides(focus)
                    if let s = sections.first, sections.count == 1 {
                        PassportOverviewMap(rides:sections, heat:footprintHeat)
                            .frame(height: 200).accessibilityIdentifier("passport-section-map")
                            .contentShape(Rectangle()).onTapGesture { showMapRides(sections) }
                        Text("\(s.journey.train) · \(s.journey.from) → \(s.journey.to) · 已绘约 \(km(s.drawMetres)) km\(s.partial ? "（区段未接全）":"")")
                            .font(.caption)
                        if let original=snapshot.sections.first(where:{$0.id==s.id}),let ev=original.evidence,original.assembled || ev.title.contains("历史") {
                            Text(ev.title+" · "+ev.note).font(.caption2).foregroundStyle(.secondary)
                        }
                    } else {
                        PassportOverviewMap(rides:sections, heat:footprintHeat).frame(height: 225)
                            .contentShape(Rectangle()).onTapGesture { showMapRides(sections) }
                            .help("点按在主地图查看")
                    }
                    FootprintControls(heat: $footprintHeat, fill: $fill)
                    Text("\(CardGeography.credit) · 中国铁路 GTFS / © OpenStreetMap contributors").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("实乘里程待匹配").font(.subheadline)
                }
                if auto.contains(where: { !$0.inferred.isEmpty }) {
                    DisclosureGroup("自动补全 · \(auto.filter { !$0.inferred.isEmpty }.count) 条") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("参考径路取自现行公开排图。多个走向可以逐段核对，手动选择会留有标记。")
                                .foregroundStyle(.secondary)
                            ForEach(auto.filter { !$0.inferred.isEmpty }) { section in
                                let ride = section.journey
                                Text("\(ride.date) · \(ride.train) · \(ride.from) → \(ride.to)").fontWeight(.medium)
                                ForEach(section.inferred) { part in
                                    PassportResolvedPreview(part:part)
                                    PassportMapChoices(rideID: ride.id, from: part.from, to: part.to, kilometres: part.kilometres,
                                                       train: ride.train, autoID: part.manual ? "" : part.choice,
                                                       eligible:section.eligibleChoices[part.id],
                                                       wholeRide:section.usesWholeRideChoice ? ride : nil,
                                                       supplied:section.referenceChoices[part.id]) { retry += 1 }
                                    Text(part.source).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }.font(.caption).padding(.top, 5)
                    }
                    .accessibilityIdentifier("passport-auto-completed")
                }
                if !snapshot.missing.isEmpty {
                    if !snapshot.unresolved.isEmpty {
                        Button("连续核查 \(snapshot.unresolved.count) 程缺口",systemImage:"list.bullet.rectangle") {
                            reviewChanged = false
                            reviewBatch = PassportReviewBatch(snapshot.unresolved)
                        }.accessibilityIdentifier("passport-review-queue")
                    }
                    let complete=snapshot.missing.filter{$0.coverage?.needsReview==false}
                    if !complete.isEmpty {
                        DisclosureGroup("已补全的参考径路 · \(complete.count) 程") {
                            ForEach(complete) { item in
                                let j=item.journey
                                DisclosureGroup("\(j.date) · \(j.train) · \(j.from) → \(j.to)") {
                                    if let c=item.coverage {
                                        PassportPartialRouteView(coverage:c,rideID:j.id,kilometres:item.timetable?.kilometres ?? [],
                                            train:j.train,onChange:{retry+=1},wholeRide:item.timetable==nil ? j:nil,mainMap:model.map)
                                    }
                                }
                            }
                        }.font(.caption)
                    }
                    PassportFlow {
                    Button("导入历史停站",systemImage:"tray.and.arrow.down") { importingHistory=true }
                    Button("按调图期补站",systemImage:"calendar.badge.plus") {
                        syncingHistory=true
                        Task {
                            defer { syncingHistory=false }
                            do {
                                let result = try await model.historicalPassengerRoutes.prepareEditions(snapshot.missing.map(\.journey))
                                historyMessage = "已就绪 \(result.ready) 期公开排图，\(result.failed) 期下载失败。"
                                retry += 1
                            } catch { historyMessage=error.localizedDescription }
                        }
                    }.disabled(syncingHistory)
                    Button("按车次补快照",systemImage:"clock.arrow.circlepath") {
                        syncingHistory=true
                        Task {
                            defer{syncingHistory=false}
                            do {
                                let n=try await model.historicalPassengerRoutes.prepare(snapshot.missing.map(\.journey))
                                historyMessage="已查到 \(n.found) 份车次时刻，\(n.empty) 份没有此车次，\(n.unavailable) 份暂不可用。"
                                retry+=1
                            } catch {historyMessage=error.localizedDescription}
                        }
                    }.disabled(syncingHistory)
                    }.controlSize(.small)
                    Text(syncingHistory ? "正在查询历史车次快照…" : "查询只发送公共车次号和版本号，不发送票面、乘车日期或上下车站。已缓存的时刻可离线使用。")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !historyMessage.isEmpty {Text(historyMessage).font(.caption)}
                    let dated=snapshot.missing.filter { $0.timetable?.referenceOnly == false }.count
                    let references=snapshot.missing.filter { $0.timetable?.referenceOnly == true }.count
                    if dated+references>0 {
                        Text("\(dated) 条已查到当期停站，\(references) 条有其他版次供核对，另有 \(snapshot.missing.count-dated-references) 条待补时刻。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !snapshot.unresolved.isEmpty {
                    DisclosureGroup("仍有缺口 · \(snapshot.unresolved.count) 程") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(snapshot.unresolved) { item in
                                let title="\(item.journey.date) · \(item.journey.train) · \(item.journey.from) → \(item.journey.to)"
                                if let ev=item.timetable {
                                    DisclosureGroup(title) {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(ev.table.stops.map(\.station).joined(separator:" → "))
                                            if let km=ev.kilometres.last {Text("\(ev.corridorDistance ? "经由参考里程" : "区间计价里程")：\(km) 公里。未计入地图轨道里程。")}
                                            else {Text(ev.referenceOnly ? "此版的停站供核对，仍缺乘车日时刻。" : "已查到乘车日站序，来源未提供可核对的区间里程。")}
                                            if let coverage=item.coverage {
                                                #if os(macOS)
                                                PassportPartialRouteView(coverage:coverage,rideID:item.journey.id,kilometres:ev.kilometres,train:item.journey.train,onChange:{ retry += 1 },mainMap:model.map)
                                                #else
                                                PassportPartialRouteView(coverage:coverage,rideID:item.journey.id,kilometres:ev.kilometres,train:item.journey.train,onChange:{ retry += 1 })
                                                #endif
                                            }
                                            else { PassportMapChoices(rideID:item.journey.id,from:item.journey.from,to:item.journey.to) }
                                            if let issue=item.coverageIssue, issue != item.reason { Text("分段核对：\(issue)") }
                                            Text("\(ev.table.source.title)\n\(ev.table.source.note)").foregroundStyle(.secondary)
                                            if item.coverage==nil {Text(item.reason).foregroundStyle(.secondary)}
                                        }.textSelection(.enabled)
                                    }
                                } else if item.coverageIssue == nil {
                                    Text("\(title)\n\(item.coverageIssue ?? item.reason)").textSelection(.enabled)
                                    PassportMapChoices(rideID:item.journey.id,from:item.journey.from,to:item.journey.to,
                                                       train:item.journey.train,wholeRide:item.journey) { retry += 1 }
                                } else {
                                    Text("\(title)\n\(item.coverageIssue ?? item.reason)").textSelection(.enabled)
                                }
                            }
                            Button("重新检查本机径路") { retry += 1 }
                        }.font(.caption).padding(.top, 5)
                    }
                    }
                }
                stampCollection(snapshot)
            } else {
                ProgressView("正在本机按上下车站匹配区间…").controlSize(.small)
            }
            if let message = activity.message { Text(message).font(.caption).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .fileImporter(isPresented:$importingHistory,allowedContentTypes:[.json]) { result in
            guard case let .success(url)=result else {return}
            Task {
                let access=url.startAccessingSecurityScopedResource()
                defer { if access {url.stopAccessingSecurityScopedResource()} }
                do {
                    let count=try await model.historicalPassengerRoutes.importArchiveSheets(url)
                    historyMessage="已加入 \(count) 份历史停站资料。"; retry+=1
                } catch { historyMessage="导入历史停站资料失败。\(error.localizedDescription)" }
            }
        }
        .background(Color.railwayAccent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
        .sheet(item:$reviewBatch,onDismiss:{
            if reviewChanged { retry += 1; reviewChanged = false }
        }) { batch in
            PassportReviewQueue(batch:batch) { reviewChanged = true }
        }
        .sheet(isPresented: $yearOpen) {
            if let snapshot {
                PassportYearReview(rides: rides, sections: snapshot.sections,
                                   alignment: model.map?.alignment ?? .mainlandGCJ, map: model.map, mapped:snapshot.mapRides)
            }
        }
        .sheet(isPresented: $mapOpen) {
            if let snapshot {
                PassportMapView(rides:snapshot.mapRides, alignment: model.map?.alignment ?? .mainlandGCJ, focus: focus)
            }
        }
        .task(id: Input(rides: rides, catalogueCount: model.timetables.count, trackCount: model.trackJourneys.count,
                        retry: retry, selectionRevision:model.passportRouteRevision, lulu: library.lulu?.edition, archive: library.archive?.edition)) {
            do {
                let result = try await model.passportFootprint(rides,reusing:snapshot)
                try Task.checkCancellation()
                if !result.mapRides.contains(where: { $0.id == focus }) { focus = nil }
                snapshot = result
            } catch { /* A new selection or a closed passport cancelled this load. */ }
        }
    }

    private func km(_ metres: Double) -> String {
        (metres / 1000).formatted(.number.precision(.fractionLength(1)))
    }

    private func showMapRides(_ rides:[PassportFootprint.MapRide]) {
        guard !rides.isEmpty else {return}
        #if os(macOS)
        if let map = model.map {
            let layers = FootprintTracks(rides, fill: fill).layers(heat: footprintHeat)
            guard !layers.isEmpty else { return }
            map.showFootprint(layers, summary:"\(rides.count) 程 · 里程按原记录统计 · 自动补线\(fill.title)")
            AtlasWorkspaceMode.show(.map)
        } else {
            mapOpen = true
        }
        #else
        mapOpen = true
        #endif
    }

    private func stampCollection(_ snapshot: PassportFootprint) -> some View {
        let stamps = snapshot.stamps
        let collected = stamps.filter { activity.pinned.contains($0.id) }
        return DisclosureGroup("收藏章 · 已解锁 \(stamps.count) 枚，已收藏 \(collected.count) 枚") {
            let others = stamps.filter { !activity.pinned.contains($0.id) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(collected + others) { stamp in
                    let pinned = activity.pinned.contains(stamp.id)
                    Button { activity.toggleStamp(stamp.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(stamp.name, systemImage: stamp.icon).font(.subheadline.weight(.medium))
                            Text("\(stamp.detail) · \(pinned ? "已收藏" : "可收藏")").font(.caption2)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            .background(.quaternary.opacity(pinned ? 0.7 : 0.25), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).disabled(activity.readOnly)
                    .accessibilityLabel("\(pinned ? "取消收藏" : "收藏")\(stamp.name)章")
                }
            }.padding(.top, 6)
        }
    }
}

struct FootprintControls: View {
    @Binding var heat: Bool
    @Binding var fill: FootprintFill
    var body: some View {
        PassportFlow {
            Toggle("按区段乘次染色", isOn: $heat).fixedSize()
                .accessibilityIdentifier("passport-footprint-heat")
            Picker("自动补线", selection: $fill) {
                ForEach(FootprintFill.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).fixedSize().accessibilityIdentifier("passport-footprint-fill")
        }.font(.caption)
    }
}

enum FootprintFill: String, CaseIterable {
    case together, separate, hide
    var title: String {
        switch self {
        case .together: "合画"
        case .separate: "单独着色"
        case .hide: "隐藏"
        }
    }
}

/// Only display geometry is combined. Keep mileage, route evidence and station labels on the original rides.
struct FootprintTracks {
    struct Key: Hashable {
        let count: Int
        let reference: Bool
        let mixed: Bool
    }
    struct Group {
        let key: Key
        var legs: [[Coordinate]]
    }
    private struct Edge: Hashable {
        let a, b: Int64
        let alternate: Bool
    }
    private struct Passage {
        let a, b: Coordinate
        var count: Int
        var last: UUID
        var reference: Bool
        var mixed = false
    }
    let groups: [Group]
    let maximum: Int
    let fill: FootprintFill
    private static func vertex(_ c: Coordinate) -> Int64 {
        Int64((c.latitude * 100000).rounded()) * 40000000 + Int64((c.longitude * 100000).rounded())
    }

    init(_ rides: [PassportFootprint.MapRide], fill: FootprintFill) {
        self.fill = fill
        var edges = [Edge: Int](), values = [Passage](), seen = Set<UUID>()
        for ride in rides where seen.insert(ride.id).inserted {
            for (i, leg) in ride.legs.enumerated() {
                let ref = ride.dashed.contains(i)
                if ref && fill == .hide { continue }
                for (a, b) in zip(leg, leg.dropFirst()) where a.isValid && b.isValid {
                    let u = Self.vertex(a), v = Self.vertex(b)
                    if u == v { continue }
                    let key = Edge(a: min(u, v), b: max(u, v), alternate: ref && fill == .separate)
                    if let n = edges[key] {
                        if values[n].last != ride.id {
                            values[n].count += 1
                            values[n].last = ride.id
                        }
                        if ref != values[n].reference { values[n].mixed = true }
                        if !ref { values[n].reference = false }
                    } else {
                        edges[key] = values.count
                        values.append(.init(a: a, b: b, count: 1, last: ride.id, reference: ref))
                    }
                }
            }
        }
        var runs = [Key: [[Coordinate]]]()
        for value in values {
            let key = Key(count: value.count, reference: value.reference, mixed: value.mixed)
            if let n = runs[key]?.indices.last, runs[key]?[n].last == value.a {
                runs[key]![n].append(value.b)
            } else {
                runs[key, default: []].append([value.a, value.b])
            }
        }
        maximum = runs.keys.map(\.count).max() ?? 0
        groups = runs.map { Group(key: $0.key, legs: $0.value) }.sorted {
            if $0.key.reference != $1.key.reference { return !$0.key.reference }
            return $0.key.count < $1.key.count
        }
    }

    private static let ramp = [[55,175,155],[15,126,159],[55,77,170],[140,49,145],[199,57,69]]
    static func colour(_ count: Int, maximum: Int) -> RailColor {
        let t = min(1, log(Double(max(1, count))) / log(Double(max(3, maximum)))) * Double(ramp.count - 1)
        let i = min(Int(t), ramp.count - 2)
        let components = (0..<3).map { j in
            Int((Double(ramp[i][j]) + (t - Double(i)) * Double(ramp[i+1][j] - ramp[i][j])).rounded())
        }
        return RailColor(String(format: "#%02x%02x%02x", components[0], components[1], components[2]))!
    }
    func stroke(_ key: Key, heat: Bool) -> RailStroke {
        let t = heat ? log(Double(key.count)) / log(Double(max(3, maximum))) : 0
        var color = heat ? Self.colour(key.count, maximum: maximum) : RailColor("#08668a")!
        if key.reference && fill == .separate { color = RailColor("#bd6a22")! }
        return .init(color: color, width: 2.8 + t * 2.6, dash: key.reference ? [7, 5] : key.mixed ? [14,3,2,3] : [])
    }
    func layers(heat: Bool) -> [InspectionLayer] {
        groups.map { .init(ink: $0.key.reference ? .second : .first, parts: $0.legs, customStroke: stroke($0.key, heat: heat)) }
    }
}

struct FootprintInk {
    let paper, station, city, border, route: Color
    init(_ scheme: ColorScheme) {
        let dark = scheme == .dark
        paper = dark ? Color(red:0.085, green:0.125, blue:0.15) : Color(red:0.965,green:0.97,blue:0.96)
        station = dark ? .white : Color(red:0.08,green:0.13,blue:0.16)
        city = dark ? Color(red:0.78,green:0.84,blue:0.86) : Color(red:0.26,green:0.31,blue:0.33)
        border = dark ? Color(red:0.46,green:0.56,blue:0.60) : Color(red:0.40,green:0.47,blue:0.48)
        route = dark ? Color(red:0.38,green:0.81,blue:1) : Color(red:0.02,green:0.36,blue:0.55)
    }
}

struct PassportOverviewMap: View {
    @Environment(\.colorScheme) private var scheme
    let rides:[PassportFootprint.MapRide]
    var heat = true
    init(sections:[PassportFootprint.Section],heat:Bool=true){self.init(rides:sections.map(PassportFootprint.MapRide.init),heat:heat)}
    init(rides:[PassportFootprint.MapRide],heat:Bool=true){self.rides=rides;self.heat=heat}
    @AppStorage("railway-atlas-footprint-fill") private var fill = FootprintFill.together
    var body: some View {
        let ink = FootprintInk(scheme), tracks = FootprintTracks(rides, fill: fill)
        Canvas { context, size in
            let bounds = MapBounds(points: rides.flatMap { $0.legs.flatMap { $0 } })
            let center = bounds.center, cosine = max(0.1, cos(center.latitude * .pi / 180))
            let scale = min((size.width - 40) / max(0.02, (bounds.east - bounds.west) * cosine),
                            (size.height - 35) / max(0.02, bounds.north - bounds.south))
            func point(_ lat: Double, _ lon: Double) -> CGPoint {
                .init(x: size.width / 2 + (lon - center.longitude) * cosine * scale,
                      y: size.height / 2 - (lat - center.latitude) * scale)
            }
            let halfLat = size.height / (2 * scale), halfLon = size.width / (2 * scale * cosine)
            func contours(_ runs: [CardGeography.Contours.Run]) -> Path {
                Path { p in
                    for run in runs where run.bounds[0] <= center.latitude + halfLat && run.bounds[2] >= center.latitude - halfLat
                        && run.bounds[1] <= center.longitude + halfLon && run.bounds[3] >= center.longitude - halfLon {
                        if let start = run.points.first { p.move(to: point(start[0], start[1])) }
                        for xy in run.points.dropFirst() { p.addLine(to: point(xy[0], xy[1])) }
                    }
                }
            }
            let geography = CardGeography.shared
            if let c = CardGeography.Contours.shared {
                context.stroke(contours(c.provinceLines), with: .color(ink.border), style: .init(lineWidth: 0.8, dash: [3, 2]))
                context.stroke(contours(c.coastLines + c.hainan), with: .color(ink.border), lineWidth: 0.9)
                context.stroke(contours(c.settled), with: .color(ink.border), style: .init(lineWidth: 1, dash: [6, 2, 1, 2]))
                context.stroke(contours(c.undelimited), with: .color(ink.border), style: .init(lineWidth: 1, dash: [4, 3]))
            } else if let geography {
                context.stroke(contours(geography.coastLines + geography.hainan), with: .color(ink.border), lineWidth: 0.9)
            }
            var labels = [(String, CGPoint)]()
            for group in tracks.groups {
                let style = tracks.stroke(group.key, heat: heat)
                for leg in group.legs {
                    let track = Path { p in
                        guard let start = leg.first else { return }
                        p.move(to: point(start.latitude, start.longitude))
                        for c in leg.dropFirst() { p.addLine(to: point(c.latitude, c.longitude)) }
                    }
                    context.stroke(track,with:.color(style.color.tint),style:.init(lineWidth:style.width * 0.78,lineCap:.round,lineJoin:.round,dash:style.dash.map { CGFloat($0) }))
                }
            }
            for ride in rides {
                for (name, c) in [(ride.from, ride.legs.first?.first), (ride.to, ride.legs.last?.last)] {
                    if let c { labels.append((name, point(c.latitude, c.longitude))) }
                }
            }
            var used = [CGRect](), usedNames = Set<String>()
            let screen = CGRect(origin: .zero, size: size)
            let cities = (geography?.cities ?? []).compactMap { city -> (String, CGPoint)? in
                let p = point(city.lat, city.lon)
                return screen.insetBy(dx: 12, dy: 10).contains(p) ? (city.name, p) : nil
            }
            for (i, item) in (labels + cities).enumerated() {
                let (name, location) = item, isStop = i < labels.count
                let dot = Path(ellipseIn: CGRect(x: location.x - 2, y: location.y - 2, width: 4, height: 4))
                if isStop { context.fill(dot, with: .color(ink.route)) }
                guard used.count < 14, !usedNames.contains(name) else { continue }
                let label = context.resolve(Text(name).font(.caption2).foregroundStyle(isStop ? ink.station : ink.city))
                let dim = label.measure(in: size)
                let position = CGPoint(x: max(2, min(size.width - dim.width - 2, location.x + 4)),
                                       y: max(1, min(size.height - dim.height - 1, location.y - dim.height)))
                let rect = CGRect(origin: position, size: dim).insetBy(dx: -2, dy: -1)
                if !used.contains(where: { $0.intersects(rect) }) {
                    used.append(rect); usedNames.insert(name)
                    if !isStop { context.fill(dot, with: .color(ink.city)) }
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(ink.paper.opacity(0.92)))
                    context.draw(label, at: position, anchor: .topLeading)
                }
            }
        }.background(ink.paper).clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("实乘足迹地图，共 \(rides.count) 程，可用地图区间逐程查看")
        .overlay(alignment: .bottomLeading) {
            if heat && tracks.maximum > 0 {
                HStack(spacing: 8) {
                    ForEach(Set([1,2,3,Int(sqrt(Double(tracks.maximum)).rounded()),tracks.maximum]).filter { $0 <= tracks.maximum }.sorted(), id: \.self) { n in
                        HStack(spacing: 3) {
                            Capsule().fill(FootprintTracks.colour(n, maximum: tracks.maximum).tint).frame(width: 14, height: 4)
                            Text("\(n)次")
                        }
                    }
                    if tracks.groups.contains(where: { $0.key.mixed }) { Text("点划线含参考") }
                }.font(.caption2).padding(5).background(ink.paper.opacity(0.95), in: RoundedRectangle(cornerRadius: 6)).padding(4)
            }
        }
    }
}
