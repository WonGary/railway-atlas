import Foundation

/// 本机明信片合集的打包：不压缩的 ZIP（store），避免引入第三方依赖。
enum PostcardZip {
    static func archive(_ files: [(name: String, data: Data)]) -> Data {
        let table = crcTable()
        func checksum(_ data: Data) -> UInt32 {
            var value: UInt32 = 0xFFFFFFFF
            for byte in data { value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8) }
            return value ^ 0xFFFFFFFF
        }
        var output = Data(), central = Data()
        var offset: UInt32 = 0
        for file in files {
            let name = Data(file.name.utf8), crc = checksum(file.data), size = UInt32(file.data.count)
            let start = offset
            output.append(contentsOf: [0x50, 0x4b, 0x03, 0x04])
            output.le16(20); output.le16(0x0800); output.le16(0); output.le16(0); output.le16(0x21)
            output.le32(crc); output.le32(size); output.le32(size)
            output.le16(UInt16(name.count)); output.le16(0)
            output.append(name); output.append(file.data)
            central.append(contentsOf: [0x50, 0x4b, 0x01, 0x02])
            central.le16(20); central.le16(20); central.le16(0x0800); central.le16(0)
            central.le16(0); central.le16(0x21)
            central.le32(crc); central.le32(size); central.le32(size)
            central.le16(UInt16(name.count)); central.le16(0); central.le16(0); central.le16(0); central.le16(0)
            central.le32(0); central.le32(start)
            central.append(name)
            offset = start + 30 + UInt32(name.count) + size
        }
        let centralStart = UInt32(output.count)
        output.append(central)
        output.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        output.le16(0); output.le16(0); output.le16(UInt16(files.count)); output.le16(UInt16(files.count))
        output.le32(UInt32(central.count)); output.le32(centralStart); output.le16(0)
        return output
    }

    private static func crcTable() -> [UInt32] {
        (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
            return value
        }
    }
}

private extension Data {
    mutating func le16(_ value: UInt16) {
        append(UInt8(value & 0xff)); append(UInt8(value >> 8))
    }
    mutating func le32(_ value: UInt32) {
        append(UInt8(value & 0xff)); append(UInt8((value >> 8) & 0xff))
        append(UInt8((value >> 16) & 0xff)); append(UInt8((value >> 24) & 0xff))
    }
}
