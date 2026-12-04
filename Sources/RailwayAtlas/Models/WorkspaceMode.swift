import Foundation

/// 主窗口在“地图”和“漫游”之间切换。菜单、漫游入口和校验都写同一个偏好键。
enum AtlasWorkspaceMode {
    static let key = "railway-atlas-workspace-mode"
    static let map = "map"
    static let experiences = "experiences"

    enum Mode: String { case map, experiences }

    static func show(_ mode: Mode) {
        UserDefaults.standard.set(mode.rawValue, forKey: key)
    }
}
