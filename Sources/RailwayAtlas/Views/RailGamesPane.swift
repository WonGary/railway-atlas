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

private struct RailShortcutButton: UIViewRepresentable {
    let game: ExperienceTab
    let size: CGFloat
    let open: () -> Void
    func makeUIView(context:Context) -> UIButton {
        let button=UIButton(type:.system)
        button.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return button
    }
    func updateUIView(_ button:UIButton,context:Context) {
        button.setTitle(game.title,for:.normal)
        button.titleLabel?.font = .systemFont(ofSize:size,weight:.medium)
        button.titleLabel?.adjustsFontSizeToFitWidth=true
        button.tintColor = .label
        button.accessibilityIdentifier="rail-game-entry-"+game.rawValue
        let action=UIAction(identifier:.init("atlas.open."+game.rawValue)) { [open] _ in open() }
        button.addAction(action,for:.touchUpInside)
    }
}

struct RailGameShortcuts: View {
    let open: (ExperienceTab) -> Void
    @Environment(\.atlasUIScale) private var scale
    @ScaledMetric(relativeTo: .caption) private var captionSize: CGFloat = 13

    private func row(_ games:[ExperienceTab],size:CGFloat) -> some View {
        HStack(spacing:5) {
            ForEach(games) { game in
                RailShortcutButton(game:game,size:size) {open(game)}
                    .frame(minWidth:max(56,size*4+12),maxWidth:.infinity)
                    .frame(height:max(44,size+16))
                    .background {Capsule().fill(.secondary.opacity(0.13)).padding(.vertical,6)}
            }
        }
    }
    var body: some View {
        let size = max(11,captionSize*scale)
        ViewThatFits(in:.horizontal) {
            row(ExperienceTab.games,size:size)
            VStack(spacing:0) {
                row([.blind,.detective],size:size)
                row([.puzzle,.daily],size:size)
            }
        }
    }
}
#endif
