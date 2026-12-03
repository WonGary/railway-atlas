#if os(macOS)
import AppKit
import RailwayCore
import SwiftUI

/// `--ui-smoke <空目录> --interface-screens`：在沙盒里用合成行程渲染漫游窗口和设置窗口，
/// 供界面改版前后对照。不读个人护照、不读钥匙串，不写相册；启动时建议附加
/// `-railway-atlas-paper-use-local-passenger NO`，让本人信息开关保持关闭。
@MainActor
enum InterfaceScreens {
    static let flag = "--interface-screens"

    static func run(store: RailwayMapStore, directory: URL) async throws {
        let passport = JourneyStore(directory: directory.appendingPathComponent("screens-passport", isDirectory: true))
        for ride in sampleRides() { _ = passport.save(ride) }
        let model = ExperienceStore(directory: directory.appendingPathComponent("screens-experiences", isDirectory: true))
        if let ride = passport.journeys.first(where: { $0.train == "G337" }) { model.postcardDraft = ride }
        store.uiScale = 1
        for (tab, size) in [(ExperienceTab.passport, CGSize(width: 1080, height: 830)),
                            (.postcard, CGSize(width: 1080, height: 830)),
                            (.postcard, CGSize(width: 1600, height: 1000))] {
            model.tab = tab
            let view = ExperienceRootView(model: model, passport: passport, map: store)
                .environmentObject(store)
                .background(Color(nsColor: .windowBackgroundColor))
            try await snapshot(view, size: size, name: "exp-\(tab.rawValue)-\(Int(size.width))", in: directory)
        }
        let assistant = AssistantStore(), config = ConfigurationStore(url: directory.appendingPathComponent("screens-config.json"))
        config.bind(map: store, assistant: assistant)
        for page in AtlasSettingsView.Page.allCases {
            let view = AtlasSettingsView(initialPage: page)
                .environmentObject(store).environmentObject(assistant).environmentObject(config)
                .background(Color(nsColor: .windowBackgroundColor))
            try await snapshot(view, size: CGSize(width: 680, height: 760), name: "settings-\(page.rawValue)", in: directory)
        }
        try Data("PASS\n".utf8).write(to: directory.appendingPathComponent("interface-screens.txt"))
    }

    private static func snapshot<V: View>(_ view: V, size: CGSize, name: String, in directory: URL) async throws {
        let content = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 60, y: 60), size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(900))
        content.layoutSubtreeIfNeeded()
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw DataError.invalid("界面截图失败：\(name)")
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }

    /// 全为合成数据，不含真实姓名或证件。
    static func sampleRides() -> [RailJourney] {
        func ride(_ date: String, _ train: String, _ from: String, _ to: String, _ time: String,
                  seatClass: String, coach: String, seat: String, fare: String) -> RailJourney {
            var value = RailJourney(date: date, train: train, from: from, to: to, departure: time, status: .travelled, source: "界面样例")
            var ticket = PassportTicket()
            ticket.seatClass = seatClass; ticket.coach = coach; ticket.seat = seat; ticket.fare = fare
            ticket.passengerOwner = .mine
            value.ticket = ticket
            return value
        }
        return [
            ride("2026-12-03", "G337", "北京西", "南昌西", "08:05", seatClass: "二等座", coach: "05", seat: "12F", fare: "553.00"),
            ride("2026-11-26", "D174", "陇南", "广元", "13:22", seatClass: "二等座", coach: "03", seat: "07A", fare: "68.50"),
            ride("2026-10-15", "K1167", "麻城", "南昌", "21:40", seatClass: "硬卧", coach: "11", seat: "03下铺", fare: "112.50"),
            ride("2026-09-02", "G7311", "上海虹桥", "杭州东", "09:12", seatClass: "一等座", coach: "02", seat: "06C", fare: "117.00"),
        ]
    }
}
#endif
