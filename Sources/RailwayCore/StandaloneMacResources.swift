#if ATLAS_STANDALONE_MAC && os(macOS)
import Foundation

extension Bundle {
    static var module: Bundle { .main }
}

public enum StandaloneMacResources {
    public static let stationDirectory = (Bundle.main.resourceURL ?? Bundle.main.bundleURL)
        .appendingPathComponent("station-directory", isDirectory: true)
}
#endif
