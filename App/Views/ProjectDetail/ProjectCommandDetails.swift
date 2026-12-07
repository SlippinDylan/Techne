import SwiftUI

struct ProjectCommandDetails: Equatable {
    struct Section: Identifiable, Equatable {
        let titleKey: String
        var title: String { AppLocalized(titleKey) }
        let value: String

        var id: String { titleKey }
        var isConfigured: Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    let profileDisplayName: String
    let sections: [Section]

    static func profileName(for project: Project) -> String {
        let name = project.commandProfileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? AppLocalized("自定义命令") : name
    }

    init(project: Project) {
        profileDisplayName = Self.profileName(for: project)
        sections = [
            Section(titleKey: "当前启动模式", value: project.selectedStartupMode?.displayTitle ?? AppLocalized("默认")),
            Section(titleKey: "启动命令", value: project.startCommand),
            Section(
                titleKey: "可选启动模式",
                value: project.availableStartupModes
                    .map { "\($0.displayTitle): \($0.startCommand)" }
                    .joined(separator: "\n")
            ),
            Section(titleKey: "安装依赖命令", value: project.installCommand),
            Section(titleKey: "构建命令", value: project.buildCommand),
            Section(titleKey: "清理命令", value: project.cleanCommand),
            Section(titleKey: "停止命令", value: project.stopCommand),
            Section(titleKey: "丢弃更改命令", value: project.discardChangesCommand),
            Section(titleKey: "安装策略", value: project.installStrategy.displayName)
        ]
    }
}

private extension InstallStrategy {
    var displayName: String {
        switch self {
        case .never:
            return AppLocalized("从不安装")
        case .ifMissing:
            return AppLocalized("缺失时安装")
        case .always:
            return AppLocalized("总是安装")
        }
    }
}
