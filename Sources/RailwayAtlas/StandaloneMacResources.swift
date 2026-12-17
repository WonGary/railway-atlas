#if ATLAS_STANDALONE_MAC && os(macOS)
import Foundation

extension Bundle {
    static var module: Bundle { .main }
}
#endif
