import XCTest
import UIKit

final class StationBoardUITests: XCTestCase {
    @MainActor
    func testTabletLineSidebar() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        for (relation, title) in [("1529762", "南京地铁2号线"), ("13200479", "南京地铁S6号线"), ("15804056", "宁滁线")] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-smoke", NSTemporaryDirectory()+"line-"+UUID().uuidString,
                                   "--tablet-line-check", "relation/"+relation, "-AppleLanguages", "(zh-Hans)"]
            app.launch()
            let launcher = app.buttons["map-open-sidebar"].firstMatch
            let close = app.buttons["sidebar-close"].firstMatch
            XCTAssertTrue(launcher.waitForExistence(timeout: 60))
            let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 30))
            XCTAssertFalse(close.exists)
            for attempt in 1...2 {
                tap(launcher, in: app)
                XCTAssertTrue(close.waitForExistence(timeout: 15))
                Thread.sleep(forTimeInterval: 1.2)
                XCTAssertTrue(close.isHittable)
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists)
                if attempt == 1 {
                    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    shot.name = "sidebar-"+relation
                    shot.lifetime = .keepAlways
                    add(shot)
                }
                tap(close, in: app)
                XCTAssertTrue(close.waitForNonExistence(timeout: 10))
            }
            app.terminate()
        }
    }

    @MainActor
    func testCompactRideAndTabletInspector() throws {
        if UIDevice.current.userInterfaceIdiom == .pad { try testTabletLineSidebar() }
        continueAfterFailure=false
        let app=XCUIApplication()
        let isPad=UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments=["--ui-smoke",NSTemporaryDirectory()+"compact-"+UUID().uuidString,
                             "--compact-ride","-AppleLanguages","(zh-Hans)"]
        app.launch()
        let bar=app.descendants(matching:.any).matching(identifier:"ride-compact").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout:40),app.debugDescription)
        XCTAssertLessThanOrEqual(bar.frame.height,app.frame.height*0.30)
        XCTAssertLessThanOrEqual(bar.frame.width,432)
        XCTAssertTrue(app.buttons["ride-details"].isHittable)
        print("COMPACT-RIDE",app.frame,bar.frame)
        func shot(_ name:String) {
            let image=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
            image.name=name;image.lifetime = .keepAlways;add(image)
        }
        shot("compact-ride")
        tap(app.buttons["ride-details"],in:app)
        tap(app.buttons["close-ride-details"].firstMatch,in:app)
        if isPad {
            tap(app.buttons["ask-map"],in:app)
            let menu=app.buttons["tablet-chat-layout"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout:10),app.debugDescription)
            for label in ["靠左","靠右","浮窗"] {
                tap(menu,in:app)
                tap(app.buttons[label].firstMatch,in:app)
                XCTAssertTrue(app.buttons["tablet-chat-close"].waitForExistence(timeout:8))
                shot("tablet-"+label)
            }
            tap(app.buttons["tablet-chat-close"],in:app)
        }
    }

    @MainActor
    func testBeijingViewportFollowsPinchAndPan() async throws {
        try await exerciseBeijingViewport(withBundledOverview: false)
    }

    @MainActor
    func testBeijingViewportWithBundledOverview() async throws {
        try await exerciseBeijingViewport(withBundledOverview: true)
    }

    @MainActor
    private func exerciseBeijingViewport(withBundledOverview: Bool) async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--viewport-gesture-check", "-AppleLanguages", "(zh-Hans)"]
        if !withBundledOverview {
            let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["ATLAS_STATION_TEST_DIR"])
            app.launchArguments += ["--ui-smoke", dir + "/viewport-" + UUID().uuidString]
        }
        app.launch()
        let probe = app.descendants(matching: .any).matching(identifier: "map-viewport-probe").firstMatch
        let map = app.maps.firstMatch
        typealias Sample = [String: String]
        func number(_ row: Sample, _ field: String) -> Double { Double(row[field] ?? "") ?? .nan }
        func matchesScreen(_ row: Sample) -> Bool {
            let span = number(row, "nativeSpan")
            return span > 0 && abs(number(row, "storeSpan") / span - 1) < 0.06
                && abs(number(row, "nativeLon") - number(row, "storeLon")) < span * 0.03
                && abs(number(row, "nativeLat") - number(row, "storeLat")) < span * 0.05
                && row["tile"]?.isEmpty == false
        }
        func wait(_ name: String, _ accepts: (Sample) -> Bool) async throws -> Sample {
            let until = Date.now.addingTimeInterval(45)
            var last: Sample = [:]
            repeat {
                if let text = probe.value as? String,
                   let row = try? JSONDecoder().decode(Sample.self, from: Data(text.utf8)) {
                    last = row
                    if accepts(row) {
                        let receipt = XCTAttachment(string: text)
                        receipt.name = name + "-viewport"; receipt.lifetime = .keepAlways; add(receipt)
                        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                        shot.name = name; shot.lifetime = .keepAlways; add(shot)
                        return row
                    }
                }
                try await Task.sleep(for: .milliseconds(350))
            } while Date.now < until
            let lastFrame = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            lastFrame.name = name + "-timeout"; lastFrame.lifetime = .keepAlways; add(lastFrame)
            XCTFail("\(name) \(last)")
            throw NSError(domain: name, code: 1)
        }
        XCTAssertTrue(probe.waitForExistence(timeout: 20))
        _ = try await wait("01-country") {
            number($0, "storeSpan") > 15 && (!withBundledOverview ||
                ($0["nationalOverview"] == "true" && number($0, "lines") > 1_000))
        }
        tap(app.buttons["map-open-sidebar"], in: app)
        let sidebarClose=app.buttons["sidebar-close"]
        XCTAssertTrue(sidebarClose.waitForExistence(timeout: 10),app.debugDescription)
        let search = app.textFields["搜索城市、车站、线路"]
        XCTAssertTrue(search.waitForExistence(timeout: 10),app.debugDescription)
        for _ in 0..<3 {
            search.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists,app.debugDescription)
        search.typeText("beijing\n")
        tap(app.buttons["sidebar-close"], in: app)
        let city = try await wait("02-beijing") {
            matchesScreen($0) && abs(number($0, "nativeLon") - 116.4) < 0.03
                && abs(number($0, "nativeLat") - 39.91) < 0.03
                && number($0, "nativeSpan") < 1 && number($0, "stations") > 0
        }
        func scaleLabel() -> String {
            let scale = app.descendants(matching: .any).matching(NSPredicate(
                format: "label BEGINSWITH %@ OR label MATCHES %@", "比例尺", "^[0-9,. ]+ (km|m)$")).firstMatch
            XCTAssertTrue(scale.waitForExistence(timeout: 4), app.debugDescription)
            return scale.label
        }
        let cityScale = scaleLabel()
        map.pinch(withScale: 3, velocity: 2)
        let inner = try await wait("03-beijing-zoom") {
            matchesScreen($0) && number($0, "storeSpan") < number(city, "storeSpan") * 0.7
                && number($0, "zoom") > number(city, "zoom") && $0["station"]?.isEmpty == false
        }
        XCTAssertNotEqual(scaleLabel(), cityScale)
        let from = map.coordinate(withNormalizedOffset: .init(dx: 0.75, dy: 0.48))
        let to = map.coordinate(withNormalizedOffset: .init(dx: 0.23, dy: 0.48))
        from.press(forDuration: 0.12, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        _ = try await wait("04-beijing-pan") {
            matchesScreen($0) && number($0, "storeLon") - number(inner, "storeLon") > number(inner, "storeSpan") * 0.2
                && $0["station"]?.isEmpty == false && $0["station"] != inner["station"] && number($0, "lines") > 0
        }
    }

    @MainActor
    private func assertZoomGlyphIsVisible(in app: XCUIApplication,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        let button = app.buttons["map-zoom-in"]
        let screenshot = try XCTUnwrap(button.screenshot().image.cgImage, file: file, line: line)
        let side = 44
        var gray = [UInt8](repeating: 0, count: side * side)
        try gray.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue), file: file, line: line)
            context.draw(screenshot, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        // Five points along the plus strokes and four just inside the clear corners of the glyph.
        func median(_ points: [(Int, Int)]) -> Int {
            Int(points.map { gray[$0.1 * side + $0.0] }.sorted()[points.count / 2])
        }
        let stroke = median([(22,22), (19,22), (25,22), (22,19), (22,25)])
        let plate = median([(18,18), (25,18), (18,25), (25,25)])
        XCTAssertGreaterThan(abs(stroke - plate), 50, "Zoom glyph gray \(stroke), surrounding plate \(plate)",
                             file: file, line: line)
    }

    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication, scrolling scroll: XCUIElement? = nil,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 30), app.debugDescription, file: file, line: line)
        if let scroll {
            for _ in 0..<4 where !element.isHittable { scroll.swipeUp() }
        }
        XCTAssertTrue(element.isHittable, app.debugDescription, file: file, line: line)
        element.tap()
    }

    @MainActor
    func testHybridCreditsInManualOnly() throws {
        continueAfterFailure=false
        let app=XCUIApplication()
        let folder=try XCTUnwrap(ProcessInfo.processInfo.environment["ATLAS_STATION_TEST_DIR"])
        app.launchArguments=["--ui-smoke",folder+"/credits-"+UUID().uuidString,"--hybrid-guide-check","-AppleLanguages","(zh-Hans)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let launcher=app.buttons["map-open-sidebar"]
        XCTAssertTrue(launcher.waitForExistence(timeout:20))
        func checkMap(){
            XCTAssertFalse(app.descendants(matching:.any)["basemap-credit-line"].exists)
            XCTAssertFalse(app.links.matching(NSPredicate(format:"label CONTAINS 'Vantor' OR label CONTAINS 'OpenMapTiles'")).firstMatch.exists)
        }
        checkMap()
        let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name="satellite-labels-no-credit-strip";shot.lifetime = .keepAlways;add(shot)
        tap(app.buttons["collapse-map-launcher"],in:app)
        checkMap()
        tap(app.buttons["restore-map-launcher"],in:app)
        tap(app.buttons["map-toolbar-settings"],in:app)
        tap(app.buttons["atlas-guide-open"],in:app)
        let topic=app.buttons["地图来源与版权"]
        XCTAssertTrue(topic.waitForExistence(timeout:15),app.debugDescription)
        for _ in 0..<4 where !topic.isHittable {app.swipeUp()}
        tap(topic,in:app)
        let source=app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS 'Vantor'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout:10),app.debugDescription)
        tap(app.buttons["atlas-guide-close"],in:app)
        tap(app.buttons["完成"],in:app)
        XCTAssertTrue(launcher.waitForExistence(timeout:10))
        checkMap()
    }

    @MainActor
    func testMapFillsScreenAndGlassButtonsRemainUsable() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["ATLAS_STATION_TEST_DIR"])
        app.launchArguments = ["--ui-smoke", directory + "/map-" + UUID().uuidString, "-AppleLanguages", "(zh-Hans)"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        func capture(_ name: String) {
            // An element screenshot can crop a rotated window in portrait coordinates.
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let launcher = app.buttons["map-open-sidebar"], gear = app.buttons["map-toolbar-settings"]
        func checkMap() {
            // Accessibility converts the frame between coordinate spaces.
            let minimumHitSize: CGFloat = 44 - 0.000001
            XCTAssertTrue(launcher.waitForExistence(timeout: 20))
            let map = app.maps.firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 20))
            let bounds = app.frame
            XCTAssertEqual(map.frame.minY, bounds.minY, accuracy: 2)
            XCTAssertEqual(map.frame.maxY, bounds.maxY, accuracy: 2)
            XCTAssertEqual(map.frame.width, bounds.width, accuracy: 2)
            XCTAssertGreaterThanOrEqual(gear.frame.height, minimumHitSize)
            XCTAssertGreaterThanOrEqual(launcher.frame.height, minimumHitSize)
            XCTAssertLessThan(launcher.frame.maxY, bounds.maxY)
            for id in ["map-mode","map-zoom-in","map-zoom-out","map-fit"] {
                let control = app.buttons[id]
                XCTAssertTrue(control.isHittable, "\(id) \(app.debugDescription)")
                XCTAssertGreaterThanOrEqual(control.frame.width, minimumHitSize)
                XCTAssertGreaterThanOrEqual(control.frame.height, minimumHitSize)
            }
        }
        checkMap()
        capture("map-portrait")
        try assertZoomGlyphIsVisible(in: app)
        func panMap() {
            let map = app.maps.firstMatch
            let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.58))
            let end = map.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.49))
            start.press(forDuration: 0.1, thenDragTo: end)
            XCTAssertEqual(app.state, .runningForeground)
        }
        panMap()
        tap(app.buttons["map-zoom-in"], in: app)
        tap(app.buttons["map-zoom-out"], in: app)
        tap(app.buttons["map-fit"], in: app)
        let dismissStatus = app.buttons["map-status-dismiss"]
        tap(dismissStatus, in: app)
        XCTAssertTrue(dismissStatus.waitForNonExistence(timeout: 5))
        tap(gear, in: app)
        let master = app.sliders["opacity-surfaceGroupOpacity"]
        XCTAssertTrue(master.waitForExistence(timeout: 10) && master.isHittable)
        let before = try XCTUnwrap(master.value as? String)
        master.adjust(toNormalizedSliderPosition: 0.62)
        let value = try XCTUnwrap(master.value as? String)
        XCTAssertNotEqual(value, before)
        capture("map-settings")
        tap(app.buttons["完成"], in: app)
        checkMap()
        capture("portrait-glass-adjusted")
        try assertZoomGlyphIsVisible(in: app)
        tap(launcher, in: app)
        capture("map-explorer")
        tap(app.buttons["sidebar-close"], in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        for _ in 0..<12 where app.frame.width <= app.frame.height {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        panMap()
        checkMap()
        capture("map-landscape")
        tap(app.buttons["map-mode"], in: app)
        tap(app.buttons["显示状态卡"].firstMatch, in: app)
        XCTAssertTrue(dismissStatus.waitForExistence(timeout: 5))
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        tap(gear, in: app)
        XCTAssertTrue(master.waitForExistence(timeout: 10))
        XCTAssertEqual(master.value as? String, value)
        for (style, amount, name) in [("玻璃", 1.0, "glass-clear"),
                                      ("半透明", 0.55, "material"),
                                      ("仅文字", 0.55, "text")] {
            tap(app.segmentedControls.buttons[style], in: app)
            master.adjust(toNormalizedSliderPosition: amount)
            tap(app.buttons["完成"], in: app)
            panMap()
            checkMap()
            capture("portrait-\(name)")
            try assertZoomGlyphIsVisible(in: app)
            tap(app.buttons["map-zoom-in"], in: app)
            tap(app.buttons["map-zoom-out"], in: app)
            tap(gear, in: app)
        }
    }

    @MainActor
    func testMapPanelsKeepSelectionAndAppearanceAfterRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let parent = try XCTUnwrap(ProcessInfo.processInfo.environment["ATLAS_STATION_TEST_DIR"])
        app.launchArguments = ["--ui-smoke", parent + "/panels-" + UUID().uuidString,
                               "--station-board-ui", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        let textOnly = app.segmentedControls.buttons["仅文字"]
        func scaleSlider() -> XCUIElement {
            let slider = app.sliders["opacity-scaleOpacity"]
            // 逐部件透明度收在“高级”里；只有外层收起时才点“高级”。
            if !slider.exists {
                let parts = app.buttons["逐部件透明度"]
                if parts.exists { tap(parts, in: app) }
                else { tap(app.buttons["高级"], in: app); tap(parts, in: app) }
            }
            let scroll = app.scrollViews.containing(.slider, identifier: "opacity-scaleOpacity").firstMatch
            XCTAssertTrue(scroll.waitForExistence(timeout: 10), app.debugDescription)
            for _ in 0..<4 where !slider.isHittable { scroll.swipeUp() }
            XCTAssertTrue(slider.isHittable, app.debugDescription)
            return slider
        }
        tap(app.buttons["sidebar-close"], in: app)
        tap(app.buttons["collapse-map-launcher"], in: app)
        XCTAssertFalse(app.buttons["map-open-sidebar"].exists)
        tap(app.buttons["restore-map-launcher"], in: app)
        let launcher = app.buttons["map-open-sidebar"]
        XCTAssertTrue(launcher.label.contains("广元"), app.debugDescription)
        tap(launcher, in: app)
        tap(app.buttons["sidebar-open-settings"], in: app)
        tap(textOnly, in: app)
        XCTAssertTrue(textOnly.isSelected)
        let slider = scaleSlider()
        let before = try XCTUnwrap(slider.value as? String)
        slider.adjust(toNormalizedSliderPosition: 0.75)
        let recorded = try XCTUnwrap(slider.value as? String)
        XCTAssertNotEqual(recorded, before)
        tap(app.buttons["完成"], in: app)
        tap(app.buttons["sidebar-close"], in: app)
        tap(launcher, in: app)
        app.terminate()
        app.launch()
        // Exercise the second visible gear while the station sidebar is at its medium detent.
        XCTAssertTrue(app.buttons["sidebar-open-settings"].waitForExistence(timeout: 15), app.debugDescription)
        tap(app.buttons["map-toolbar-settings"], in: app)
        XCTAssertTrue(textOnly.waitForExistence(timeout: 10) && textOnly.isSelected, app.debugDescription)
        XCTAssertEqual(scaleSlider().value as? String, recorded)
    }

    @MainActor
    func testStartD174AndKeepItWhenAnotherTrainHasMissingTrack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["ATLAS_STATION_TEST_DIR"])
        app.launchArguments = ["--ui-smoke", directory, "--station-board-ui", "-AppleLanguages", "(zh-Hans)"]
        app.launch()

        func selectTrain(_ train: String, id: String) {
            let entry = app.buttons["open-station-directory"]
            let inspector = app.scrollViews.containing(.button, identifier: "open-station-directory").firstMatch
            let ask = app.buttons["feature-inspector-ask-gpt"]
            XCTAssertTrue(ask.waitForExistence(timeout: 10))
            XCTAssertLessThan(ask.frame.minY, entry.frame.minY)
            if train == "D174" {
                tap(ask, in: app, scrolling: inspector)
                XCTAssertTrue(app.buttons["gpt-send"].waitForExistence(timeout: 10), app.debugDescription)
                tap(app.buttons["关闭"], in: app)
            }
            if !entry.isHittable {
                let header=app.buttons["sidebar-close"]
                XCTAssertTrue(header.waitForExistence(timeout:10))
                let x=app.frame.midX
                let top=header.frame.minY-15
                let start=app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0)).withOffset(CGVector(dx:x,dy:top))
                let end=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.08))
                start.press(forDuration:0.16,thenDragTo:end,withVelocity:.slow,thenHoldForDuration:0.25)
                let settling=Date().addingTimeInterval(6)
                while !entry.isHittable && Date()<settling {
                    RunLoop.current.run(until:Date().addingTimeInterval(0.20))
                }
                let shot=XCTAttachment(screenshot:app.screenshot())
                shot.name="Station directory after expanding sheet"
                shot.lifetime = .keepAlways
                add(shot)
            }
            tap(entry, in: app, scrolling: inspector)
            let search = app.textFields["station-board-search"]
            XCTAssertFalse(search.exists)
            if train == "D174" {
                let lines = app.buttons["station-board-lines"]
                let line = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "station-board-line-")).firstMatch
                tap(lines, in: app)
                XCTAssertTrue(line.waitForExistence(timeout: 10), app.debugDescription)
                tap(lines, in: app)
                XCTAssertFalse(line.exists)
            }
            let trains = app.buttons["station-board-trains"]
            tap(trains, in: app)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            tap(trains, in: app)
            XCTAssertFalse(search.exists)
            tap(trains, in: app)
            tap(search, in: app)
            search.typeText(train + "\n")
            tap(app.buttons[id], in: app)
            tap(app.buttons["station-board-start"], in: app)
        }
        func checkCurrentRide() {
            let header = app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@ AND value CONTAINS %@ AND value CONTAINS %@", "D174", "2026-11-26", "广元 → 攀枝花南")).firstMatch
            XCTAssertTrue(header.waitForExistence(timeout: 25), app.debugDescription)
            let pause = app.buttons["暂停"]
            XCTAssertTrue(pause.waitForExistence(timeout: 10) && pause.isHittable, app.debugDescription)
        }
        selectTrain("D174", id: "station-board-run-880000D17403/2026-11-26/8")
        checkCurrentRide()
        tap(app.buttons["collapse-map-player"], in: app)
        let restore = app.buttons["restore-map-player"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["暂停"].exists)
        tap(restore, in: app)
        checkCurrentRide()
        tap(app.buttons["map-open-sidebar"], in: app)
        selectTrain("Z316", id: "station-board-run-760000Z31604/2026-11-25/2")
        let error = app.staticTexts["station-board-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(error.label.contains("缺少连续轨迹：广元 → 汉中"), error.label)
        tap(app.buttons["完成"], in: app)
        tap(app.buttons["sidebar-close"], in: app)
        checkCurrentRide()
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "D174 from Guangyuan after a rejected Z316"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
