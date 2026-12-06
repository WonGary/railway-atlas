import Foundation
import Combine
import RailwayCore

/// This is a private, recoverable inbox. It is never part of a passport export or iCloud backup.
actor TicketCaptureDisk {
    struct Entry: Codable, Identifiable, Sendable {
        let id: UUID
        var journey: RailJourney?
        var warning: String?
        var qrMessage = ""
        var numberCheck = ""
        var readWarnings: [String] = []
        var isProcessed: Bool { journey != nil || warning != nil }
    }
    struct Manifest: Codable, Sendable { var id = UUID(); var rows: [Entry] = [] }
    private let folder: URL
    private let manifestURL: URL
    private var state: Manifest?
    init(folder: URL) { self.folder = folder; manifestURL = folder.appendingPathComponent("batch.json") }
    private func payload(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".jpg") }
    private func load() throws -> Manifest {
        if let state { return state }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder, attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        try url.setResourceValues(attrs)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: folder.path)
        #endif
        let m: Manifest
        do { m = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { m = Manifest() }
        let live = Set(m.rows.map { payload($0.id).lastPathComponent })
        // Interrupted staging/removal can leave an unreferenced app-owned image; never touch a live entry.
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
        where name.hasSuffix(".jpg") && UUID(uuidString: String(name.dropLast(4))) != nil && !live.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        state = m; return m
    }
    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
    private func replace(_ m: Manifest) throws { try write(JSONEncoder().encode(m), to: manifestURL); state = m }
    func snapshot() throws -> Manifest { try load() }
    func append(_ cropped: Data) throws -> Manifest {
        guard !cropped.isEmpty, cropped.count <= 20_000_000 else { throw DataError.invalid("票面照片为空或超过 20 MB") }
        var m = try load()
        let row = Entry(id: UUID())
        let image = payload(row.id)
        try write(cropped, to: image)
        m.rows.append(row)
        do { try replace(m) } catch { try? FileManager.default.removeItem(at: image); throw error }
        return m
    }
    func image(_ id: UUID) throws -> Data { try Data(contentsOf: payload(id)) }
    func finish(_ id: UUID, journey: RailJourney?, review: PaperScanReview?, error: String?) throws -> Manifest {
        var m = try load()
        guard let i = m.rows.firstIndex(where: { $0.id == id }), !m.rows[i].isProcessed else { return m }
        var ride = journey; ride?.id = id
        m.rows[i].journey = ride
        m.rows[i].warning = ride == nil ? (error ?? "未读出行程，可展开手填或重拍。") : nil
        // Never serialize the identity text, QR contents, or an OCR transcript.
        m.rows[i].readWarnings = review?.warnings ?? []
        m.rows[i].qrMessage = review?.qrMessage ?? ""
        m.rows[i].numberCheck = review?.numberCheck ?? ""
        try replace(m); return m
    }
    func remove(batchID: UUID, ids: Set<UUID>) throws -> Manifest {
        var m = try load()
        guard m.id == batchID else { return m }
        let removing = m.rows.filter { ids.contains($0.id) }
        m.rows.removeAll { ids.contains($0.id) }
        if m.rows.isEmpty { m = Manifest() }
        try replace(m)
        for row in removing { try? FileManager.default.removeItem(at: payload(row.id)) }
        return m
    }
    func edit(_ r: RailJourney, batchID: UUID) throws {
        var m = try load()
        guard m.id == batchID, let i = m.rows.firstIndex(where: { $0.id == r.id }), m.rows[i].isProcessed else { return }
        m.rows[i].journey = r; try replace(m)
    }
}

@MainActor final class TicketCaptureInbox: ObservableObject {
    @Published private(set) var rows: [TicketCaptureDisk.Entry] = []
    @Published private(set) var loaded = false
    @Published var issue: String?
    private(set) var batchID = UUID()
    private let disk: TicketCaptureDisk
    private var worker: Task<Void,Never>?
    private var loading = false
    private var liveReviews: [UUID:PaperScanReview] = [:]
    static let shared = TicketCaptureInbox(folder: URL.applicationSupportDirectory
        .appendingPathComponent("RailwayAtlas/TicketScanInbox-v1", isDirectory: true))
    init(folder: URL) { disk = TicketCaptureDisk(folder: folder) }
    var processed: Int { rows.filter(\.isProcessed).count }
    private func refresh() async throws {
        let m = try await disk.snapshot()
        batchID = m.id; rows = m.rows
    }
    func restore() async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        do { try await refresh(); loaded = true; issue = nil; startWorker() }
        catch { issue = "暂存箱还没打开：\(error.localizedDescription)" }
    }
    func stage(_ data: Data, guide: CGRect) async throws {
        guard loaded else { throw DataError.invalid("暂存箱还没打开") }
        let cropped = try await Task.detached(priority: .userInitiated) {
            try autoreleasepool { try TicketPhotoCrop.stage(data, guide: guide) }
        }.value
        _ = try await disk.append(cropped)
        try await refresh(); startWorker()
    }
    private func startWorker() {
        guard worker == nil, rows.contains(where: { !$0.isProcessed }) else { return }
        worker = Task {
            defer { worker = nil }
            do {
                while let row = try await disk.snapshot().rows.first(where: { !$0.isProcessed }) {
                    var ride: RailJourney?, review: PaperScanReview?, message: String?
                    do {
                        let image = try await disk.image(row.id)
                        (ride, review) = try await Task.detached(priority: .utility) {
                            try autoreleasepool { try PaperTicketScan.readFramed(image) }
                        }.value
                    } catch { message = "未能识别这张票，可手填或重拍。" }
                    let m = try await disk.finish(row.id, journey: ride, review: review, error: message)
                    if m.rows.contains(where: { $0.id == row.id }), let review { liveReviews[row.id] = review }
                    try await refresh()
                }
            } catch { issue = "识别暂时中断，已拍的票仍在暂存箱：\(error.localizedDescription)" }
        }
    }
    func review(_ row: TicketCaptureDisk.Entry) -> PaperScanReview {
        var result = liveReviews[row.id] ?? .init(identity: "", warnings: row.readWarnings, qrMessage: row.qrMessage, numberCheck: row.numberCheck)
        if let warning = row.warning { result.warnings.insert(warning, at: 0) }
        return result
    }
    func forgetIdentityLines() { liveReviews.removeAll() }
    func image(_ id: UUID) async throws -> Data { try await disk.image(id) }
    private var editTail: Task<Void,Never>?
    func edit(_ r: RailJourney, batch: UUID) {
        let previous = editTail
        editTail = Task {
            await previous?.value
            do { try await disk.edit(r, batchID: batch); try await refresh() }
            catch { issue = "草稿修改未写入：\(error.localizedDescription)" }
        }
    }
    func remove(batch: UUID, ids: Set<UUID>) async {
        do {
            _ = try await disk.remove(batchID: batch, ids: ids)
            for id in ids { liveReviews.removeValue(forKey: id) }
            try await refresh()
        } catch { issue = "未能清理暂存箱：\(error.localizedDescription)" }
    }
}
