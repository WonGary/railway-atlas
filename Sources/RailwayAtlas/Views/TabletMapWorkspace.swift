#if os(iOS)
import SwiftUI
import UIKit

/// The map keeps its identity as the window changes size or a panel moves.
struct TabletMapWorkspace: View {
    @Binding var showPanel: Bool
    @Binding var showPanelSettings: Bool
    @EnvironmentObject private var store: RailwayMapStore
    @EnvironmentObject private var configuration: ConfigurationStore
    @AppStorage("atlas.tablet.dock") private var dock = "right"
    @AppStorage("atlas.tablet.width") private var width = 465.0
    @AppStorage("atlas.tablet.height") private var height = 610.0
    @AppStorage("atlas.tablet.x") private var x = 0.85
    @AppStorage("atlas.tablet.y") private var y = 0.45
    @GestureState private var translation = CGSize.zero
    @GestureState private var resize = CGSize.zero

    var body: some View {
        GeometryReader { g in
            let regular = UIDevice.current.userInterfaceIdiom == .pad && g.size.width >= 700
            let inspector = regular && store.showAssistant
            let floating = dock == "float"
            let docked = inspector && !floating
            let maxW = max(340.0, g.size.width - (floating ? 20 : 335))
            let w = min(max(340, min(width*store.sizing.panelScale,maxW) + resize.width), maxW)
            let h = min(max(280, min(height*store.sizing.panelScale,g.size.height-20) + resize.height),max(180,g.size.height - 20))
            let panelWidth = min(g.size.width*0.48,max(286,min(390.0,max(316.0,g.size.width*0.30))*store.sizing.panelScale))
            let simultaneous = g.size.width >= (docked ? w + 330 + panelWidth : 700)
            let side = regular && showPanel && (!inspector || simultaneous)
            let left = dock == "left"
            let freeX = max(0,g.size.width-w-20)
            let freeY = max(0,g.size.height-h-20)
            ZStack(alignment:.topLeading) {
                MapScreen(openExplorer:{
                    if regular && !simultaneous { store.showAssistant=false }
                    showPanel=true
                }, openSettings:{
                    if showPanel && !regular { showPanelSettings=true } else { store.showSettings=true }
                })
                .padding(.leading, (side && !left ? panelWidth : 0) + (docked && left ? w : 0))
                .padding(.trailing, (side && left ? panelWidth : 0) + (docked && !left ? w : 0))
                .clipped()
                if side {
                    sidebar(regular:true).frame(width:panelWidth,height:g.size.height)
                        .background(.regularMaterial)
                        .offset(x:left ? g.size.width-panelWidth : 0)
                        .accessibilityElement(children:.contain).accessibilityIdentifier("tablet-explorer")
                }
                if inspector {
                    VStack(spacing:0) {
                        HStack(spacing:8) {
                            Menu {
                                Button("靠左",systemImage:"sidebar.left") { dock="left" }
                                Button("靠右",systemImage:"sidebar.right") { dock="right" }
                                Button("浮窗",systemImage:"rectangle.on.rectangle") { dock="float" }
                                Button("恢复默认大小和位置") { width=465; height=610; x=0.85; y=0.45 }
                            } label: { Image(systemName:"rectangle.3.group").frame(width:44,height:44).contentShape(Rectangle()) }
                            .accessibilityLabel("问答布局").accessibilityIdentifier("tablet-chat-layout")
                            HStack {
                                Text("地图问答").font(.headline)
                                Spacer()
                                if floating { Image(systemName:"arrow.up.and.down.and.arrow.left.and.right").foregroundStyle(.secondary) }
                            }.frame(height:44).contentShape(Rectangle())
                                .gesture(DragGesture(coordinateSpace:.global)
                                    .updating($translation){ value,state,_ in state=value.translation }
                                    .onEnded { v in
                                        guard floating else { return }
                                        x=min(1,max(0,x+v.translation.width/max(freeX,1)))
                                        y=min(1,max(0,y+v.translation.height/max(freeY,1)))
                                    })
                            Button { store.showAssistant=false } label: { Image(systemName:"xmark").frame(width:44,height:44).contentShape(Rectangle()) }
                                .accessibilityLabel("关闭问答").accessibilityIdentifier("tablet-chat-close")
                        }.padding(.horizontal,6)
                        Divider()
                        AtlasAssistantView(embedded:true).padding(.horizontal,12)
                        if floating {
                            HStack { Spacer(); grip(floating:true,left:false,size:g.size) }
                        }
                    }
                    .frame(width:w,height:floating ? h : g.size.height)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:floating ? 18 : 0))
                    .shadow(color:.black.opacity(0.14),radius:floating ? 12 : 3)
                    .overlay(alignment:left ? .trailing : .leading) {
                        if !floating { grip(floating:false,left:left,size:g.size) }
                    }
                    .offset(x:floating ? 10+min(freeX,max(0,x*freeX+translation.width)) : (left ? 0 : g.size.width-w),
                            y:floating ? 10+min(freeY,max(0,y*freeY+translation.height)) : 0)
                    .accessibilityElement(children:.contain).accessibilityIdentifier("tablet-chat")
                }
            }
            .frame(width:g.size.width,height:g.size.height,alignment:.topLeading)
            .sheet(isPresented: compact($showPanel, regular)) {
                sidebar(regular:false)
                    .atlasMapSheet(mode:configuration.interfaceSettings.surfaceMode,
                                   opacity:configuration.interfaceSettings.backgroundOpacity(store.panelBackgroundOpacity))
                    .presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
                    .presentationBackgroundInteraction(.enabled(upThrough:.medium))
                    .sheet(isPresented:$showPanelSettings) { AtlasSettingsView(initialPage:.interface) }
            }
            .sheet(isPresented:compact($store.showAssistant,regular)) {
                AtlasAssistantView().atlasMapSheet(mode:configuration.interfaceSettings.surfaceMode,
                    opacity:configuration.interfaceSettings.backgroundOpacity(store.inspectorBackgroundOpacity))
                    .presentationDragIndicator(.visible)
            }
            .onChange(of:store.showAssistant) { _,visible in
                if visible && (!regular || !simultaneous) { showPanel=false }
            }
            .onChange(of:store.selection?.id) { _,value in
                if value != nil && regular && !simultaneous { store.showAssistant=false }
            }
        }
    }
    private func sidebar(regular: Bool) -> some View {
        SidebarView(onRequestClose:{showPanel=false},onSettings:{
            if regular {store.showSettings=true}
            else {showPanelSettings=true}
        })
    }
    private func compact(_ binding: Binding<Bool>,_ regular:Bool) -> Binding<Bool> {
        Binding(get:{!regular && binding.wrappedValue}, set:{ if !regular {binding.wrappedValue=$0} })
    }
    private func grip(floating: Bool,left:Bool,size:CGSize) -> some View {
        let direction: CGFloat = left || floating ? 1 : -1
        let maxWidth=max(340,size.width-(floating ? 20 : 335))
        let maxHeight=max(280,size.height-20)
        return Image(systemName:floating ? "arrow.down.right.and.arrow.up.left" : "line.3.horizontal")
            .rotationEffect(.degrees(floating ? 0 : 90)).foregroundStyle(.secondary)
            .frame(width:floating ? 44 : 22,height:floating ? 30 : 90)
            .background(.thinMaterial,in:Capsule()).contentShape(Rectangle())
            .accessibilityLabel(floating ? "调整问答窗大小" : "调整侧栏宽度")
            .gesture(DragGesture(coordinateSpace:.global).updating($resize) { v,state,_ in
                state=CGSize(width:direction*v.translation.width, height:floating ? v.translation.height : 0)
            }.onEnded { v in
                width=min(maxWidth,max(340,min(width*store.sizing.panelScale,maxWidth)+direction*v.translation.width))/store.sizing.panelScale
                if floating { height=min(maxHeight,max(280,min(height*store.sizing.panelScale,maxHeight)+v.translation.height))/store.sizing.panelScale }
            })
    }
}
#endif
