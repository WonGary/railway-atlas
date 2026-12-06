import Foundation

// Compile together with Views/PostcardZip.swift. Inputs are public fixture PNGs.
@main
struct CheckPostcardZip {
    static func main() async throws {
        let args = CommandLine.arguments
        let image = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        for count in [1, 15, 206] {
            let archive = URL(fileURLWithPath: args[2]).appendingPathComponent("\(count).zip")
            let writer = try PostcardZip(at: archive)
            for _ in 1...count { try await writer.append(stem: "铁路明信片", png: image) }
            try await writer.finish()
            let reader = Process()
            reader.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            reader.arguments = ["-tqq", archive.path]
            try reader.run()
            reader.waitUntilExit()
            guard reader.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
    }
}
