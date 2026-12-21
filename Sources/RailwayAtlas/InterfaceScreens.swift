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

    static func checkSizing(store:RailwayMapStore,directory:URL,window:NSWindow?)async throws {
        guard let window else{throw DataError.invalid("缺少测试窗口")}
        let fixture=directory.appendingPathComponent("sample-sizing.json")
        let old=try AtlasConfiguration.decode(Data(#"{"version":1,"interface":{"uiScale":0.9,"panelWidth":335}}"#.utf8))
        guard old.interface.assistantFontScale==1,old.interface.satelliteLabelScale==1,old.interface.fontScale==1,old.interface.buttonScale==1,old.interface.panelScale==1,old.interface.spacingScale==1 else{throw DataError.invalid("旧配置尺寸不兼容")}
        try old.encoded().write(to:fixture)
        let model=RailwayMapStore(),assistant=AssistantStore(),config=ConfigurationStore(url:fixture)
        config.bind(map:model,assistant:assistant)
        guard model.uiScale==0.9, model.panelWidth==335 else{throw DataError.invalid("旧设置读取失败")}
        for (i,label) in ["超小","小","中","大","超大"].enumerated(){
            model.applySizePreset(i)
            let p=model.sizing
            guard p.fontScale==[0.85,0.95,1,1.15,1.3][i],p.buttonScale==[0.75,0.85,1,1.1,1.2][i],
                  p.panelScale==[0.8,0.9,1,1.1,1.25][i],p.spacingScale==[0.65,0.8,1,1.1,1.2][i],
                  model.panelWidth==335,model.uiScale==1 else{throw DataError.invalid("尺寸预设不正确")}
            store.applySizePreset(i)
            store.panelVisible=true;store.panelLayout = .floating
            try await Task.sleep(for:.milliseconds(400))
            if [0,2,4].contains(i){_=try await OnlineUIValidation.capture("map-"+label,directory:directory,window:window)}
        }
        model.applySizePreset(5)
        guard model.sizing.fontScale==1.2,model.controlScale==0.8,model.sizing.spacingScale==0.75,
              model.windowScale==0.95,model.sizing.assistantFontScale==1.3,model.sizing.satelliteLabelScale==1.25 else{throw DataError.invalid("大字紧凑预设错误")}
        let profile=model.sizing
        guard profile.station(.railway,highlighted:false,base:1)==1.30,
              profile.station(.metro,highlighted:false,base:1)==1.15,
              profile.station(.metro,highlighted:true,base:1)==1.35,
              profile.platformLabelScale==1.2,profile.stationLabelDensity==1 else {
            throw DataError.invalid("车站名分组字号不符")
        }
        let sample = "从成都西出发，下一站是广元。"
        for (factor, expected) in [(0.75,10.5),(1.0,14.0),(1.3,18.2),(2.0,28.0)] {
            model.sizing.assistantFontScale=factor
            let result=AssistantRichText.render(sample,scale:model.sizing.assistant(model.uiScale))
            guard let font=result.attribute(.font,at:0,effectiveRange:nil) as? NSFont,
                  abs(font.pointSize-expected)<0.01,model.sizing.satelliteLabelScale==1.25,model.controlScale==0.8
            else{throw DataError.invalid("对话字体错误")}
        }
        model.resetSizing()
        model.sizing.fontScale=1.3
        guard model.controlScale==1,model.windowScale==1 else{throw DataError.invalid("修改文字改变了按钮或浮窗")}
        model.sizing.stationLabelScale=1.4;model.sizing.transitLabelScale=0.85
        model.sizing.highlightLabelScale=1.7;model.sizing.platformLabelScale=1.25;model.sizing.stationLabelDensity=1.15
        model.sizing.satelliteLabelScale=1.55;model.sizing.assistantFontScale=1.45
        model.sizing.buttonScale=0.8;model.sizing.spacingScale=0.8;model.sizing.panelScale=1.15
        try await Task.sleep(for:.milliseconds(850))
        let restored=RailwayMapStore(),other=ConfigurationStore(url:fixture)
        other.bind(map:restored,assistant:AssistantStore())
        guard restored.sizing==model.sizing,restored.panelWidth==335,restored.windowScale==1.15 else{throw DataError.invalid("尺寸没有持久化")}
        store.applySizePreset(5);store.showSettings=true
        try await Task.sleep(for:.seconds(1))
        guard window.attachedSheet != nil else{throw DataError.invalid("设置没有打开")}
        _=try await OnlineUIValidation.capture("sizing",directory:directory,window:window)
        store.showSettings=false
        for _ in 0..<20 where window.attachedSheet != nil { try await Task.sleep(for:.milliseconds(100)) }
        store.resetSizing()
        guard store.sizing==InterfaceSizing(),store.uiScale==1 else{throw DataError.invalid("还原尺寸失败")}
        try Data("PASS 6 presets, station, metro, focus and platform groups, overview density, independent satellite and assistant scales, measured native response text at 10.5/14/18.2/28 pt, independent font, layout, save, reload, reset, legacy config\n".utf8).write(to:directory.appendingPathComponent("sizing.txt"))
    }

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
        // 交互护照地图：合成的四段路线，截全部区间与单段高亮两种状态（MapKit 用窗口合成截图）。
        let sections = syntheticSections()
        for (name, focus) in [("passport-map-all", Optional<UUID>.none), ("passport-map-focus", sections.first?.id)] {
            let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1100, height: 720),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: PassportMapView(sections: sections, alignment: .mainlandGCJ, focus: focus))
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .seconds(4))
            _ = try await OnlineUIValidation.capture(name, directory: directory, window: window)
            window.orderOut(nil)
        }
        // 年度回顾：合成的四程（2026 年），截面板与导出卡片。
        let rides = sampleRides()
        let review = NSHostingView(rootView: PassportYearReview(rides: rides, sections: sections, alignment: .mainlandGCJ)
            .background(Color(nsColor: .windowBackgroundColor)))
        let reviewWindow = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 720, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
        reviewWindow.contentView = review; reviewWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1))
        _ = try await OnlineUIValidation.capture("year-review", directory: directory, window: reviewWindow)
        reviewWindow.orderOut(nil)
        let card = ImageRenderer(content: PassportYearCard(summary: .init(year: "2026", rides: rides, sections: sections))
            .environment(\.colorScheme, .light))
        card.scale = 2
        if let image = card.cgImage { try PostcardOutput.png.encode(image).write(to: directory.appendingPathComponent("year-card.png")) }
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

    /// 交互地图用的合成区间：按沿途主要站的大致坐标连线，只用于看版面。
    static func syntheticSections() -> [PassportFootprint.Section] {
        func section(_ ride: RailJourney, _ points: [(Double, Double)]) -> PassportFootprint.Section {
            let coordinates = points.map { Coordinate($0.0, $0.1) }
            var metres = 0.0
            for (a, b) in zip(coordinates, coordinates.dropFirst()) {
                let dy = (b.latitude - a.latitude) * 111_000, dx = (b.longitude - a.longitude) * 111_000 * cos(a.latitude * .pi / 180)
                metres += (dx * dx + dy * dy).squareRoot()
            }
            return PassportFootprint.Section(journey: ride, legs: [coordinates], metres: metres, evidence: nil)
        }
        let rides = sampleRides()
        return [
            section(rides[0], [(39.8946, 116.3219), (38.0109, 114.4795), (36.0970, 114.3926), (34.7548, 113.7768),
                               (32.1270, 114.0760), (30.6108, 114.4252), (29.7120, 115.9560), (28.6206, 115.7899)]),
            section(rides[1], [(33.3870, 104.9216), (32.9070, 105.3820), (32.4357, 105.8436)]),
            section(rides[2], [(31.1797, 115.0290), (30.4490, 115.0130), (29.7120, 115.9560), (28.6626, 115.9095)]),
            section(rides[3], [(31.1954, 121.3204), (30.7510, 120.7580), (30.2906, 120.2128)]),
        ]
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
