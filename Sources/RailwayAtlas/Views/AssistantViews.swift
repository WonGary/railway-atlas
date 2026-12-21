import RailwayCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct AtlasSettingsView: View {
    enum Page: String, CaseIterable { case interface = "界面", drawing = "绘制", layers = "图层", ticket = "票面", gpt = "问答", updates = "更新", config = "配置" }
    var initialPage: Page = .interface
    private var uiScale: Double { map.uiScale }
    @EnvironmentObject private var map: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    @EnvironmentObject private var configuration: ConfigurationStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AssistantSettings()
    @State private var key = ""
    @State private var claudeKey = ""
    @State private var compatibleKeys: [AssistantProvider: String] = [:]
    @State private var notice = ""
    @State private var page = Page.interface
    var body: some View {
        VStack(alignment: .leading, spacing: 16 * uiScale) {
            HStack {
                Text("设置").atlasFont(.title2.bold())
                Spacer()
                AtlasGuideButton()
                Button("完成") { dismiss() }
            }
            Picker("设置分类", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).controlSize(.regular).font(.body)
            ScrollView {
                VStack(alignment: .leading, spacing: (page == .updates ? 11 : 18) * uiScale) {
                  switch page {
                  case .drawing:
                    HStack(spacing: 6) {
                        Text("线路与站点").atlasFont(.headline)
                        HelpBubble(text: "站点默认半径 = 线宽 × 1.25，随地图比例尺变化；界面缩放只影响文字与控件。只绘制当前窗口与四边缓冲区（默认每边 20%），移动到边缘时补充线路，已下载的数据仍保留。有线路归属时站点用同线路色，换乘站保留多色环，不同等级车站用填充和内环区分。")
                    }
                    parameter("地铁线宽倍率", value: $map.renderSettings.metroWidthScale, range: 0.5...2, step: 0.05)
                    parameter("铁路线宽倍率", value: $map.renderSettings.railwayWidthScale, range: 0.5...2, step: 0.05)
                    parameter("站点半径 ÷ 线宽", value: $map.renderSettings.stationRadiusMultiplier, range: 0.5...3, step: 0.05)
                    StationProportionPreview(settings: map.renderSettings).atlasFrame(height: 100)
                        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
                    FocusColourPicker(hex: $map.renderSettings.focusColor)
                    Toggle("铁路使用空实相间线型", isOn: $map.renderSettings.railwayPattern)
                    parameter("车辆段亮度", value: $map.renderSettings.depotBrightness, range: 0.1...1, step: 0.05)
                    HStack {
                        Text("视野预绘制边距 \(Int(map.renderSettings.viewportBuffer * 100))%")
                        Slider(value: $map.renderSettings.viewportBuffer, in: 0...0.5, step: 0.05)
                    }
                    Toggle("地铁使用线路色", isOn: $map.showsMetroColors)
                    Toggle("在线补充百科线路色", isOn: $map.enrichWikiColours)
                    Button("恢复默认绘制参数") { map.renderSettings = RailRenderSettings() }
                  case .layers:
                    LayerControls()
                    Button("恢复自动图层规则") {
                        map.forcedCategories = []; map.forcedNetworks = []
                        map.categories = Set(RailCategory.allCases); map.networks = Set(RailNetwork.allCases)
                        map.automaticDetail = true
                    }
                  case .interface:
                    InterfaceSizeControls()
                    Divider()
                    InterfaceSurfaceSettingsView()
                    Divider()
                    Text("界面与布局").atlasFont(.headline)
                    #if os(macOS)
                    PanelSettingsView()
                    #endif
                    HStack {
                        Toggle("显示地图状态卡", isOn: $map.statusVisible)
                        Spacer()
                        Button("重置位置") { map.statusOffset = .zero; map.statusVisible = true }
                            .buttonStyle(.borderless)
                    }
                  case .ticket:
                    TicketPassengerSettings()
                    Divider()
                    PaperTypeSettings()
                  case .gpt:
                    assistantSettings
                  case .updates:
                    #if os(macOS)
                    DesktopUpdateControls()
                    Divider()
                    #endif
                    ChinaRailOfflineControls(map:map,compact:true)
                    Divider()
                    DataUpdateControls(map:map,library:map.journeyWorkspace.library)
                  case .config:
                    Button("应用与资料更新…"){page = .updates}
                    HStack(spacing: 6) {
                        Text("配置文件").atlasFont(.headline)
                        HelpBubble(text: "设置会自动写入 config.json。也可以直接编辑 JSON，保存后自动应用；省略的字段采用默认值。升级应用会保留这份文件。")
                    }
                    Text(configuration.url.path).atlasFont(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        #if os(macOS)
                        Button("打开配置文件") { NSWorkspace.shared.open(configuration.url) }
                        Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([configuration.url]) }
                        #else
                        ShareLink("导出配置", item: configuration.url)
                        #endif
                        Button("重新载入") { configuration.reload() }
                    }
                    Text(configuration.notice).atlasFont(.caption).foregroundStyle(configuration.hasError ? .orange : .secondary)
                        .textSelection(.enabled)
                    Divider()
                    Picker("浏览方式", selection: Binding(get: { map.mapMode }, set: { map.changeMode($0) })) {
                        ForEach(MapMode.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("铁路矢量源 URL 模板", text: $map.sourceDraft)
                    Button("填入 OpenRailwayMap 官方地址") { map.sourceDraft = RailwayTileRepository.defaultSource }
                    HStack {
                        Button("应用数据源") { map.applySource() }
                        HelpBubble(text: "更换地址后仍按现有规则尝试备用源。API key 不写入配置文件，只存本机钥匙串。铁路缓存上限 8 GB，Apple 底图和卫星影像不写入铁路缓存。")
                    }
                  }
                }.textFieldStyle(.roundedBorder).atlasPadding(4)
            }
            if configuration.hasError && page != .config {
                Button("配置文件有错误，点击查看") { page = .config }.foregroundStyle(.orange)
            }
            if page == .gpt {
                HStack {
                    Button("保存问答设置", action: saveAssistantSettings)
                        .buttonStyle(.borderedProminent).disabled(assistant.busy)
                    Spacer()
                    Text("Key 分别存于钥匙串").atlasFont(.caption2).foregroundStyle(.secondary)
                }
                if !notice.isEmpty { Text(notice).atlasFont(.caption).textSelection(.enabled) }
            }
        }.atlasPadding(24)
        .modifier(AtlasSettingsLayout(scale: map.uiScale,sizing:map.sizing))
        .onAppear { draft = assistant.settings; page = map.updateSettingsRequest == nil ? initialPage : .updates }
        .onChange(of:map.updateSettingsRequest){_,request in if request != nil {page = .updates}}
    }


    private var assistantSettings: some View {
        VStack(alignment: .leading, spacing: 16 * uiScale) {
            Text("地图问答").atlasFont(.headline)
            GroupBox("请求与响应 · 所有服务") {
                VStack(alignment:.leading,spacing:10) {
                    Toggle("流式输出",isOn:$draft.streaming)
                    Text("逐段显示回答。中转服务不支持 SSE 时可关闭。").atlasFont(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("等待响应（秒）")
                        Spacer()
                        TextField("600",value:$draft.idleSeconds,format:.number.grouping(.never)).frame(width:90)
                    }
                    HStack {
                        Text("整体请求（秒）")
                        Spacer()
                        TextField("1800",value:$draft.totalSeconds,format:.number.grouping(.never)).frame(width:90)
                    }
                    Text("等待时间从最近一次收到数据起算。总时间包含联网搜索和工具续接。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                }.padding(6)
            }
            Picker("当前服务", selection: $draft.provider) {
                ForEach(AssistantProvider.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.menu)
            #if os(macOS)
            Picker("显示位置", selection: $draft.presentation) {
                ForEach(AssistantPresentation.allCases) { Text($0.title).tag($0) }
            }
            #endif
            if draft.provider == .gpt { GroupBox("GPT") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("API 协议", selection: $draft.apiProtocol) {
                        Text("Responses").tag(AssistantProtocol.responses)
                        Text("Chat Completions").tag(AssistantProtocol.chat)
                    }.onChange(of: draft.apiProtocol) { old, new in
                        if draft.endpoint.hasSuffix(old.suffix) {
                            draft.endpoint = String(draft.endpoint.dropLast(old.suffix.count)) + new.suffix
                        }
                    }
                    TextField("GPT API 地址", text: $draft.endpoint)
                        .onChange(of: draft.endpoint) { _, _ in key = "" }
                    Button("填入 OpenAI 官方地址") { draft.endpoint = "https://api.openai.com/v1" + draft.apiProtocol.suffix }
                    TextField("当前 GPT 模型 ID", text: $draft.model)
                    SecureField("GPT API Key（留空保留）", text: $key)
                        .accessibilityIdentifier("gpt-api-key")
                    Stepper("输出上限 \(draft.maxOutputTokens)", value: $draft.maxOutputTokens, in: 200...16000, step: 200)
                    Toggle("联网搜索（Responses）", isOn: $draft.webSearch)
                    Button("删除 GPT Key") { deleteKey(.gpt) }
                }.atlasPadding(6)
            } }
            if draft.provider == .claude { GroupBox("Claude · Messages") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Claude API 地址", text: $draft.claude.endpoint)
                        .onChange(of: draft.claude.endpoint) { _, _ in claudeKey = "" }
                    Button("填入 Anthropic 官方地址") { draft.claude.endpoint = "https://api.anthropic.com/v1/messages" }
                    if let address = draft.messagesEndpointForGPTGateway {
                        Button("套用 GPT 网关的 Messages 地址") { draft.claude.endpoint = address.absoluteString }
                            .help("仅填写同一网关的 /messages 地址，请确认服务商支持；Claude Key 仍需单独填写。")
                    }
                    Text("Claude 地址须与 Key 的签发服务一致。使用中转服务时，请填写该服务的 Messages 地址。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                    TextField("当前 Claude 模型 ID", text: $draft.claude.model)
                    SecureField("Claude API Key（留空保留）", text: $claudeKey)
                        .accessibilityIdentifier("claude-api-key")
                    Stepper("输出上限 \(draft.claude.maxOutputTokens)", value: $draft.claude.maxOutputTokens, in: 200...16000, step: 200)
                    Toggle("联网搜索", isOn: $draft.claude.webSearch)
                        .accessibilityIdentifier("claude-web-search-setting")
                    Toggle("读取网页", isOn: $draft.claude.webFetch)
                        .accessibilityIdentifier("claude-web-fetch-setting")
                    Text("开启后由 Claude 按需搜索或读取链接，回答附来源。需服务商支持，可能产生工具及内容费用。")
                        .atlasFont(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("接口兼容设置") {
                        Picker("认证方式", selection: $draft.claude.authentication) {
                            ForEach(ClaudeAuthentication.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        TextField("anthropic-version", text: $draft.claude.apiVersion)
                    }
                    Button("删除 Claude Key") { deleteKey(.claude) }
                }.atlasPadding(6)
            } }
            if draft.provider.compatibleDefault != nil {
                GroupBox(draft.provider.title + " · Chat Completions") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("API 地址", text: $draft.compatibleProfile.endpoint)
                            .onChange(of: draft.compatibleProfile.endpoint) { _, _ in compatibleKeys[draft.provider] = nil }
                        if draft.provider == .custom {
                            Menu("填入兼容地址") {
                                Button("OpenAI") { draft.compatibleProfile.endpoint = "https://api.openai.com/v1/chat/completions" }
                                ForEach([AssistantProvider.deepseek, .doubao]) { provider in
                                    Button(provider.title) { draft.compatibleProfile.endpoint = provider.compatibleDefault?.endpoint ?? "" }
                                }
                            }
                        } else if let profile = draft.provider.compatibleDefault {
                            Button("填入官方地址") { draft.compatibleProfile.endpoint = profile.endpoint }
                        }
                        TextField("模型 ID", text: $draft.compatibleProfile.model)
                        SecureField("API Key（留空保留）", text: Binding(
                            get: { compatibleKeys[draft.provider] ?? "" },
                            set: { compatibleKeys[draft.provider] = $0 }))
                        Stepper("输出上限 \(draft.compatibleProfile.maxOutputTokens)",
                                value: $draft.compatibleProfile.maxOutputTokens, in: 200...16000, step: 200)
                        Text(draft.provider == .doubao ? "填写火山方舟已开通的模型 ID 或 ep- 开头的推理接入点 ID。"
                             : "可填写完整 HTTPS 接口地址及服务商提供的模型 ID。")
                            .atlasFont(.caption).foregroundStyle(.secondary)
                        Button("删除此地址的 Key") { deleteKey(draft.provider) }
                    }.atlasPadding(6)
                }.id(draft.provider)
            }
            Text("模型列表").atlasFont(.headline)
            Text("模型 ID 按服务商填写；显示名和备注可自定义。选择模型时自动使用对应服务与 Key。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            ForEach($draft.models) { $entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Picker("服务", selection: $entry.provider) {
                            ForEach(AssistantProvider.allCases) { Text($0.title).tag($0) }
                        }.labelsHidden().frame(width: 95)
                        TextField("模型 ID", text: $entry.name)
                        Button(role: .destructive) {
                            draft.models.removeAll { $0.id == entry.id }
                        } label: { Image(systemName: "minus.circle") }.help("移除此模型")
                    }
                    HStack {
                        TextField("显示名（可选）", text: $entry.label)
                        TextField("备注（可选）", text: $entry.note)
                    }
                }.atlasPadding(8).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Button("添加模型", systemImage: "plus") {
                    draft.models.append(.init(provider: draft.provider, name: ""))
                }
                Button("补回预置模型") {
                    for entry in AssistantModel.defaults where !draft.models.contains(where: { $0.provider == entry.provider && $0.name == entry.name }) {
                        draft.models.append(entry)
                    }
                }
            }
            Text("只有发送时才请求服务商；模型和工具是否可用取决于你的 API。Key 不写入配置或会话。GPT 搜索使用 Responses，Claude 搜索与网页读取使用 Messages。")
                .atlasFont(.caption).foregroundStyle(.secondary)
        }
    }

    private func saveAssistantSettings() {
        do {
            let moved = assistant.settings.presentation != draft.presentation
            var keys = compatibleKeys
            keys[.gpt] = key; keys[.claude] = claudeKey
            try assistant.save(draft, keys: keys)
            if moved { assistant.setPresentation(draft.presentation, map: map) }
            key = ""; claudeKey = ""; compatibleKeys = [:]; notice = "已保存。Key 按服务和地址分别存于钥匙串。"
        } catch { notice = error.localizedDescription }
    }

    private func deleteKey(_ provider: AssistantProvider) {
        do {
            try AtlasKeychain.removeAssistantKey(for: draft.selecting(provider))
            switch provider { case .gpt: key = ""; case .claude: claudeKey = ""; default: compatibleKeys[provider] = nil }
            notice = "已删除 \(provider.title) 的凭据。"
        } catch { notice = error.localizedDescription }
    }

    private func parameter(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 6 * uiScale) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}

private struct FocusColourPicker: View {
    @Binding var hex: String
    @Environment(\.self) private var environment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("旅行与无配色要素的高亮色")
                Spacer()
                ColorPicker("自定义高亮色", selection: Binding(get: {
                    (RailColor(hex) ?? RailRenderSettings().focusInk).tint
                }, set: { value in
                    let c = value.resolve(in: environment)
                    func byte(_ channel: Float) -> Int { Int((min(1, max(0, channel)) * 255).rounded()) }
                    hex = String(format: "#%02X%02X%02X", byte(c.red), byte(c.green), byte(c.blue))
                }), supportsOpacity: false).labelsHidden()
            }
            HStack {
                ForEach(RailColor.focusPresets, id: \.hex) { preset in
                    Button {
                        hex = preset.hex
                    } label: {
                        Circle().fill(RailColor(preset.hex)!.tint).frame(width: 24, height: 24)
                            .overlay { if hex.uppercased() == preset.hex { Image(systemName: "checkmark").foregroundStyle(.white) } }
                    }.buttonStyle(.plain).help(preset.name).accessibilityLabel(preset.name)
                    .accessibilityAddTraits(hex.uppercased() == preset.hex ? .isSelected : [])
                }
            }
        }
    }
}

struct StationProportionPreview: View {
    let settings: RailRenderSettings
    @Environment(\.atlasUIScale) private var scale
    var body: some View {
        Canvas { context, size in
            for (index, category) in [RailCategory.urban, .speed350].enumerated() {
                let appearance = RailAppearance(category: category, colors: [RailColor("#008F62")!])
                let y = size.height * (index == 0 ? 0.3 : 0.7)
                let label = category == .urban ? "地铁" : "高速铁路"
                context.draw(Text(label).atlasFont(.caption, scale: scale), at: CGPoint(x: 18 * scale, y: y), anchor: .leading)
                var path = Path()
                path.move(to: CGPoint(x: size.width * 0.3, y: y)); path.addLine(to: CGPoint(x: size.width - 25, y: y))
                for stroke in appearance.strokes(zoom: 12, settings: settings) {
                    context.stroke(path, with: .color(stroke.color.tint), style: StrokeStyle(lineWidth: stroke.width, dash: stroke.dash.map { CGFloat($0) }))
                }
                let radius = appearance.lineWidth(zoom: 12, settings: settings) * settings.stationRadiusMultiplier
                let circle = CGRect(x: size.width * 0.65 - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
                let ring = min(1.2, radius * 0.36)
                context.fill(Path(ellipseIn: circle), with: .color(.white))
                context.stroke(Path(ellipseIn: circle.insetBy(dx: ring / 2, dy: ring / 2)),
                               with: .color(category == .urban ? RailColor("#008F62")!.tint : category.tint), lineWidth: ring)
            }
        }
        .accessibilityLabel("线路与站点比例实时预览")
    }
}

private struct ReplyScrollMetrics: Equatable {
    var top: CGFloat = 0
    var height: CGFloat = 0
}

struct AtlasAssistantView: View {
    @State private var followsReply = true
    @State private var followRevision = 0
    @State private var previousReplyMetrics = ReplyScrollMetrics()
    @Namespace private var replyEnd
    var embedded = false
    private var uiScale: Double { map.uiScale }
    @EnvironmentObject private var map: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    @State private var previewExpanded = false
    @State private var historyPresented = false
    @State private var settingsPresented = false
    #if os(macOS)
    @State private var readingOnly = false
    @State private var mapOptions = false
    #endif
    #if os(iOS)
    @State private var optionsPresented = false
    @ScaledMetric(relativeTo:.body) private var mobileReadingSize: CGFloat = 16
    @State private var focusedReply: AssistantTurn?
    @FocusState private var writing: Bool
    #endif
    var body: some View {
        Group {
            if embedded {
                content
            } else {
                #if os(macOS)
                content.frame(minWidth: 400, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
                #else
                content.modifier(AtlasSheetLayout(scale: map.uiScale, width: 650, height: assistant.height))
                #endif
            }
        }
        .onAppear { if assistant.context.isEmpty { assistant.prepare(map: map) } }
        .onDisappear { assistant.flushPendingDraft() }
        .sheet(isPresented: $historyPresented) { AssistantHistoryView() }
        .sheet(isPresented: $settingsPresented) { AtlasSettingsView(initialPage: .gpt) }
        #if os(iOS)
        .fullScreenCover(item: $focusedReply) { turn in
            AssistantReadingRoom(turn: turn).environment(\.atlasUIScale,readingScale)
        }
        #endif
        #if os(macOS)
        .onChange(of: assistant.settings.presentation) { _, position in
            if !embedded && position != .window {
                assistant.show(map: map)
                openWindow(id: "main-map")
                dismissWindow(id: "railway-assistant")
            }
        }
        #endif
        #if os(iOS)
        .accessibilityElement(children: .contain)
        #endif
        .accessibilityIdentifier("gpt-map-inspector")
    }

    private var content: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                modelMenu.atlasFont(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Button { writing = false; optionsPresented = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }.accessibilityLabel("地图材料与联网选项")
                conversationMenu
                if !embedded {
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("关闭")
                }
            }
            Divider()
            conversation
                .scrollDismissesKeyboard(.interactively)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("gpt-transcript")
            generationStatus
            if let message = assistant.error ?? assistant.persistenceError {
                HStack {
                    ScrollView { Text(message).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled) }
                        .frame(maxHeight: 48)
                    if assistant.persistenceError != nil { Button("重试保存") { assistant.persistCurrent() } }
                }
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("输入问题", text: $assistant.question, axis: .vertical)
                    .font(.system(size:mobileReadingSize*readingScale)).lineLimit(1...4).focused($writing)
                    .textFieldStyle(.plain).padding(9)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("gpt-question")
                if assistant.busy {
                    Button { assistant.cancel() } label: { Image(systemName: "stop.circle.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel("停止").accessibilityIdentifier("gpt-stop")
                } else {
                    Button { writing = false; assistant.send() } label: {
                        Image(systemName: "arrow.up.circle.fill").atlasFont(.title2).frame(width: 44, height: 44)
                    }.disabled(!assistant.canSend).accessibilityLabel("发送").accessibilityIdentifier("gpt-send")
                }
            }.padding(.vertical, 4)
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: $optionsPresented) {
            NavigationStack {
                Form {
                    Section("附带地图信息") { contextModePicker }
                    Section { mapAndNetworkOptions }
                }
                .navigationTitle("地图材料与联网").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { optionsPresented = false } } }
            }.presentationDetents([.medium, .large])
        }
        #else
        VStack(spacing: 8) {
            HStack(spacing: embedded ? 4 : 8) {
                if !readingOnly {
                    modelMenu.frame(minWidth: 0, maxWidth: embedded ? .infinity : 260).clipped()
                    Button { mapOptions.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName:assistant.settings.webToolsEnabled ? "globe" : "map")
                            if !embedded {
                                Text(assistant.contextMode == .none ? "不附地图" : assistant.contextTitle+" · "+assistant.contextMode.title)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                    .accessibilityIdentifier("assistant-map-options")
                    .accessibilityLabel("地图材料与联网选项")
                    .help("询问范围、附带材料和联网选项")
                    .popover(isPresented:$mapOptions,arrowEdge:.bottom) {
                        VStack(alignment:.leading,spacing:12) {
                            HStack {
                                Text("地图材料与联网").atlasFont(.headline)
                                Spacer()
                                Button("完成"){mapOptions=false}
                            }
                            contextModePicker
                            ScrollView {
                                VStack(alignment:.leading,spacing:10){mapAndNetworkOptions}
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }.frame(height:previewExpanded ? 360 : 230)
                        }.padding(16).frame(width:360)
                    }
                    Spacer(minLength:0)
                    conversationMenu
                    if !embedded {
                        Button {settingsPresented=true} label:{Image(systemName:"gearshape")}
                            .help("问答设置").accessibilityLabel("问答设置")
                        AssistantPlacementMenu()
                    }
                } else {
                    Text(assistant.current.title).atlasFont(.headline).lineLimit(1)
                    Spacer()
                }
                Button {readingOnly.toggle()} label:{
                    Image(systemName:readingOnly ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right")
                }.help(readingOnly ? "返回输入":"专注阅读")
                 .accessibilityLabel(readingOnly ? "返回输入":"专注阅读")
                 .accessibilityIdentifier("assistant-reading-mode")
                 .keyboardShortcut("r",modifiers:[.command,.shift])
            }.controlSize(embedded ? .small:.regular).fixedSize(horizontal:false,vertical:true)
            Divider()
            conversation.frame(maxWidth:.infinity,maxHeight:.infinity)
            generationStatus
            if let error=assistant.error ?? assistant.persistenceError {
                HStack {
                    ScrollView {Text(error).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)}
                        .frame(maxHeight:48)
                    if assistant.persistenceError != nil {Button("重试保存"){assistant.persistCurrent()}}
                }
            }
            if !readingOnly {
                HStack(alignment:.bottom,spacing:8) {
                    TextField("输入问题",text:$assistant.question,axis:.vertical)
                        .font(.system(size:14*readingScale)).lineLimit(1...5).textFieldStyle(.plain)
                        .padding(10).frame(maxWidth:.infinity,minHeight:38,alignment:.leading)
                        .atlasPanelDecoration(.quaternary.opacity(0.25),in:RoundedRectangle(cornerRadius:11),
                                              border:.secondary.opacity(0.24))
                        .accessibilityIdentifier("gpt-question")
                        .help("可输入多行，按 ⌘ 回车发送")
                    if assistant.busy {
                        Button("停止"){assistant.cancel()}.accessibilityIdentifier("gpt-stop")
                    } else {
                        Button("发送"){assistant.send()}.buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return,modifiers:.command)
                            .disabled(!assistant.canSend).accessibilityIdentifier("gpt-send")
                    }
                }.fixedSize(horizontal:false,vertical:true).layoutPriority(2)
            } else if assistant.busy {
                Button("停止生成"){assistant.cancel()}.accessibilityIdentifier("gpt-stop")
            }
        }
        .padding(.horizontal,embedded ? 10:16).padding(.vertical,10)
        .tint(.railwayAccent)
        #endif
    }

    @ViewBuilder private var generationStatus: some View {
        if assistant.busy {
            TimelineView(.periodic(from:assistant.generationStarted,by:1)) { tick in
                let seconds=max(0,Int(tick.date.timeIntervalSince(assistant.generationStarted)))
                let phase = !assistant.receivedHeaders ? "正在等待首个响应" : assistant.partialAnswer.isEmpty ? "服务已响应，正在处理" : "正在生成"
                Label("\(phase) · \(seconds) 秒",systemImage:"waveform")
                    .atlasFont(.caption.monospacedDigit()).foregroundStyle(Color.railwayAccent)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .accessibilityIdentifier("assistant-generation-status")
            }
        }
    }

    private var contextModePicker: some View {
        Picker("附带地图信息", selection: Binding(get: { assistant.contextMode }, set: {
            assistant.setContextMode($0)
            if $0 != .none && assistant.reference == nil { assistant.prepare(map: map) }
        })) {
            ForEach(AssistantContextMode.allCases) { Text($0.title).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).disabled(assistant.busy)
            .help(assistant.contextMode.explanation).accessibilityIdentifier("assistant-context-mode")
    }

    private var conversationMenu: some View {
        Menu {
            #if os(iOS)
            Button("问答设置", systemImage: "gearshape") { settingsPresented = true }
            if let last = assistant.turns.last(where: { $0.role == "assistant" && !$0.text.isEmpty }) {
                Button("全屏读最近回答", systemImage: "arrow.up.left.and.arrow.down.right") { writing = false; focusedReply = last }
            }
            #endif
            #if os(macOS)
            if embedded {
                Button("问答设置", systemImage:"gearshape"){settingsPresented=true}
                AssistantPlacementMenu()
            }
            #endif
            Button("对话历史", systemImage: "clock.arrow.circlepath") {
                assistant.flushPendingDraft()
                historyPresented = true
            }
            Button("新建对话", systemImage: "plus") { assistant.newConversation() }.disabled(assistant.busy)
            Button("复制整会话（Markdown）", systemImage: "doc.on.doc") { AssistantClipboard.copy(assistant.conversationMarkdown) }
            Button("复制整会话（纯文本）", systemImage: "doc.plaintext") { AssistantClipboard.copy(assistant.conversationPlainText) }
            Button("复制整会话（格式化文本）", systemImage: "doc.richtext") { AssistantClipboard.copyFormatted(assistant.conversationMarkdown) }
        } label: {
            Image(systemName: "ellipsis.circle")
                #if os(iOS)
                .frame(width: 44, height: 44)
                #endif
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("会话操作").accessibilityIdentifier("gpt-conversation-menu")
    }

    private var modelMenu: some View {
                Menu {
                    ForEach(AssistantProvider.allCases) { provider in
                        Section(provider.title) {
                            ForEach(assistant.settings.models.filter { $0.provider == provider }) { model in
                                Button { assistant.selectModel(model) } label: {
                                    Label(model.title, systemImage: assistant.settings.provider == provider && assistant.settings.selectedModel == model.name ? "checkmark" : "cpu")
                                    if !model.note.isEmpty { Text(model.note) }
                                }.help(model.name + (model.note.isEmpty ? "" : "\n" + model.note))
                            }
                            Button("使用 \(provider.title) 当前模型") { assistant.selectProvider(provider) }
                        }
                    }
                    Divider()
                    Button("管理模型…") { settingsPresented = true }
                } label: {
                    Text(assistant.settings.provider.title + " · " + assistant.settings.selectedModel)
                        .lineLimit(1).truncationMode(.middle)
                }.accessibilityIdentifier("gpt-model-menu").disabled(assistant.busy)
    }

    @ViewBuilder private var mapAndNetworkOptions: some View {
            if assistant.contextMode != .none {
            ViewThatFits(in: .horizontal) {
                scopePicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                scopePicker.pickerStyle(.menu)
            }.disabled(assistant.busy)
            if assistant.scope == .route {
                Picker("线路", selection: Binding(get: { assistant.routeKey }, set: {
                    guard !assistant.busy, assistant.routeKey != $0 else { return }
                    assistant.routeKey = $0; assistant.prepare(map: map)
                })) {
                    Text("选择线路").tag("")
                    if !assistant.routeKey.isEmpty, !map.assistantRoutes.contains(where: { $0.id == assistant.routeKey }) {
                        Text("已保存 · \(assistant.contextTitle)").tag(assistant.routeKey)
                    }
                    ForEach(map.assistantRoutes) { route in Text(route.name).tag(route.id) }
                }.disabled(assistant.busy)
            }
            HStack {
                Text(assistant.contextTitle).atlasFont(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer()
                Button { assistant.prepare(map: map) } label: {
                    Label("使用当前地图", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.disabled(assistant.busy).help("使用当前地图更新材料，保留对话")
            }
            DisclosureGroup("\(assistant.contextMode.title)材料 · \(assistant.sendingContext.count) 字符", isExpanded: $previewExpanded) {
                ScrollView { Text(assistant.sendingContext).atlasFont(.system(size: 11, design: .monospaced)).textSelection(.enabled) }
                    .atlasFrame(height: embedded ? 90 : 140)
            }.atlasFont(.caption)
            Text(assistant.contextMode.explanation).atlasFont(.caption2).foregroundStyle(.secondary)
            }
            if assistant.settings.provider == .gpt {
                Toggle("联网搜索", isOn: $assistant.settings.webSearch).disabled(assistant.busy)
            } else if assistant.settings.provider == .claude {
                Toggle("联网搜索", isOn: $assistant.settings.claude.webSearch)
                    .disabled(assistant.busy).accessibilityIdentifier("claude-web-search")
                Toggle("读取网页", isOn: $assistant.settings.claude.webFetch)
                    .disabled(assistant.busy).accessibilityIdentifier("claude-web-fetch")
            }
            if assistant.settings.webToolsEnabled {
                Text(assistant.settings.provider == .claude
                     ? "允许 Claude 按需使用已开启的工具；回答显示实际使用状态和来源，可能产生额外费用。"
                     : assistant.settings.apiProtocol == .responses
                         ? "允许按问题搜索外部资料；可能产生服务商搜索费用。"
                         : "请先在 GPT 设置中使用支持 web_search 的 Responses 端点与模型。")
                    .atlasFont(.caption2).foregroundStyle(.secondary)
            }
    }

    private var conversation: some View {
        GeometryReader { viewport in
          ScrollViewReader { proxy in
                ScrollView {
                    messageList
                    .onGeometryChange(for: ReplyScrollMetrics.self) { view in
                        let rect = view.frame(in: .scrollView)
                        return ReplyScrollMetrics(top:rect.minY,height:rect.height)
                    } action: { new in
                        let old = previousReplyMetrics
                        previousReplyMetrics = new
                        let gap = new.top + new.height - viewport.size.height
                        if abs(new.height - old.height) < 0.5 {
                            if new.top > old.top + 0.5 && gap > 5 { followsReply = false }
                            if new.top < old.top && gap <= 5 { followsReply = true }
                        } else if followsReply && assistant.busy && gap > 1 {
                            followRevision &+= 1
                        }
                    }
                }
                .onChange(of: assistant.busy) { _, busy in
                    if busy { followsReply = true; followRevision &+= 1 }
                }
                .onChange(of: assistant.partialAnswer) { _, text in
                    if followsReply && !text.isEmpty { followRevision &+= 1 }
                }
                .onChange(of: assistant.turns.last?.id) { _, _ in
                    if assistant.turns.last?.role == "user" { followsReply = true }
                    if followsReply { followRevision &+= 1 }
                }
                .task(id: followRevision) {
                    guard followRevision != 0 else { return }
                    await Task.yield()
                    guard !Task.isCancelled, followsReply else { return }
                    let metrics = previousReplyMetrics
                    guard metrics.top + metrics.height > viewport.size.height + 1 else { return }
                    proxy.scrollTo(replyEnd, anchor: .bottom)
                }
                .overlay(alignment: .bottomTrailing) {
                    if !followsReply {
                        Button { followsReply = true; followRevision &+= 1 } label: {
                            Label("回到最新", systemImage: "arrow.down")
                        }.buttonStyle(.borderedProminent).padding(8)
                    }
                }
          }
        }
    }

    private var readingScale:Double { map.sizing.assistant(map.uiScale) }
    private var streamFont:Font {
        #if os(iOS)
        .system(size:mobileReadingSize*readingScale)
        #else
        .system(size:14*readingScale)
        #endif
    }
    private var messageList: some View {
    LazyVStack(alignment: .leading, spacing: 18 * map.sizing.spacing(uiScale)) {
        if assistant.turns.isEmpty {
            Text("例如：这条线路连接哪些地区？所选区段的速度与运营方是什么？")
                .foregroundStyle(.secondary).atlasPadding(.vertical, 20)
        }
        ForEach(assistant.turns) { turn in
            VStack(alignment: .leading, spacing: 6 * map.sizing.spacing(uiScale)) {
                #if os(iOS)
                if turn.role == "assistant" {
                    HStack {
                        Text(turn.model ?? "GPT").atlasFont(.caption.weight(.semibold))
                        Spacer()
                        Button { writing = false; focusedReply = turn } label: {
                            Label("全屏阅读", systemImage: "arrow.up.left.and.arrow.down.right")
                                .atlasFont(.caption).frame(minHeight: 44)
                        }.accessibilityIdentifier("gpt-focus-reply")
                    }
                    .contentShape(Rectangle())
                    .onLongPressGesture { writing = false; focusedReply = turn }
                    .accessibilityHint("也可以长按回答标题，全屏阅读")
                } else { Text("你").atlasFont(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                #else
                Text(turn.role == "user" ? "你" : (turn.model ?? "GPT"))
                    .atlasFont(.caption.weight(.semibold)).foregroundStyle(.secondary)
                #endif
                if let reference = turn.reference {
                    Text("\(turn.contextMode == .summary ? "精简引用" : "引用") · \(reference.title)")
                        .atlasFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .help("快照 \(reference.id.uuidString)\n\(reference.featureIDs.joined(separator: "\n"))")
                }
                if turn.role == "assistant" {
                    AssistantMarkdownView(turn.text).environment(\.atlasUIScale,readingScale)
                    if turn.searchRequested || turn.searched {
                        Label(turn.searched ? "本次已联网搜索" : "本次未执行联网搜索",
                              systemImage: turn.searched ? "globe" : "text.bubble")
                            .atlasFont(.caption).foregroundStyle(.secondary)
                    }
                    if turn.fetchRequested || turn.fetched {
                        Label(turn.fetched ? "本次已读取网页" : "本次未执行网页读取",
                              systemImage: turn.fetched ? "doc.text.magnifyingglass" : "doc")
                            .atlasFont(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(turn.toolWarnings, id: \.self) { warning in
                        Text(warning).atlasFont(.caption).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    if !turn.citations.isEmpty {
                        Text("来源").atlasFont(.caption.weight(.semibold))
                        ForEach(turn.citations, id: \.url) { citation in
                            Link(destination: citation.url) {
                                Text(citation.title + " · " + (citation.url.host ?? ""))
                                    .atlasFont(.caption).lineLimit(2)
                            }
                        }
                    }
                    AssistantCopyMenu(turn: turn)
                } else {
                    AssistantMarkdownView(turn.text, plain: true).environment(\.atlasUIScale,readingScale)
                    if turn.state == .failed || turn.state == .cancelled {
                        HStack {
                            Text(turn.state == .failed ? "未完成 · 已保留问题" : "已停止")
                            if turn.id==assistant.turns.last?.id {
                                Button("重新发送"){assistant.retryLast()}.disabled(assistant.busy)
                                    .accessibilityIdentifier("assistant-retry")
                            }
                        }.atlasFont(.caption)
                    }
                    if turn.id==assistant.partialID,!assistant.partialAnswer.isEmpty {
                        Text(verbatim:assistant.partialAnswer).font(streamFont).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .accessibilityIdentifier("assistant-stream")
                    }
                }
            }.atlasPadding(12).atlasPanelDecoration(.quaternary.opacity(turn.role == "user" ? 0.7 : 0.25),
                                       in: RoundedRectangle(cornerRadius: 12 * uiScale))
                .id(turn.id)
        }
        Color.clear.frame(height: 1).id(replyEnd)
    }
    }

    private var scopePicker: some View {
        Picker("询问范围", selection: Binding(get: { assistant.scope }, set: {
            guard !assistant.busy, assistant.scope != $0 else { return }
            assistant.scope = $0; assistant.prepare(map: map)
        })) {
            ForEach(AssistantScope.allCases) { Text($0.title).tag($0) }
        }.labelsHidden()
    }
}

#if os(macOS)
struct AssistantPlacementMenu: View {
    @EnvironmentObject private var map: RailwayMapStore
    @EnvironmentObject private var assistant: AssistantStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    var body: some View {
        Menu {
            ForEach(AssistantPresentation.allCases) { position in
                Button {
                    assistant.setPresentation(position, map: map)
                    if position == .window { openWindow(id: "railway-assistant") }
                    else {
                        openWindow(id: "main-map")
                        dismissWindow(id: "railway-assistant")
                    }
                } label: {
                    Label(position.title, systemImage: assistant.settings.presentation == position ? "checkmark" : "rectangle")
                }
            }
        } label: { Image(systemName: "rectangle.on.rectangle") }
        .menuStyle(.borderlessButton).fixedSize()
        .help("助手显示位置").accessibilityLabel("助手显示位置")
    }
}
#endif

#if os(iOS)
private struct AssistantReadingRoom: View {
    let turn: AssistantTurn
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    AssistantMarkdownView(turn.text)
                    ForEach(turn.toolWarnings, id: \.self) { Text($0).atlasFont(.caption).foregroundStyle(.secondary) }
                    if !turn.citations.isEmpty {
                        Text("来源").atlasFont(.headline)
                        ForEach(turn.citations, id: \.url) { source in Link(source.title, destination: source.url) }
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle("阅读回答").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.accessibilityIdentifier("gpt-close-focus") }
                ToolbarItem(placement: .primaryAction) { AssistantCopyMenu(turn: turn) }
            }
        }.accessibilityIdentifier("gpt-focused-reader")
    }
}
#endif

@MainActor
enum AssistantClipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
    static func copyFormatted(_ markdown: String) {
        #if os(macOS)
        let value = AssistantRichText.render(markdown, scale: 1)
        writeFormatted(value, to: .general)
        #else
        var item: [String: Any] = [UTType.utf8PlainText.identifier: AssistantMarkdown.plainText(markdown)]
        if let html = AssistantReplyHTML.bundled?.fragment(markdown) {
            let data = Data(("<meta charset=\"utf-8\">" + html).utf8)
            item[UTType.html.identifier] = data
            if let rich = try? NSAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue
            ], documentAttributes: nil), let rtf = AssistantRichText.documentData(rich, type: .rtf) {
                item[UTType.rtf.identifier] = rtf
            }
        }
        UIPasteboard.general.setItems([item])
        #endif
    }
    #if os(macOS)
    @discardableResult
    static func writeFormatted(_ value: NSAttributedString, to board: NSPasteboard) -> Bool {
        board.clearContents()
        board.setString(value.string, forType: .string)
        guard let rtf = AssistantRichText.documentData(value, type: .rtf),
              let html = AssistantRichText.documentData(value, type: .html) else { return false }
        return board.setData(rtf, forType: .rtf) && board.setData(html, forType: .html)
    }
    #endif
}

struct AssistantCopyMenu: View {
    let turn: AssistantTurn
    @State private var copied = false

    var body: some View {
        Menu {
            Button("复制回答（Markdown）", systemImage: "doc.on.doc") {
                AssistantClipboard.copy(AssistantConversationMarkdown.turn(turn))
                copied = true
            }
            Button("复制回答（纯文本）", systemImage: "doc.plaintext") {
                AssistantClipboard.copy(AssistantConversationMarkdown.plainText(turn))
                copied = true
            }
            Button("复制回答（格式化文本）", systemImage: "doc.richtext") {
                AssistantClipboard.copyFormatted(AssistantConversationMarkdown.turn(turn))
                copied = true
            }
        } label: {
            Label(copied ? "已复制" : "复制回答",
                  systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .menuStyle(.borderlessButton)
        .atlasFont(.caption)
        .help("纯文本用于普通粘贴；格式化文本保留样式；Markdown 保留源语法。也可用鼠标选取部分正文复制。")
    }
}

/// 设置窗口在 Mac 上可随窗口伸缩；不再锁定 620 × 680 的内容区。
private struct AtlasSettingsLayout: ViewModifier {
    let scale: Double
    let sizing:InterfaceSizing
    func body(content: Content) -> some View {
        AtlasInterface(scale:scale,sizing:sizing) { content }
        #if os(macOS)
            .frame(minWidth: min(720, max(500, 560 * sizing.panels(scale))), idealWidth: min(900,max(530,680 * sizing.panels(scale))), maxWidth: .infinity,
                   minHeight:min(560,520*scale),idealHeight:min(760,720*scale),maxHeight:.infinity, alignment:.topLeading)
        #endif
    }
}
