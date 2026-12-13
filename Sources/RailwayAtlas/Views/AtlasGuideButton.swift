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
                        if topics.isEmpty { Text("没有找到这个主题。可以试试“护照”或“线路”。").foregroundStyle(.secondary) }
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
