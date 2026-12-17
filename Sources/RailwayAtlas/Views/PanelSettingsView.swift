import RailwayCore
import SwiftUI

/// Embed in AtlasSettingsView's interface page; inherits RailwayMapStore.
struct PanelSettingsView: View {
    @EnvironmentObject private var map: RailwayMapStore
    @Environment(\.atlasUIScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 16 * scale) {
            panelSettings(side: .left, visible: $map.panelVisible, layout: $map.panelLayout,
                          width: $map.panelWidth)
            Divider()
            panelSettings(side: .right, visible: $map.inspectorVisible, layout: $map.inspectorLayout,
                          width: $map.inspectorWidth)
            Text("左右面板可分别隐藏、浮动或贴边分屏；拖动面板朝向地图的一侧可调宽度。小、中、大只改变左侧浮窗高度，切换分屏后仍会保留。")
                .atlasFont(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("背景透明度也适用于贴边分屏。窗口太窄时，地图会暂时收起一侧面板，扩大窗口后恢复。")
                .atlasFont(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("panel-settings")
    }

    private func panelSettings(side: DesktopPanelSide, visible: Binding<Bool>, layout: Binding<MapPanelLayout>,
                               width: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            Toggle("显示" + side.title, isOn: visible).atlasFont(.headline)
            Picker(side.title + "布局", selection: layout) {
                ForEach(MapPanelLayout.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 4 * scale) {
                Text("基准宽度 \(Int(width.wrappedValue)) 点").monospacedDigit()
                Slider(value: width, in: side.widthRange, step: 1)
                    .accessibilityLabel(side.title + "基准宽度")
            }
            if side == .left {
                Picker("左侧浮窗大小", selection: $map.panelSize) {
                    ForEach(MapPanelSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(layout.wrappedValue != .floating)
            }
        }
    }

}

struct InterfaceSurfaceSettingsView: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var map: RailwayMapStore
    @Environment(\.atlasUIScale) private var scale

    private var controls: [MapControl] {
        #if os(iOS)
        MapControl.allCases.filter { $0 != .credit }
        #else
        MapControl.allCases.filter { $0 != .launcher && $0 != .stationBoard && $0 != .credit }
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            Text("部件透明度").atlasFont(.headline)
            #if os(iOS)
            surfacePicker
            #endif
            MapOpacitySlider(title: "全部地图部件", opacity: $configuration.interfaceSettings.surfaceGroupOpacity)
                .accessibilityIdentifier("opacity-surfaceGroupOpacity")
            Text("向右拖动可让背景变透明，文字和图标保持清晰。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            DisclosureGroup("高级") {
              VStack(alignment: .leading, spacing: 10 * scale) {
                #if os(macOS)
                surfacePicker
                #endif
                Text(configuration.interfaceSettings.surfaceMode.detail)
                    .atlasFont(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("逐部件透明度") {
                  VStack(alignment: .leading, spacing: 10 * scale) {
                    #if os(macOS)
                    MapOpacitySlider(title: "左侧面板", opacity: $map.panelBackgroundOpacity)
                    MapOpacitySlider(title: "右侧面板", opacity: $map.inspectorBackgroundOpacity)
                    #else
                    MapOpacitySlider(title: "探索与要素面板", opacity: $map.panelBackgroundOpacity)
                    MapOpacitySlider(title: "地图助手面板", opacity: $map.inspectorBackgroundOpacity)
                    #endif
                    ForEach(controls) { control in
                    MapOpacitySlider(title: control.title + "背景透明度",
                                     opacity: $configuration.interfaceSettings[dynamicMember: control.opacity])
                        .accessibilityIdentifier("opacity-" + control.rawValue)
                    }
                  }.padding(.vertical, 6)
                }
                Toggle("默认显示顶部地图控件",
                       isOn: $configuration.interfaceSettings.topControlsVisible)
                Toggle("默认显示底部地图控件",
                       isOn: $configuration.interfaceSettings.bottomControlsVisible)
                Toggle("默认显示播放栏",
                       isOn: $configuration.interfaceSettings.experienceControlsVisible)
                Text("地图工具栏的「地图浮窗」可暂时收起或恢复单个控件。播放栏收起后仍会继续播放。")
                    .atlasFont(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
              }.padding(.vertical, 6)
            }
        }
    }

    private var surfacePicker: some View {
        Picker("浮窗表面", selection: $configuration.interfaceSettings.surfaceMode) {
            ForEach(AtlasSurfaceMode.allCases) { mode in Text(mode.title).tag(mode) }
        }.pickerStyle(.segmented)
    }
}

struct MapOpacitySlider: View {
    let title: String
    @Binding var opacity: Double
    @Environment(\.atlasUIScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(((1 - opacity) * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
            }.accessibilityHidden(true)
            Slider(value: Binding(get: { 1 - opacity }, set: { opacity = 1 - $0 }),
                   in: 0...1, step: 0.01)
                .accessibilityLabel(title)
        }
    }
}
