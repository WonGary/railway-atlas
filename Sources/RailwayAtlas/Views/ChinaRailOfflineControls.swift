import SwiftUI
import RailwayCore

struct ChinaRailOfflineControls:View {
    @ObservedObject var map:RailwayMapStore
    var compact=false
    @State private var query=""
    @State private var scope="all"
    @AppStorage(RailwayMapStore.railAutoKey) private var railAuto=false
    @AppStorage("atlas.sync.cnrail.last") private var checked=0.0
    private func regionPicker(_ m:ChinaRailOffline.Manifest)->some View {
        Picker("细轨范围",selection:$scope){
            Text("全国").tag("all")
            ForEach(m.regions.keys.sorted(),id:\.self){Text(m.regions[$0] ?? $0).tag($0)}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            SectionCaption(title:"全国铁路离线包",detail:ChinaRailOffline.manifest?.geometryDate ?? "随包目录")
            if let m=ChinaRailOffline.manifest,let c=ChinaRailOffline.catalog{
                if !compact {
                    Text("\(c.lines.count) 条具名线路或分段。点选可看本地轨迹，有来源的站所会标在图上。").atlasFont(.caption)
                    TextField("搜索线路或车站，例如甘其毛都",text:$query).textFieldStyle(.roundedBorder)
                    if !query.isEmpty {
                        let q=query.trimmingCharacters(in:.whitespacesAndNewlines),key=c.aliases[q] ?? q
                        let hits=c.lines.filter{$0.name.contains(key)}
                        ForEach(Array(hits.prefix(8))){r in Button(r.name+" · "+r.kind){map.focusOffline(r)}}
                        let refs=(ChinaRailOffline.atName[q] ?? []).flatMap(\.ids)
                        ForEach(Array(Set(refs)).sorted(),id:\.self){id in
                            if let r=ChinaRailOffline.byID[id]{Button(q+" → "+r.name){map.focusOffline(r)}}
                        }
                        if hits.isEmpty && refs.isEmpty{Text("未收录这个名称。").atlasFont(.caption)}
                    }
                    regionPicker(m)
                    let cells=m.cells.filter{scope=="all" || $0.value.region==scope}
                    let size=cells.values.reduce(0){$0+$1.bytes}
                    let have=cells.filter{map.cnInstalled.cells[$0.key]==$0.value.sha256}.count
                    Text(String(format:"%.1f MB · 已保存 %d/%d 个网格",Double(size)/1e6,have,cells.count)).atlasFont(.caption)
                    HStack{
                        Button("下载细轨"){Task{await map.installOfflineRegion(scope)}}.disabled(map.cnDownloading || map.cnReopen)
                        Button("看本地地图"){map.openNationalOfflineMap()}
                    }
                }else{
                    HStack {
                        Text("\(c.lines.count) 条线路或分段 · 已保存 \(map.cnInstalled.cells.count)/\(m.cells.count) 格细轨")
                            .atlasFont(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    DisclosureGroup("下载全国或分区细轨"){
                        HStack {
                            regionPicker(m)
                            let bytes=m.cells.values.filter{scope=="all" || $0.region==scope}.reduce(0){$0+$1.bytes}
                            Button(String(format:"下载 %.1f MB",Double(bytes)/1e6)){Task{await map.installOfflineRegion(scope)}}
                        }.disabled(map.cnDownloading || map.cnReopen)
                    }.atlasFont(.caption)
                }
                HStack {
                    Button("检查线路更新"){map.syncOfflineRail(apply:false)}.disabled(map.cnDownloading || map.cnReopen)
                    Button("更新已保存线路"){map.syncOfflineRail(apply:true)}.disabled(map.cnDownloading || map.cnReopen)
                    if map.cnSyncing { Button("取消"){map.cancelOfflineSync()} }
                }.atlasControlSize(.small)
                Toggle("在线时每日自动更新",isOn:$railAuto).atlasControlSize(.small)
                Text("同步全国目录、站点、简图及已保存地区的细轨。")
                    .atlasFont(.caption2).foregroundStyle(.secondary)
                if checked>0{
                    Text("上次检查 "+Date(timeIntervalSince1970:checked).formatted(date:.abbreviated,time:.shortened)).atlasFont(.caption2).foregroundStyle(.secondary)
                }
                if !map.cnPackStatus.isEmpty{Text(map.cnPackStatus).atlasFont(.caption)}
                if !compact {
                    Text("地区按地理网格划分。地铁、站台和历史车次另用独立数据，不含卫星底图。").atlasFont(.caption2).foregroundStyle(.secondary)
                }
                Link("© OpenStreetMap contributors · ODbL 1.0",destination:URL(string:"https://www.openstreetmap.org/copyright")!).atlasFont(.caption2)
            }else{Text("未找到随包全国目录。").atlasFont(.caption)}
        }
    }
}

struct ChinaRailOfflineStops:View {
    let drawing:ChinaRailOffline.Drawing
    @ObservedObject var map:RailwayMapStore
    var expanded=false
    @State private var open=false
    var body:some View{
        if !drawing.stops.isEmpty || !drawing.connections.isEmpty{
            DisclosureGroup(drawing.order=="relation-order" ? "沿线站序 · \(drawing.stops.count)" : "关系收录的站所 · \(drawing.stops.count)（非时刻表顺序）",isExpanded:$open){
                ScrollView{
                    VStack(alignment:.leading,spacing:4){
                        ForEach(Array(drawing.stops.enumerated()),id:\.offset){i,s in
                            Button((drawing.order=="relation-order" ? "\(i+1). ":"")+s.name){map.select(RailwayMapStore.item(s.pin))}
                                .buttonStyle(.plain).accessibilityIdentifier("cn-stop-\(s.osm)")
                        }
                        ForEach(drawing.connections,id:\.osm){s in Button("接轨站："+s.name){map.select(RailwayMapStore.item(s.pin))}.buttonStyle(.plain)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(maxHeight:165)
            }.atlasFont(.caption).onAppear{open=expanded}
        }
    }
}

struct DataUpdateControls:View {
    @ObservedObject var map:RailwayMapStore
    @ObservedObject var library:TimetableLibraryStore
    @AppStorage(RailwayMapStore.metroAutoKey) private var metro=false
    @AppStorage(RailwayMapStore.luluAutoKey) private var lulu=false
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack{
                Text("全国城轨概览").atlasFont(.headline)
                Spacer()
                Button("检查城轨增量更新"){map.refreshNationalMetroOverview()}
                    .disabled(map.nationalMetroLoading || map.nationalMetroWork != nil)
            }
            Text(map.nationalMetroStatus).atlasFont(.caption).foregroundStyle(.secondary)
            Toggle("在线时每日自动更新城轨",isOn:$metro)
            Divider()
            HStack{
                Text("路路通时刻与经由").atlasFont(.headline)
                Spacer()
                if library.busy{ProgressView().controlSize(.small)}
                Button("同步路路通"){Task{await library.synchronizeLulu()}}.disabled(library.busy)
            }
            Text(library.lulu.map{"\($0.edition) · \($0.services.count) 条车次"} ?? "尚未下载路路通时刻库")
                .atlasFont(.caption).foregroundStyle(.secondary)
            Toggle("在线时每日自动同步路路通",isOn:$lulu)
            if let status=library.message {Text(status).atlasFont(.caption).textSelection(.enabled)}
            Text("路路通官网通过 HTTP 提供资料，无签名。同步保留旧版，不改历史快照和护照。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            if map.mapMode != .apple {
                Text("当前为缓存或离线模式，自动更新暂停。手动更新需要联网。").atlasFont(.caption).foregroundStyle(.orange)
            }
        }.atlasControlSize(.small)
    }
}
