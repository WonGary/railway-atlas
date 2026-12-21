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

struct InterfaceSizeControls:View {
    @EnvironmentObject private var map:RailwayMapStore
    @State private var fine=CommandLine.arguments.contains("--sizing-check")
    private var selection:String {
        if map.uiScale == 1,let match=InterfaceSizing.presets.first(where:{$0.1==map.sizing}){return match.0}
        return "自定义"
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("界面大小").font(.headline)
                if selection=="自定义" { Text(selection).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("还原尺寸"){map.resetSizing()}.accessibilityIdentifier("size-reset")
            }
            Button { map.applySizePreset(InterfaceSizing.presets.count-1) } label: {
                HStack {
                    Label("大字紧凑",systemImage:"textformat.size").font(.body.weight(.semibold))
                    Spacer()
                    if selection == "大字紧凑" { Image(systemName:"checkmark.circle.fill") }
                }.padding(.horizontal,12).frame(minHeight:36)
                    .background(Color.railwayAccent.opacity(0.13),in:RoundedRectangle(cornerRadius:8))
                    #if os(iOS)
                    .frame(minHeight:44)
                    #endif
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.railwayAccent)
                .accessibilityAddTraits(selection == "大字紧凑" ? .isSelected:[])
                .accessibilityIdentifier("size-compact")
            HStack(spacing:4) {
                ForEach(InterfaceSizing.presets.indices.dropLast(),id:\.self){index in
                    let preset=InterfaceSizing.presets[index]
                    let active=selection==preset.0
                    Button {map.applySizePreset(index)} label:{
                        Text(preset.0).font(.system(size:13,weight:active ? .semibold:.regular))
                            .lineLimit(1).minimumScaleFactor(0.78)
                            .frame(maxWidth:.infinity,minHeight:30)
                            .foregroundStyle(active ? Color.white:Color.primary)
                            .background(active ? Color.railwayAccent:Color.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:7))
                            #if os(iOS)
                            .frame(minHeight:44)
                            #endif
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                    .accessibilityIdentifier("size-preset-\(index)")
                }
            }
            HStack {
                VStack(alignment:.leading,spacing:map.sizing.spacing(map.uiScale)*4) {
                    Text("成都西 → 广元").atlasFont(.headline)
                    Text("08:16  ·  站台 3").atlasFont(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                Label("上车",systemImage:"play.fill").atlasFont(.subheadline)
                    .padding(.horizontal,10*map.controlScale).padding(.vertical,5*map.controlScale)
                    .background(Color.railwayAccent.opacity(0.13),in:RoundedRectangle(cornerRadius:6))
                    .fixedSize()
            }.padding(10*map.sizing.spacingScale)
                .frame(maxWidth:max(220,300*map.windowScale))
                .background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:10))
                .frame(maxWidth:.infinity,alignment:.center)
                .accessibilityElement(children:.combine).accessibilityLabel("尺寸预览")
            HStack(spacing:10) {
                Text("成都").font(.system(size:14*map.sizing.satelliteLabelScale,weight:.semibold))
                    .foregroundStyle(.white).padding(.horizontal,10).padding(.vertical,5)
                    .background(Color(red:0.15,green:0.26,blue:0.28),in:RoundedRectangle(cornerRadius:6))
                Text("GPT  ·  下一站是广元。").font(.system(size:14*map.sizing.assistant(map.uiScale)))
                    .fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity).accessibilityLabel("卫星地名和对话字号预览")
            DisclosureGroup("分别调节",isExpanded:$fine) {
                VStack(spacing:8) {
                    sizeRow("界面文字", "font", $map.sizing.fontScale, 0.75...1.6)
                    sizeRow("卫星地名", "satellite", $map.sizing.satelliteLabelScale, 0.75...1.8)
                    DisclosureGroup("车站名与站区标注") {
                        VStack(spacing:8) {
                            sizeRow("铁路车站名","stationLabelScale",$map.sizing.stationLabelScale,0.6...2)
                            sizeRow("地铁与市域站名","transitLabelScale",$map.sizing.transitLabelScale,0.6...2)
                            sizeRow("选中与高亮站名","highlightLabelScale",$map.sizing.highlightLabelScale,0.6...2)
                            sizeRow("站台与出入口","platformLabelScale",$map.sizing.platformLabelScale,0.6...2)
                            sizeRow("总览站名密度","stationLabelDensity",$map.sizing.stationLabelDensity,0.6...2)
                        }.padding(.top,6)
                    }
                    sizeRow("GPT 对话", "assistant", $map.sizing.assistantFontScale, 0.75...2)
                    sizeRow("按钮", "button", $map.sizing.buttonScale, 0.7...1.5)
                    sizeRow("浮窗与侧栏", "panel", $map.sizing.panelScale, 0.75...1.5)
                    sizeRow("内容间距", "spacing", $map.sizing.spacingScale, 0.6...1.5)
                    Divider()
                    sizeRow("整体缩放", "overall", $map.uiScale, 0.75...1.6)
                    Text("每格 5%。卫星地名独立于界面缩放。GPT 对话适用于所有模型。切换预设会重设各项比例，保留左右栏基准宽度。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(.top,8)
            }.accessibilityIdentifier("size-fine")
        }
        .font(.body).controlSize(.regular)
        .accessibilityIdentifier("interface-sizing")
    }
    private func sizeRow(_ title:String,_ key:String,_ value:Binding<Double>,_ range:ClosedRange<Double>)->some View{
        VStack(spacing:2) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value.wrappedValue*100).rounded()))%").monospacedDigit()
                Button("重置"){value.wrappedValue=1}.font(.caption).buttonStyle(.borderless)
                    .accessibilityLabel("重置"+title)
            }
            Slider(value:Binding(get:{value.wrappedValue},set:{value.wrappedValue=($0*20).rounded()/20}),in:range,step:0.05)
                .accessibilityLabel(title).accessibilityIdentifier("size-"+key)
        }
    }
}
