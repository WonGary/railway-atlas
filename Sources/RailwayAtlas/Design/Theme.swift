import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Color {
    #if os(macOS)
    static let railwayAccent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            NSColor(srgbRed: 0.38, green: 0.86, blue: 0.78, alpha: 1)
        } else {
            NSColor(srgbRed: 0.015, green: 0.40, blue: 0.37, alpha: 1)
        }
    })
    #else
    static let railwayAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.86, blue: 0.78, alpha: 1)
            : UIColor(red: 0.015, green: 0.40, blue: 0.37, alpha: 1)
    })
    #endif
    static let railwayCanvas = Color(red: 0.955, green: 0.957, blue: 0.95)
}
