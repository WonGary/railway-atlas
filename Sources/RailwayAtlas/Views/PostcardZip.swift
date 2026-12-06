import Foundation

/// Store PNGs as they arrive. Only the central directory stays in memory.
actor PostcardZip {
    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
        return value
    }
    private let handle: FileHandle
    private let url: URL
    private var used = Set<String>()
    private var central = Data()
    private var offset: UInt32 = 0
    private var finished = false

    init(at url: URL) throws {
        self.url = url
        try Data().write(to: url, options: .withoutOverwriting)
        do { handle = try FileHandle(forWritingTo: url) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
    }

    func append(stem: String, png: Data) throws {
        try Task.checkCancellation()
        guard !finished else { throw CocoaError(.fileWriteUnknown) }
        var candidate = stem, copy = 1
        while used.contains(candidate) { copy += 1; candidate = "\(stem)-\(copy)" }
        let name = Data((candidate + ".png").utf8)
        guard name.count <= Int(UInt16.max), used.count < Int(UInt16.max),
              let size = UInt32(exactly: png.count),
              let end = UInt32(exactly: UInt64(offset) + 30 + UInt64(name.count) + UInt64(png.count))
        else { throw CocoaError(.fileWriteOutOfSpace) }
        let table = Self.crcTable
        let crc = png.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) } ^ UInt32.max
        var local = Data()
        local.le32(0x04034b50); local.le16(20); local.le16(0x0800)
        local.le16(0); local.le16(0); local.le16(0x21)
        local.le32(crc); local.le32(size); local.le32(size)
        local.le16(UInt16(name.count)); local.le16(0); local.append(name)
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: png)
        central.le32(0x02014b50); central.le16(20)
        central.append(local[4..<28])
        central.le16(0); central.le16(0); central.le16(0); central.le16(0)
        central.le32(0); central.le32(offset); central.append(name)
        used.insert(candidate)
        offset = end
    }

    func finish() throws {
        try Task.checkCancellation()
        guard !finished, !used.isEmpty,
              UInt64(offset) + UInt64(central.count) + 22 <= UInt32.max else { throw CocoaError(.fileWriteUnknown) }
        var end = Data()
        end.le32(0x06054b50); end.le16(0); end.le16(0)
        end.le16(UInt16(used.count)); end.le16(UInt16(used.count))
        end.le32(UInt32(central.count)); end.le32(offset); end.le16(0)
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: end)
        try handle.close()
        finished = true
    }

    deinit {
        if !finished {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private extension Data {
    mutating func le16(_ value: UInt16) {
        append(UInt8(value & 255)); append(UInt8(value >> 8))
    }
    mutating func le32(_ value: UInt32) {
        le16(UInt16(truncatingIfNeeded: value)); le16(UInt16(value >> 16))
    }
}
