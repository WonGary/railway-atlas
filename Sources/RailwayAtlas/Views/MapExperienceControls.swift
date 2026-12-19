import RailwayCore
import SwiftUI

struct MapExperienceControls: View {
    @ObservedObject var player: RailMapPlayback
    var onCollapse: (() -> Void)?

    var body: some View {
        if let mode = player.mode {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(mode == .train ? (player.timetable?.train ?? "沿线旅行") : (player.region?.title ?? "线路时光机"),
                          systemImage: mode == .train ? "tram.fill" : "clock.arrow.circlepath").font(.headline)
                        .accessibilityIdentifier("map-playback-title")
                        .accessibilityValue(player.timetable.map { "\($0.serviceDate) \($0.stops.first?.station ?? "") → \($0.stops.last?.station ?? "")" } ?? "")
                    Text(mode == .train ? RailTimetable.clock(player.seconds) : player.date)
                        .font(.system(.title3, design: .monospaced).weight(.medium))
                    Spacer()
                    #if os(macOS)
                    Button("返回漫游") { AtlasWorkspaceMode.show(.experiences) }
                        .buttonStyle(.borderless).atlasFont(.caption)
                        .help("切到铁道漫游")
                    #endif
                    if let onCollapse {
                        Button(action: onCollapse) {
                            Image(systemName: "chevron.down")
                                #if os(iOS)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                                #endif
                        }
                            .buttonStyle(.plain)
                            .help("收起播放栏")
                            .accessibilityLabel("收起播放栏")
                            .atlasMapActionID("collapse-map-player")
                    }
                    Button { player.stop() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("退出地图漫游")
                }
                if mode == .train, let train = player.timetable {
                    Text(player.trainStatus).font(.subheadline)
                    Text(player.runDetails).font(.caption.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("train-run-details")
                    Slider(value: Binding(get: { player.seconds }, set: { player.seek($0) }),
                           in: Double(train.start * 60)...Double(train.end * 60))
                    HStack {
                        playbackButton
                        Picker("倍速", selection: $player.speed) {
                            ForEach([1.0, 10, 60, 300, 900], id: \.self) { Text("\(Int($0))×").tag($0) }
                        }.frame(width: 140)
                        Toggle("跟随列车", isOn: Binding(get: { player.follow }, set: { value in
                            if value { player.resumeFollowing() } else { player.browse() }
                        })).font(.caption)
                        Spacer()
                    }
                    if player.hasNightEstimate {
                        Toggle("模拟夜间待避", isOn:$player.simulateNightWait).font(.caption)
                        Text(player.simulationNote).font(.caption).foregroundStyle(.secondary)
                    }
                    RideGuideControls(player: player, guide: player.guide)
                    Text("\(train.serviceDate) · 24 小时制 · 沿轨道按时刻插值，非实时定位")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Slider(value: Binding(get: { Double(player.historyIndex) }, set: { player.seek($0) }),
                           in: 0...Double(max(1, player.historyDates.count - 1)), step: 1)
                    HStack {
                        playbackButton
                        Text("\(player.visibleSegmentCount) 个已开通区段").font(.caption)
                        Spacer()
                        Toggle("显示日期未知区段", isOn: $player.showUnknown).font(.caption)
                    }
                    Text("OSM 区段开通日期 · 现存几何的建设演变视图 · 灰虚线为日期未知，不计入历史路网")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .atlasMapControl(.playback, radius: 16)
            #if os(macOS)
            .accessibilityIdentifier("main-map-experience-controls")
            #endif
        }
    }
    private var playbackButton: some View {
        Button { player.toggle() } label: {
            Label(player.playing ? "暂停" : "播放", systemImage: player.playing ? "pause.fill" : "play.fill")
        }.buttonStyle(.borderedProminent)
    }
}

#if os(iOS)
/// Keep the map visible during a ride. Full details are a separate, user-opened sheet.
private struct AtlasRideTouchStyle: ButtonStyle {
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct MobileRideBar: View {
    @ObservedObject var player: RailMapPlayback
    let height: CGFloat
    let collapse: () -> Void
    @State private var detail = false

    var body: some View {
        if let train = player.timetable {
            let short = height < 146 || UIDevice.current.userInterfaceIdiom == .pad
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(train.train).font(.system(size: 19, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.62).lineLimit(1)
                        .accessibilityIdentifier("map-playback-title")
                        .accessibilityValue("\(train.serviceDate) \(train.stops.first?.station ?? "") → \(train.stops.last?.station ?? "")")
                    Text(RailTimetable.clock(player.seconds, includeSeconds: !short))
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                    if short {
                        Text(player.trainStatus).font(.system(size:13,weight:.medium))
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                    Spacer(minLength: 0)
                    Button(action: collapse) { Image(systemName:"chevron.down").frame(width:44,height:44).contentShape(Rectangle()) }
                        .accessibilityLabel("收起播放栏").atlasMapActionID("collapse-map-player")
                    Button { player.stop() } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44).contentShape(Rectangle()) }
                        .accessibilityLabel("退出地图漫游")
                }
                if !short {
                    HStack(spacing: 6) {
                        Text(player.trainStatus).font(.system(size: 14,weight:.medium)).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        Text(player.nextCall).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(height:20)
                }
                if !short { scrubber }
                HStack(spacing: 4) {
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .frame(width:40,height:36).background(.tint,in:Capsule()).foregroundStyle(.white)
                    }.accessibilityLabel(player.playing ? "暂停" : "播放")
                    Menu {
                        Picker("倍速",selection:$player.speed) {
                            ForEach([1.0,10,60,120,300,900],id:\.self) { Text("\(Int($0))×").tag($0) }
                        }
                    } label: { Text("\(Int(player.speed))×").frame(minWidth:52,minHeight:44).contentShape(Rectangle()) }
                    if short { scrubber } else { Text(player.liveSpeed).font(.caption.monospacedDigit()).frame(maxWidth:.infinity) }
                    Button { if player.follow { player.browse() } else { player.resumeFollowing() } } label: {
                        Label("跟随",systemImage:player.follow ? "location.fill" : "location")
                            .fixedSize().padding(.horizontal,8).frame(height:36)
                            .background(player.follow ? Color.accentColor.opacity(0.16) : .clear,in:Capsule()).contentShape(Rectangle())
                    }.accessibilityLabel("跟随列车").accessibilityValue(player.follow ? "开启" : "关闭")
                    Button { detail = true } label: { Label("详情",systemImage:"ellipsis.circle").fixedSize().frame(minWidth:56,minHeight:44).contentShape(Rectangle()) }
                        .accessibilityIdentifier("ride-details")
                }.font(.system(size:14,weight:.medium))
            }
            .buttonStyle(AtlasRideTouchStyle())
            .padding(.horizontal,12).padding(.vertical,short ? 2 : 6)
            .frame(maxWidth:430)
            .atlasMapControl(.playback,radius:18)
            .accessibilityElement(children:.contain)
            .accessibilityIdentifier("ride-compact")
            .sheet(isPresented:$detail) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            Text(player.trainStatus).font(.headline)
                            Text(player.runDetails).monospacedDigit().accessibilityIdentifier("train-run-details")
                            if player.hasNightEstimate {
                                Toggle("模拟夜间待避", isOn:$player.simulateNightWait)
                            }
                            Text(player.simulationNote).font(.caption).foregroundStyle(.secondary)
                            RideGuideControls(player:player,guide:player.guide)
                            Text("\(train.serviceDate) · 按时刻模拟，非实时定位").font(.caption)
                        }.padding()
                    }.navigationTitle(train.train).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { detail=false }.accessibilityIdentifier("close-ride-details") }
                }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
            }
        }
    }
    private var scrubber: some View {
        Slider(value:Binding(get:{player.seconds},set:{player.seek($0)}),
               in:Double((player.timetable?.start ?? 0)*60)...Double(max((player.timetable?.start ?? 0)+1,player.timetable?.end ?? 1)*60))
            .frame(height:30).accessibilityLabel("乘车进度")
    }
}
#endif
