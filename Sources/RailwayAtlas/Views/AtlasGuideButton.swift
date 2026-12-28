import SwiftUI
#if os(iOS)
import UIKit
#endif

struct AtlasReaderGuide: Decodable {
    struct Topic: Decodable, Identifiable {
        let id, title: String
        let steps: [String]
    }
    struct Feature: Decodable, Identifiable {
        let id, name, topic: String
        let values: [String:String]
        func text(platform: String) -> String? { values[platform] ?? values["apple"] ?? values["all"] }
    }
    let edition: String
    let topics: [Topic]
    let features: [Feature]
    static func load(_ bundle: Bundle = .main) throws -> Self {
        var url = bundle.url(forResource:"atlas-guide", withExtension:"json", subdirectory:"Resources")
            ?? bundle.url(forResource:"atlas-guide", withExtension:"json")
        #if SWIFT_PACKAGE
        if url == nil { url = Bundle.module.url(forResource:"atlas-guide",withExtension:"json",subdirectory:"Resources") }
        #endif
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        return try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
    }
}

struct AtlasGuideButton: View {
    @State private var open = false
    var body: some View {
        Button("使用手册",systemImage:"book"){ open = true }
            .accessibilityIdentifier("atlas-guide-open")
            .sheet(isPresented:$open){ AtlasGuideReader() }
    }
}

struct AtlasGuideReader: View {
    @EnvironmentObject private var map: RailwayMapStore
    private var mapCredits: some View {
        VStack(alignment: .leading, spacing: 12) {
            if map.mapMode == .apple {
                if let url = map.activeBasemapAttributionURL {
                    Link("当前底图 · \(map.activeBasemapAttributionTitle)", destination: url)
                } else { Text("当前底图 · \(map.activeBasemapAttributionTitle)") }
            }
            if map.mapMode == .apple,let labels=map.vectorLabelSource {
                Text("当前地名 · \(labels.title)")
            }
            if map.displayedBasemapSource != .esri || map.mapMode != .apple,let url=BasemapSource.esri.attributionURL {
                Link("卫星影像 · \(BasemapSource.esri.attributionTitle)",destination:url)
            }
            Text("[© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) · [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/)")
            Text("铁路瓦片与底图 · [OpenRailwayMap](https://openrailwaymap.app/) · [VersaTiles](https://versatiles.org/) · [OpenFreeMap](https://openfreemap.org/) · [© OpenMapTiles](https://openmaptiles.org/) · [Apple 地图](https://www.apple.com/maps/) · [高德地图](https://lbs.amap.com/)")
            OperatorMarkCredits()
            Text("新加坡车站出口 · [Land Transport Authority](https://data.gov.sg/datasets/d_b39d3a0871985372d7e1637193335da5/view) · [Singapore Open Data Licence](https://data.gov.sg/open-data-licence)")
            Text("车次与径路 · [中国铁路地图](https://cnrail.geogv.com/) · [Jeremy Gao](https://github.com/wensimehrp/chinese-railway-gtfs)（[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)）。本机时刻库 · [路路通](http://www.lltskb.com/)")
            Text("卫星陆界 · 天地图 / [干旱区生态与资源科学数据中心](https://dcxjegi.cn/portal/metadata/899cdd10-14f1-4cfa-8a97-c652f59e7b4e) · CC BY 4.0。其他陆界参考 [UN Map](https://www.arcgis.com/home/item.html?id=ad0c649755114b3cb3be0091696129df)，国名参考 [联合国 M49](https://unstats.un.org/unsd/methodology/m49/overview/?lang=zh)。藏南地名取自民政部六批公告。")
            Text("沿线地理 · [Natural Earth](https://www.naturalearthdata.com/) · 天地图 / 干旱区生态与资源科学数据中心")
            Text("票面排字与 CRTicket Digits · 感谢 [Xulostinty / make_ticket](https://github.com/Xulostinty/make_ticket)。车次数字参考 Liberation Serif。")
            Text("城轨配色 · [RMG Palette](https://github.com/railmapgen/rmg-palette)（[GPL-3.0](https://www.gnu.org/licenses/gpl-3.0.html)）· [Wikidata](https://www.wikidata.org/) · [Wikipedia](https://www.wikipedia.org/)")
        }
        .font(.callout).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary).textSelection(.enabled)
        .accessibilityIdentifier("settings-map-credits")
    }
    @Environment(\.dismiss) private var dismiss
    @State private var guide: AtlasReaderGuide?
    @State private var failed = false
    @State private var query = ""
    private let release = URL(string:"https://github.com/WonGary/railway-atlas/releases")!
    private var platform: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "ios"
        #else
        "mac"
        #endif
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("铁道漫游使用手册").font(.title2.bold())
                Spacer()
                Button("完成"){dismiss()}.accessibilityIdentifier("atlas-guide-close")
            }
            if let guide {
                Text(guide.edition+" · 离线手册").foregroundStyle(.secondary)
                TextField("查找主题，例如：备份、站台",text:$query).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("查找手册主题")
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        let topics = guide.topics.filter { query.isEmpty || ([$0.title]+$0.steps).joined().localizedStandardContains(query) }
                        ForEach(topics) { topic in
                            DisclosureGroup(topic.title) {
                                VStack(alignment:.leading,spacing:8) {
                                    ForEach(Array(topic.steps.enumerated()),id:\.offset){ n,s in
                                        Text("\(n+1). \(s)").frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                                    }
                                }.padding(.vertical,5)
                            }
                        }
                        let showCredits=query.isEmpty || "地图来源与版权 运营商 标志 署名 影像 地名 Esri Vantor Earthstar OpenStreetMap OSM OpenMapTiles OpenFreeMap VersaTiles 高德 Apple 许可 credits".localizedStandardContains(query)
                        if showCredits {
                            DisclosureGroup("地图来源与版权") { mapCredits.padding(.vertical,8) }
                        }
                        if topics.isEmpty && !showCredits { Text("没有找到这个主题。可以试试“护照”或“线路”。").foregroundStyle(.secondary) }
                        Divider()
                        DisclosureGroup("本平台的功能与限制") {
                            VStack(alignment:.leading,spacing:8) {
                                ForEach(guide.features){ f in
                                    if let info=f.text(platform:platform) {
                                        VStack(alignment:.leading){Text(f.name).bold();Text(info).textSelection(.enabled)}
                                    }
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }.padding(.vertical,6)
                }
            } else if failed {
                Text("安装包里缺少可读的手册。可以先到发行页查看当前版本说明。")
            } else { ProgressView("正在打开随包手册") }
            Link("查看 GitHub 已发布版本（需联网）",destination:release)
        }.padding()
        #if os(macOS)
        .frame(minWidth:440,idealWidth:570,minHeight:430,idealHeight:620)
        #endif
        .task { do { guide = try AtlasReaderGuide.load() } catch { failed = true } }
    }
}

private struct OperatorMarkCredits: View {
    struct Credit: Decodable, Identifiable {
        let id, name, sourceTerms, source: String
        let filePage, attribution, licenseURL: String?
    }
    @State private var expanded = false
    private static let items: [Credit] = {
        for folder in ["Resources", nil] {
            if let url = Bundle.main.url(forResource: "operator-marks-licenses", withExtension: "json", subdirectory: folder),
               let data = try? Data(contentsOf: url),
               let list = try? JSONDecoder().decode([Credit].self, from: data) { return list }
        }
        return []
    }()
    var body: some View {
        DisclosureGroup("运营商标志来源与许可", isExpanded: $expanded) {
            if expanded {
                Text("图形经裁边、缩放或转换为 PNG。商标归各权利人，许可相同的衍生图形沿用原许可。")
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.items) { item in
                        VStack(alignment: .leading) {
                            Text(item.name)
                            if let author = item.attribution { Text(author) }
                            if let url = URL(string: item.filePage ?? item.source) { Link("图形来源", destination: url) }
                            if let path = item.licenseURL, let url = URL(string: path) {
                                Link(item.sourceTerms, destination: url)
                            } else { Text(item.sourceTerms) }
                        }
                    }
                }
            }
        }
    }
}
