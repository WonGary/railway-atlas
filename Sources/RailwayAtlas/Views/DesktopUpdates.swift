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
    static func check() async throws -> Manifest? {
        let request=URLRequest(url:URL(string:base+"latest/download/desktop-update.json")!,
                               cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:30)
        let (data,response)=try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200,data.count<=65536 else{throw Failure("未获取到正式更新清单。")}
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

struct DesktopUpdateControls: View {
    @State private var available: DesktopUpdate.Manifest?
    @State private var busy=false
    @State private var confirm=false
    @State private var notice=""
    @State private var installed=false
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("应用更新").atlasFont(.headline)
                if installed {
                    Button("退出，稍后重新打开") { NSApp.terminate(nil) }
                } else if let item=available {
                    Button("更新到 "+item.id) { confirm=true }.disabled(busy)
                } else {
                    Button("检查更新") {
                        busy=true; notice="正在核对最新稳定版…"
                        Task {
                            defer { busy=false }
                            do {
                                available=try await DesktopUpdate.check()
                                notice=available==nil ? "当前已是最新稳定版。" : "已验证更新签名。更新前请先保存编辑。"
                            } catch { notice=error.localizedDescription }
                        }
                    }.disabled(busy)
                }
                if busy {ProgressView().controlSize(.small)}
            }
            Text(notice.isEmpty ? "从 GitHub 下载经过验证的版本。更新后重新打开生效，保留本机资料。" : notice)
                .atlasFont(.caption).foregroundStyle(.secondary)
        }
        .alert("保存好编辑后，更新并退出铁道漫游？",isPresented:$confirm) {
            Button("取消",role:.cancel) {}
            Button("更新并退出") {
                guard let item=available else{return}
                busy=true;notice="正在下载并验证。请勿退出应用。"
                Task {
                    defer {busy=false}
                    do {
                        try await DesktopUpdate.install(item)
                        installed=true
                        NSApp.terminate(nil)
                        notice="已更新。退出并重新打开即可使用新版本，旧版保留在同目录的隐藏备份中。"
                    } catch {notice=error.localizedDescription}
                }
            }
        }
    }
}
#endif
