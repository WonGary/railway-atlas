import Foundation

// Compile together with Views/PostcardZip.swift. Inputs are public fixture PNGs.
@main
struct CheckPostcardZip {
    static func main() throws {
        let args = CommandLine.arguments
        let image = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        for count in [1, 15] {
            let entries = (1...count).map { (name: "铁路明信片-\($0).png", data: image) }
            let archive = URL(fileURLWithPath: args[2]).appendingPathComponent("\(count).zip")
            try PostcardZip.archive(entries).write(to: archive)
            let reader = Process()
            reader.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            reader.arguments = ["-tqq", archive.path]
            try reader.run()
            reader.waitUntilExit()
            guard reader.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
    }
}
