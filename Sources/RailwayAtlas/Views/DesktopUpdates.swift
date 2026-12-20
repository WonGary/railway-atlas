#if os(macOS)
import AppKit
import CryptoKit
import Foundation
import SwiftUI

enum DesktopUpdate {
    static let key = "RGv9pQwnsjTigOvGT1qra/xrv68jupKYSsp12ar1rUs="
    private static let base = "https://github.com/WonGary/railway-atlas/releases/"
    struct Manifest: Decodable, Sendable {
        struct Package: Decodable, Sendable {
            let name: String
            let bytes: Int
            let sha256: String
        }
        let version: String
        let build: Int
        let schema: Int
        let mac: Package
        var id: String { "\(version)（\(build)）" }
    }
    private struct Envelope: Decodable { let payload:Data;let signature:Data }
    struct Failure: LocalizedError {
        let reason: String
        init(_ reason:String) { self.reason=reason }
        var errorDescription:String? { reason }
    }
    static func verified(_ data:Data) throws -> Manifest {
        let env=try JSONDecoder().decode(Envelope.self,from:data)
        let publicKey=try Curve25519.Signing.PublicKey(rawRepresentation:Data(base64Encoded:key)!)
        guard publicKey.isValidSignature(env.signature,for:env.payload) else{throw Failure("更新签名无效。")}
        let item=try JSONDecoder().decode(Manifest.self,from:env.payload)
        guard item.schema==1, (1...99).contains(item.build),
              item.version.range(of:#"^[0-9]{1,4}\.[0-9]{1,3}\.[0-9]{1,3}$"#,options:.regularExpression) != nil,
              item.mac.name=="Railway-Atlas-\(item.version)-macOS-Native.zip",
              (1...250_000_000).contains(item.mac.bytes),item.mac.sha256.count==64 else {throw Failure("更新清单格式无效。")}
        return item
    }
    static func newer(_ item:Manifest, than info:[String:Any])->Bool {
        guard let version=info["CFBundleShortVersionString"] as? String,
              let old=info["CFBundleVersion"] as? String,let number=Int(old) else{return false}
        let order=item.version.compare(version,options:.numeric)
        return order == .orderedDescending || (order == .orderedSame && item.build>number)
    }
    private struct Release:Decodable {
        struct Asset:Decodable {let name:String,id:Int,size:Int}
        let assets:[Asset]
    }
    private static func request(_ url:URL,asset:Bool=false)->URLRequest {
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
        request.httpShouldHandleCookies=false
        request.setValue("RailwayAtlas/1.1.2",forHTTPHeaderField:"User-Agent")
        if asset{request.setValue("application/octet-stream",forHTTPHeaderField:"Accept")}
        return request
    }
    private static func read(_ req:URLRequest,limit:Int=65_536) async throws->Data {
        let (data,response)=try await URLSession.shared.data(for:req)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url?.scheme=="https",
              data.count<=limit else{throw Failure("未获取到正式更新清单。")}
        return data
    }
    static func check() async throws -> Manifest? {
        let data:Data
        do {
            data=try await read(request(URL(string:base+"latest/download/desktop-update.json")!))
        }catch let e as URLError where [.timedOut,.networkConnectionLost,.cannotConnectToHost].contains(e.code) {
            // A transport failure can use the GitHub API for the same signed asset.
            // A rejected signature or HTTP denial never takes this path.
            try Task.checkCancellation()
            let api="https://api.github.com/repos/WonGary/railway-atlas/releases/"
            let info=try await read(request(URL(string:api+"latest")!),limit:512_000)
            let release=try JSONDecoder().decode(Release.self,from:info)
            guard let entry=release.assets.first(where:{$0.name=="desktop-update.json"}),
                  (1...65_536).contains(entry.size),entry.id>0 else{throw Failure("此版本未提供更新清单。")}
            data=try await read(request(URL(string:api+"assets/\(entry.id)")!,asset:true))
        }
        let item=try verified(data)
        return newer(item,than:Bundle.main.infoDictionary ?? [:]) ? item : nil
    }
    private static func run(_ path:String,_ arguments:[String]) throws {
        let process=Process()
        process.executableURL=URL(fileURLWithPath:path)
        process.arguments=arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus==0 else {throw Failure("应用解包或签名检查失败。")}
    }
    static let localFiles = ["station-directory/card-contours.json","passport-mapped-lines.json","passport-rail-ferry.json",
                             "passport-route-keys.sqlite","passport-shide-202501.json","passport-track-witnesses.json",
                             "public-passenger-calendar.sqlite","train-lookup-snapshots.sqlite"]
    static func install(_ item:Manifest) async throws {
        let address=base+"download/web-v\(item.version)-build\(item.build)/"+item.mac.name
        let (file, response)=try await URLSession.shared.download(from:URL(string:address)!)
        defer {try? FileManager.default.removeItem(at:file)}
        guard (response as? HTTPURLResponse)?.statusCode==200 else {throw Failure("下载未完成。")}
        try replace(Bundle.main.bundleURL,with:file,item:item)
    }
    static func replace(_ app:URL,with archive:URL,item:Manifest) throws {
        let files=FileManager.default
        let parent=app.deletingLastPathComponent()
        guard app.pathExtension=="app",app.standardizedFileURL.path==app.resolvingSymlinksInPath().path,
              files.isWritableFile(atPath:parent.path),
              let info=Bundle(url:app)?.infoDictionary,info["CFBundleIdentifier"] as? String=="app.railwayatlas.mac",
              newer(item,than:info) else {throw Failure("请从可写的应用目录运行，且只能更新到更高版本。")}
        let data=try Data(contentsOf:archive,options:.mappedIfSafe)
        guard data.count==item.mac.bytes,SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==item.mac.sha256
        else {throw Failure("安装包与签名清单不符。")}
        let stage=parent.appendingPathComponent(".railway-atlas-previous."+UUID().uuidString,isDirectory:true)
        try files.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var exchanged=false
        defer { if !exchanged {try? files.removeItem(at:stage)} }
        try run("/usr/bin/ditto",["-x","-k",archive.path,stage.path])
        let next=stage.appendingPathComponent("Railway Atlas.app")
        guard let nextInfo=Bundle(url:next)?.infoDictionary,nextInfo["CFBundleIdentifier"] as? String=="app.railwayatlas.mac",
              nextInfo["CFBundleShortVersionString"] as? String==item.version,nextInfo["CFBundleVersion"] as? String==String(item.build),
              nextInfo["RailwayReleaseChannel"] as? String=="stable" else {throw Failure("更新包的应用或版本不匹配。")}
        guard let minimum=nextInfo["LSMinimumSystemVersion"] as? String else {throw Failure("未声明最低系统版本。")}
        let os=ProcessInfo.processInfo.operatingSystemVersion
        let system="\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        guard system.compare(minimum,options:.numeric) != .orderedAscending else {throw Failure("新版需要 macOS "+minimum+" 或以上版本。")}
        try run("/usr/bin/lipo",[next.appendingPathComponent("Contents/MacOS/RailwayAtlas").path,"-verify_arch","arm64","x86_64"])
        try run("/usr/bin/codesign",["--verify","--deep","--strict","--all-architectures",next.path])
        var copied=false
        for name in localFiles {
            let relative="Contents/Resources/"+name
            let src=app.appendingPathComponent(relative)
            guard files.fileExists(atPath:src.path) else{continue}
            guard src.resolvingSymlinksInPath().path==src.path,try src.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true
            else {throw Failure("检测到链接或不支持的本地资料，未覆盖应用。")}
            try files.copyItem(at:src,to:next.appendingPathComponent(relative))
            copied=true
        }
        if copied {
            try run("/usr/bin/codesign",["--force","--sign","-",next.path])
            try run("/usr/bin/codesign",["--verify","--deep","--strict","--all-architectures",next.path])
        }
        guard renameatx_np(AT_FDCWD,app.path,AT_FDCWD,next.path,UInt32(RENAME_SWAP))==0 else {
            throw Failure("本机未能原子替换应用，仍保留原版本。")
        }
        exchanged=true
    }
}

@MainActor
final class DesktopUpdateState: ObservableObject {
    static let shared=DesktopUpdateState()
    static let autoKey="atlas.sync.application"
    @Published private(set) var available: DesktopUpdate.Manifest?
    @Published private(set) var busy=false
    @Published private(set) var notice=""
    @Published private(set) var installed=false
    private var scheduled:Task<Void,Never>?
    var version:String {
        let info=Bundle.main.infoDictionary ?? [:]
        let v=info["CFBundleShortVersionString"] as? String ?? "—"
        let build=info["CFBundleVersion"] as? String ?? "—"
        return v+"（"+build+"）"+(info["RailwayReleaseChannel"] as? String=="local-preview" ? " · 本机预览":"")
    }
    func schedule(online:Bool) {
        guard online,UserDefaults.standard.bool(forKey:Self.autoKey) else{scheduled?.cancel();return}
        if !busy && RailwayMapStore.due(Self.autoKey) {check(automatic:true)}
    }
    func check(automatic:Bool=false) {
        guard !busy,!installed else{return}
        busy=true;notice="正在检查 GitHub 最新稳定版…"
        if !CommandLine.arguments.contains("--ui-smoke"){RailwayMapStore.attempted(Self.autoKey)}
        let task=Task {
            defer{busy=false;scheduled=nil}
            do {
                let item=try await DesktopUpdate.check()
                try Task.checkCancellation()
                RailwayMapStore.completedSync(Self.autoKey)
                available=item
                if let item {
                    notice=String(format:"可更新到 %@ · %.1f MB，签名已验证。",item.id,Double(item.mac.bytes)/1e6)
                }else{notice="已核对签名，目前没有更高版本的稳定版。"}
            }catch{notice=Task.isCancelled ? "已暂停自动检查。" : "检查失败，当前应用可以继续使用。"+error.localizedDescription}
        }
        if automatic{scheduled=task}
    }
    func install(){
        guard !busy,let item=available,!installed else{return}
        busy=true;notice="正在下载并验证更新。请勿退出应用。"
        Task {
            defer{busy=false}
            do {
                try await DesktopUpdate.install(item)
                installed=true
                notice="新版已保存。退出应用后重新打开即可使用。"
                NSApp.terminate(nil)
            }catch{notice="未安装更新。"+error.localizedDescription}
        }
    }
}

struct DesktopUpdateControls: View {
    @ObservedObject private var updates=DesktopUpdateState.shared
    @AppStorage(DesktopUpdateState.autoKey) private var automatic=false
    @State private var confirm=false
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Image(systemName:"arrow.down.app").foregroundStyle(Color.railwayAccent).font(.title2)
                VStack(alignment:.leading,spacing:2) {
                    Text("铁道漫游 · Mac").atlasFont(.headline)
                    Text(updates.version).atlasFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if updates.busy{ProgressView().controlSize(.small)}
                if updates.installed {
                    Button("退出应用"){NSApp.terminate(nil)}
                }else{
                    Button("检查更新"){updates.check()}.disabled(updates.busy)
                        .accessibilityIdentifier("check-app-update")
                    if let item=updates.available {
                        Button("更新到 "+item.id){confirm=true}.buttonStyle(.borderedProminent).disabled(updates.busy)
                    }
                }
            }
            if !updates.notice.isEmpty{Text(updates.notice).atlasFont(.caption).textSelection(.enabled)}
            Toggle("在线时每天检查稳定版",isOn:$automatic).controlSize(.small)
            Text("确认后在线安装，保留旧版备份。退出重开生效。")
                .atlasFont(.caption).foregroundStyle(.secondary)
            HStack {
                Link("版本记录",destination:URL(string:"https://github.com/WonGary/railway-atlas/releases")!)
                Link("官方下载",destination:URL(string:"https://wongary.github.io/railway-atlas/release/")!)
            }.atlasFont(.caption)
        }
        .alert("更新并退出铁道漫游？",isPresented:$confirm) {
            Button("取消",role:.cancel){}
            Button("更新并退出"){updates.install()}
        }message:{Text("请先保存未完成的编辑。下次打开将使用新版本。")}
    }
}
#endif
