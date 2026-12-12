import SwiftUI
import RailwayCore

struct ChinaRailOfflineControls:View {
    @ObservedObject var map:RailwayMapStore
    @State private var query=""
    @State private var scope="all"
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            SectionCaption(title:"全国铁路离线包",detail:"简图随包 · 细轨另存")
            if let m=ChinaRailOffline.manifest,let c=ChinaRailOffline.catalog{
                Text("\(c.lines.count) 条具名线路或分段。点选可看本地轨迹，有来源的站所会标在图上。").font(.caption)
                TextField("搜索线路或车站，例如甘其毛都",text:$query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("cnrail-search")
                if !query.isEmpty {
                    let q=query.trimmingCharacters(in:.whitespacesAndNewlines),key=c.aliases[q] ?? q
                    let hits=c.lines.filter{$0.name.contains(key)}
                    ForEach(Array(hits.prefix(8))){r in Button(r.name+" · "+r.kind){map.focusOffline(r)}}
                    let refs=(ChinaRailOffline.atName[q] ?? []).flatMap(\.ids)
                    ForEach(Array(Set(refs)).sorted(),id:\.self){id in
                        if let r=ChinaRailOffline.byID[id]{Button(q+" → "+r.name){map.focusOffline(r)}.accessibilityIdentifier("cnrail-member-"+id)}
                    }
                    if hits.isEmpty && refs.isEmpty{Text("未收录这个名称。").font(.caption)}
                }
                Picker("细轨范围",selection:$scope){Text("全国").tag("all");ForEach(m.regions.keys.sorted(),id:\.self){Text(m.regions[$0] ?? $0).tag($0)}}
                    .accessibilityIdentifier("cnrail-region")
                let cells=m.cells.filter{scope=="all" || $0.value.region==scope}
                let size=cells.values.reduce(0){$0+$1.bytes}
                let have=cells.filter{map.cnInstalled.cells[$0.key]==$0.value.sha256}.count
                Text(String(format:"%.1f MB · 已保存 %d/%d 个网格",Double(size)/1e6,have,cells.count)).font(.caption)
                HStack{
                    Button("下载细轨"){Task{await map.installOfflineRegion(scope)}}.disabled(map.cnDownloading).accessibilityIdentifier("cnrail-download")
                    Button("看本地地图"){map.openNationalOfflineMap()}
                }
                if !map.cnPackStatus.isEmpty{Text(map.cnPackStatus).font(.caption)}
                Text("地区按地理网格划分。地铁、站台和历史车次另用独立数据，不含卫星底图。").font(.caption2).foregroundStyle(.secondary)
                Link("© OpenStreetMap contributors · ODbL 1.0",destination:URL(string:"https://www.openstreetmap.org/copyright")!).font(.caption2)
            }else{Text("未找到随包全国目录。").font(.caption)}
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
            }.font(.caption).onAppear{open=expanded}.accessibilityIdentifier("cnrail-stops")
        }
    }
}
