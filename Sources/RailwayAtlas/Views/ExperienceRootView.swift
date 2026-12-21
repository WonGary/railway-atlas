import RailwayCore
import SwiftUI

private enum ExperienceGroup: String, CaseIterable {
    case journal = "旅行记录", explore = "探索", games = "游戏"

    var tabs: [ExperienceTab] {
        switch self {
        case .journal: [.passport, .postcard]
        case .explore: [.simulation, .history]
        case .games: [.guess] + ExperienceTab.games
        }
    }
}

struct ExperienceRootView: View {
    @StateObject private var model: ExperienceStore
    @StateObject private var passport: JourneyStore
    @Environment(\.dismiss) private var dismiss
    private let map: RailwayMapStore?

    init(model: ExperienceStore? = nil, passport: JourneyStore? = nil, map: RailwayMapStore? = nil) {
        _model = StateObject(wrappedValue: model ?? ExperienceStore())
        _passport = StateObject(wrappedValue: passport ?? JourneyStore())
        self.map = map
    }
    @Environment(\.atlasSizing) private var sizing
    private var experienceScale: Double {
        #if os(iOS)
        map?.uiScale ?? 1
        #else
        min(1.6, (map?.uiScale ?? 1) + 0.12)
        #endif
    }
    var body: some View {
        Group {
            #if os(macOS)
            HStack(spacing: 0) {
                navigation.frame(width: max(166,200*(map?.sizing.panelScale ?? 1)))
                Divider()
                content
            }
            .frame(minWidth: 940, minHeight: 680)
            #else
            NavigationStack {
                VStack(spacing: 0) {
                    // 项目改横向标签，一行滚动，不再藏进下拉。
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ExperienceGroup.allCases.flatMap(\.tabs)) { tab in
                                Button { model.tab = tab } label: {
                                    Label(tab.title, systemImage: tab.icon)
                                        .atlasFont(.caption.weight(model.tab == tab ? .semibold : .regular))
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(model.tab == tab ? Color.railwayAccent.opacity(0.15) : Color.secondary.opacity(0.10),
                                                    in: Capsule())
                                        .foregroundStyle(model.tab == tab ? Color.railwayAccent : .primary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("experience-tab-\(tab.rawValue)")
                                .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
                            }
                        }.padding(.horizontal, 12)
                    }.padding(.vertical, 6)
                    content
                }
                .navigationTitle("铁道漫游")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            }
            #endif
        }
        .font(AtlasFont.body.resolved((map?.sizing ?? InterfaceSizing()).font(experienceScale)))
        .environment(\.atlasUIScale, experienceScale)
        .environmentObject(model)
        .environmentObject(passport)
        .tint(.railwayAccent)
        .task { model.map = map; await model.load() }
        .accessibilityIdentifier("railway-experiences")
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                RailwayAtlasMark(size: 28)
                Text("铁道漫游").atlasFont(.headline)
            }.padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ExperienceGroup.allCases, id: \.self) { group in
                        Text(group.rawValue).atlasFont(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 10).padding(.top, 10).accessibilityAddTraits(.isHeader)
                        ForEach(group.tabs) { item in
                            navigationButton(item)
                        }
                    }
                }
            }
        }.padding(.horizontal, 14).background(.quaternary.opacity(0.2))
    }

    private func navigationButton(_ item: ExperienceTab) -> some View {
        Button { model.tab = item } label: {
            Label(item.title, systemImage: item.icon)
                .atlasFont(.system(size: 13, weight: model.tab == item ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8*sizing.buttonScale).padding(.vertical, 6*sizing.buttonScale)
                .background(model.tab == item ? Color.railwayAccent.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .foregroundStyle(model.tab == item ? Color.railwayAccent : .primary)
        .accessibilityAddTraits(model.tab == item ? .isSelected : [])
        .accessibilityIdentifier("experience-tab-\(item.rawValue)")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.tab.title).atlasFont(.title2.weight(.semibold))
                .help(model.tab.subtitle)
                .padding(.horizontal, AtlasMetrics.xl).padding(.top, AtlasMetrics.l).padding(.bottom, AtlasMetrics.s)
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle").atlasFont(.caption)
                    .foregroundStyle(.orange).padding(.horizontal, 28).padding(.bottom, 12)
            }
            if ExperienceTab.games.contains(model.tab) {
                RailGamesPane(game: model.tab.rawValue, map: map)
            } else if model.tab == .postcard {
                RailwayPostcardView()
            } else {
                ScrollView {
                    Group {
                        switch model.tab {
                        case .guess: CityGuessView()
                        case .passport: RailwayPassportView()
                        case .postcard: RailwayPostcardView()
                        case .history: RailwayTimeMachineView()
                        case .simulation: RailwaySimulationView()
                        case .blind, .detective, .puzzle, .daily: EmptyView()
                        }
                    }.padding(.horizontal, AtlasMetrics.xl).padding(.bottom, AtlasMetrics.xl).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ExperienceSourceView: View {
    let source: RailEvidence
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let url = URL(string: source.url), ["https", "http"].contains(url.scheme) {
                Link(destination: url) { Label(source.title, systemImage: "arrow.up.right.square") }
                    .atlasFont(.caption)
            } else { Text(source.title).atlasFont(.caption) }
            if source.url.isEmpty { Text("原记录未提供网址").atlasFont(.caption2).foregroundStyle(.secondary) }
            Text(source.retrievedOn.isEmpty ? "原记录未提供查阅日期" : "查阅于 \(source.retrievedOn)").atlasFont(.caption2).foregroundStyle(.secondary)
            if !source.note.isEmpty { Text(source.note).atlasFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct SilhouetteCanvas: View {
    let silhouette: RailSilhouette
    var ink: Color = Color(red: 0.83, green: 0.93, blue: 0.89)
    var grid = true
    var body: some View {
        Canvas { context, size in
            if grid {
                var gridPath = Path()
                for x in stride(from: 0.0, through: size.width, by: 32) {
                    gridPath.move(to: CGPoint(x: x, y: 0)); gridPath.addLine(to: CGPoint(x: x, y: size.height))
                }
                for y in stride(from: 0.0, through: size.height, by: 32) {
                    gridPath.move(to: CGPoint(x: 0, y: y)); gridPath.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(gridPath, with: .color(ink.opacity(0.06)), lineWidth: 0.5)
            }
            let side = max(1, min(size.width, size.height) - 44)
            func project(_ p: RailSilhouette.Point) -> CGPoint {
                CGPoint(x: (size.width - side) / 2 + p.x * side, y: (size.height - side) / 2 + p.y * side)
            }
            for points in silhouette.paths {
                guard let first = points.first else { continue }
                var path = Path(); path.move(to: project(first))
                for point in points.dropFirst() { path.addLine(to: project(point)) }
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("城市轨道线形，无底图、站名、线路颜色或地理坐标")
        .accessibilityIdentifier("anonymous-railway-shape")
    }
}

struct CityGuessView: View {
    @EnvironmentObject private var model: ExperienceStore
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("形状挑战", systemImage: "puzzlepiece").atlasFont(.headline)
                Spacer()
                Text("\(model.correctAnswers) / \(model.roundsAnswered) 答对").atlasFont(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("全国 \(model.cities.filter { !$0.cached }.count) 城 · 缓存扩展 \(model.cities.filter(\.cached).count) 城")
                    .atlasFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("加入世界缓存题库", isOn: $model.includesWorldCache).atlasFont(.caption)
                Button("读取缓存") { Task { await model.refreshCachedCities() } }
                    .disabled(model.quizLoading)
            }
            if let round = model.round {
                ZStack(alignment: .bottomLeading) {
                    SilhouetteCanvas(silhouette: round.silhouette)
                    Text("NETWORK / \(String(format: "%03d", model.roundsAnswered + (model.guessed == nil ? 1 : 0)))")
                        .atlasFont(.system(size: 10, design: .monospaced)).tracking(2)
                        .foregroundStyle(.white.opacity(0.65)).padding(18)
                }
                .frame(height: 350)
                .background(Color(red: 0.055, green: 0.13, blue: 0.17), in: RoundedRectangle(cornerRadius: 16))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Array(round.choices.enumerated()), id: \.offset) { index, city in
                        Button { model.answer(city) } label: {
                            HStack {
                                Text(String(UnicodeScalar(65 + index)!)).font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary).frame(width: 24)
                                Text(city).atlasFont(.headline)
                                Spacer()
                                if model.guessed != nil, city == round.answer {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                } else if model.guessed == city {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
                                }
                            }.padding(15).frame(maxWidth: .infinity)
                                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).disabled(model.guessed != nil)
                            .accessibilityIdentifier("guess-option-\(index)")
                    }
                }
                if let guessed = model.guessed {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(guessed == round.answer ? "认出来了，是\(round.answer)。" : "答案是\(round.answer)。")
                                .atlasFont(.headline)
                            Text("OSM 城市轨道概览 · \(round.sourceDate) · 数据可能存在缺线")
                                .atlasFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("下一城", systemImage: "arrow.right") { model.nextRound() }.buttonStyle(.borderedProminent)
                    }.accessibilityIdentifier("guess-reveal")
                } else {
                    Text("只保留线形；隐藏底图、站名、线路颜色、坐标和真实比例。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Toggle("下一题随机旋转", isOn: $model.rotatesGuess).toggleStyle(.checkboxIfAvailable)
                        .atlasFont(.caption)
                    Spacer()
                    Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        .atlasFont(.caption2)
                }
            } else {
                ContentUnavailableView("正在准备城市题库", systemImage: "point.3.connected.trianglepath.dotted",
                                       description: Text("使用随应用提供的轨道线形，游戏中无需联网。"))
            }
        }
    }
}

private struct AdaptiveCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        Toggle(configuration).toggleStyle(.checkbox)
        #else
        Toggle(configuration).toggleStyle(.switch)
        #endif
    }
}
private extension ToggleStyle where Self == AdaptiveCheckboxStyle {
    static var checkboxIfAvailable: Self { .init() }
}

#if os(macOS)
struct ExperienceCommands: Commands {
    let select: (ExperienceTab) -> Void
    var body: some Commands {
        CommandMenu("漫游") {
            Button("打开铁道漫游") { AtlasWorkspaceMode.show(.experiences) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button(ExperienceTab.simulation.title) { select(.simulation); AtlasWorkspaceMode.show(.experiences) }
            Divider()
            ForEach(ExperienceTab.games) { tab in
                Button(tab.title) { select(tab); AtlasWorkspaceMode.show(.experiences) }
            }
        }
    }
}
#endif
