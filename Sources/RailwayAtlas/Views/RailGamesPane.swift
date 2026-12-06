import RailwayCore
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let railGameDidOpenMap = Self("railway-atlas.games.show-main-map")
}

struct RailGamesPane: View {
    let game: String
    let map: RailwayMapStore?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var exporting = false
    @State private var card: ExperienceFile?
    @State private var filename = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error { Text(error).font(.callout).padding(.horizontal) }
            switch RailGameAssets.bundled {
            case let .success(assets):
                RailGamesWebView(game: game, assets: assets, open: { timetable, route in
                    guard let map else { throw DataError.invalid("主地图尚未打开。") }
                    try map.journeyPlayer.start(timetable, route: route)
                    #if os(macOS)
                    openWindow(id: "main-map")
                    #else
                    dismiss()
                    NotificationCenter.default.post(name: .railGameDidOpenMap, object: nil)
                    #endif
                }, export: { name, data in
                    filename = name; card = ExperienceFile(data); exporting = true
                }, report: { error = $0 })
                .accessibilityIdentifier("rail-games-web")
            case let .failure(error):
                ContentUnavailableView("游戏资料未能载入", systemImage: "shippingbox",
                                       description: Text(error.localizedDescription))
            }
        }
        .fileExporter(isPresented: $exporting, document: card, contentType: .png, defaultFilename: filename) { result in
            if case let .failure(cause) = result { error = cause.localizedDescription }
        }
    }
}

#if os(iOS)
import UIKit

struct RailGameShortcuts: View {
    let open: (ExperienceTab) -> Void
    @Environment(\.atlasUIScale) private var scale
    @ScaledMetric(relativeTo: .caption) private var captionSize: CGFloat = 13

    var body: some View {
        let size = max(11, captionSize * scale)
        let column = GridItem(.adaptive(minimum: max(56, size * 4 + 12)), spacing: 5)
        LazyVGrid(columns: [column], spacing: 0) {
            ForEach(ExperienceTab.games) { game in
                Button { open(game) } label: {
                    Text(game.title)
                        .font(.system(size: size, weight: .medium))
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(.secondary.opacity(0.13), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("rail-game-entry-" + game.rawValue)
            }
        }
    }
}
#endif
