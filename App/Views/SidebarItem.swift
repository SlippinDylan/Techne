import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case devEnvironment = "开发服务与实例"
    case miniApp = "微信小程序构建"
    case adbDeploy = "安卓应用部署"

    static let primaryItems: [SidebarItem] = [.devEnvironment, .miniApp, .adbDeploy]

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .devEnvironment: return "macwindow"
        case .miniApp: return "bubble.left.and.text.bubble.right"
        case .adbDeploy: return "iphone.gen3"
        }
    }

    var title: String { AppLocalized(rawValue) }

    var subtitle: String {
        switch self {
        case .devEnvironment: return AppLocalized("统一管理开发服务和关联的浏览器实例")
        case .miniApp: return AppLocalized("管理微信小程序项目，快速切换分支并构建")
        case .adbDeploy: return AppLocalized("通过 ADB 快速部署 APK 到 Android 设备")
        }
    }
}
