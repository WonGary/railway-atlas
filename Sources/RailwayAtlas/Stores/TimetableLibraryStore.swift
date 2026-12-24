import Foundation
import CryptoKit
import RailwayCore
import SwiftUI

struct TimetableLibraryArchive: Codable, Sendable {
    var version: Int
    var provider: String
    var edition: String
    var timetables: [RailTimetable]
    static let limit = 80_000_000
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= limit else { throw DataError.invalid("离线库超过 80 MB") }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.version == 1, !result.provider.isEmpty, result.provider.count <= 200,
              !result.edition.isEmpty, result.edition.count <= 100,
              (1...100_000).contains(result.timetables.count),
              Set(result.timetables.map(\.id)).count == result.timetables.count else {
            throw DataError.invalid("离线库的版本、来源或车次标识无效")
        }
        try result.timetables.forEach { try $0.validate() }
        return result
    }
}

@MainActor
final class TimetableLibraryStore: ObservableObject {
    @Published private(set) var archive: TimetableLibraryArchive?
    @Published private(set) var lulu: LuluTimetableSnapshot?
    @Published var updateURL = ""
    @Published var message: String?
    @Published private(set) var busy = false
    private let directory: URL
    private var readOnly = false
    private var luluReadOnly = false
    let archived: LuluEditionIndex
    let crtransfer: CRTransferLibrary
    init(directory: URL) {
        self.directory = directory
        crtransfer = CRTransferLibrary(folder: directory.appendingPathComponent("CRTransfer"))
        archived = LuluEditionIndex(folder: directory.appendingPathComponent("LuluEditions"))
        let file = directory.appendingPathComponent("library.json")
        do {
            if FileManager.default.fileExists(atPath: file.path) { archive = try Self.read(file) }
        } catch {readOnly=true;message="普通时刻库损坏，原文件已保留："+error.localizedDescription}
        do {
            let luluFile = directory.appendingPathComponent("lulutong.json")
            if FileManager.default.fileExists(atPath: luluFile.path) {
                guard (try luluFile.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 80_000_000 else {
                    throw DataError.invalid("路路通缓存超限")
                }
                lulu = try LuluTimetableSnapshot.read(Data(contentsOf: luluFile))
            }
            if let data = try? Data(contentsOf: directory.appendingPathComponent("source.json")),
               let value = try? JSONDecoder().decode(String.self, from: data) { updateURL = value }
        } catch { luluReadOnly=true;message="路路通缓存损坏，原文件已保留："+error.localizedDescription }
    }
    func synchronizeLulu(automatic:Bool=false) async {
        guard !busy else { return }
        busy = true; message = "正在读取路路通官网公开包并校验全库…"
        defer { busy = false }
        do {
            guard !luluReadOnly else { throw DataError.invalid("路路通原库只读，请先检查损坏文件") }
            try Task.checkCancellation()
            guard let next=try await LuluTimetableClient.download(ifChangedSince:automatic ? lulu?.packageETag:nil) else {
                RailwayMapStore.completedSync(RailwayMapStore.luluAutoKey)
                message="路路通已是当前版本";return
            }
            try Task.checkCancellation()
            if automatic {
                guard UserDefaults.standard.bool(forKey:RailwayMapStore.luluAutoKey) else{throw CancellationError()}
                if let prior=lulu, next.edition<prior.edition || next.services.count*10<prior.services.count*9 {
                    throw DataError.invalid("版本较旧或数据量异常，请手动检查")
                }
            }
            try saveLulu(next)
            RailwayMapStore.completedSync(RailwayMapStore.luluAutoKey)
        } catch { message = "路路通同步失败，原库保留：\(error.localizedDescription)" }
    }
    private func saveLulu(_ next: LuluTimetableSnapshot) throws {
        guard !luluReadOnly else { throw DataError.invalid("路路通原库只读，请先检查损坏文件") }
        let data = try JSONEncoder().encode(next)
        _ = try LuluTimetableSnapshot.read(data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("lulutong.json")
        func preserve(_ value:LuluTimetableSnapshot,_ bytes:Data)throws {
            // Changing retrieval time or JSON key order is not a new timetable edition.
            var content=value;content.retrievedOn=content.edition;content.packageETag=""
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
            let sha=SHA256.hash(data:try encoder.encode(content)).map{String(format:"%02x",$0)}.joined()
            let archive=directory.appendingPathComponent("LuluEditions",isDirectory:true)
            try FileManager.default.createDirectory(at:archive,withIntermediateDirectories:true)
            let target=archive.appendingPathComponent("\(value.edition)-\(sha).json")
            if !FileManager.default.fileExists(atPath:target.path) {try bytes.write(to:target,options:.withoutOverwriting)}
        }
        if FileManager.default.fileExists(atPath: file.path) {
            let old=try Data(contentsOf:file)
            try preserve(try LuluTimetableSnapshot.read(old),old)
            try old.write(to: directory.appendingPathComponent("lulutong.previous.json"), options: .atomic)
        }
        try preserve(next,data)
        try data.write(to: file, options: .atomic); lulu = next
        message = "路路通 \(next.edition)：\(next.services.count) 条车次，\(next.routing?.routes.count ?? 0) 条径路，已保存到本机。"
    }
    nonisolated private static func read(_ file: URL) throws -> TimetableLibraryArchive {
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= TimetableLibraryArchive.limit else {
            throw DataError.invalid("离线库超过 80 MB")
        }
        return try TimetableLibraryArchive.decode(Data(contentsOf: file))
    }
    func importFile(_ url: URL) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try await Task.detached {
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= TimetableLibraryArchive.limit else {
                    throw DataError.invalid("离线库超过 80 MB")
                }
                return try Data(contentsOf: url)
            }.value
            if let e = try await crtransfer.install(data) { message = "已保存 CRTransfer \(e.day) 版。可在「按日期查车次」中离线核对。" }
            else if let next = try? LuluTimetableSnapshot.read(data) {
                try saveLulu(next)
                UserDefaults.standard.set(false,forKey:RailwayMapStore.luluAutoKey)
            }
            else { try save(TimetableLibraryArchive.decode(data)) }
        } catch { message = "未导入，原库保留：\(error.localizedDescription)" }
    }
    func synchronize() async {
        guard !busy else { return }
        guard let url = URL(string: updateURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
            message = "此入口需要 HTTPS JSON 离线库地址；路路通请使用上方的专用同步按钮。"
            return
        }
        busy = true; defer { busy = false }
        do {
            guard !readOnly else { throw DataError.invalid("原库只读，请先检查损坏文件") }
            let data = try await Task.detached {
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 25; config.timeoutIntervalForResource = 120
                let session = URLSession(configuration: config)
                defer { session.invalidateAndCancel() }
                let (bytes, response) = try await session.bytes(from: url)
                defer { bytes.task.cancel() }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.url?.scheme == "https", response.expectedContentLength <= TimetableLibraryArchive.limit else {
                    throw DataError.invalid("下载响应无效")
                }
                var data = Data()
                for try await byte in bytes {
                    data.append(byte)
                    guard data.count <= TimetableLibraryArchive.limit else { throw DataError.invalid("下载超限") }
                }
                return data
            }.value
            if let e = try await crtransfer.install(data, from: url) {
                message = "已保存 CRTransfer \(e.day) 版。可在「按日期查车次」中离线核对。"
            } else { try save(TimetableLibraryArchive.decode(data)) }
            try JSONEncoder().encode(url.absoluteString).write(to: directory.appendingPathComponent("source.json"), options: .atomic)
        } catch { message = "同步失败，原库保留：\(error.localizedDescription)" }
    }
    private func save(_ next: TimetableLibraryArchive) throws {
        guard !readOnly else { throw DataError.invalid("原库只读，请先检查损坏文件") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("library.json")
        if FileManager.default.fileExists(atPath: file.path) {
            try Data(contentsOf: file).write(to: directory.appendingPathComponent("library.previous.json"), options: .atomic)
        }
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        archive = next
        message = "已载入 \(next.timetables.count) 个日期车次 · \(next.provider) · \(next.edition)"
    }
}
