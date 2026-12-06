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
            Section(titleKey: "当前启动模式", value: project.selectedStartupMode?.displayName ?? AppLocalized("默认")),
            Section(titleKey: "启动命令", value: project.startCommand),
            Section(
                titleKey: "可选启动模式",
                value: project.availableStartupModes
                    .map { "\($0.displayName): \($0.startCommand)" }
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

struct ProjectCommandDetailsPopover: View {
    private enum Layout {
        static let width: CGFloat = 560
    }

    let project: Project
    var isSwitchDisabled = false
    var onSwitchMode: (String) -> Void
    private var details: ProjectCommandDetails { ProjectCommandDetails(project: project) }

    var body: some View {
        ScrollView {
            detailContent
        }
        .frame(width: Layout.width, height: 420)
    }

    private var detailContent: some View {
        VStack(alignment: .leading, spacing: AppConfig.UI.largeSpacing) {
            VStack(alignment: .leading, spacing: AppConfig.UI.smallSpacing) {
                Text(details.profileDisplayName)
                    .font(.system(size: AppConfig.UI.mediumFontSize + 2, weight: .semibold))

                Text("当前项目卡片展示的是项目自己的命令快照。")
                    .font(.system(size: AppConfig.UI.smallFontSize))
                    .foregroundStyle(.secondary)
            }

            ForEach(details.sections) { section in
                VStack(alignment: .leading, spacing: AppConfig.UI.smallSpacing) {
                    Text(section.title)
                        .font(.system(size: AppConfig.UI.smallFontSize, weight: .medium))
                        .foregroundStyle(.secondary)

                    if section.titleKey == "当前启动模式", project.type == .devServer, project.availableStartupModes.count > 1 {
                        StartupModePicker(modes: project.availableStartupModes, selectedModeID: project.selectedStartupModeID,
                                          isDisabled: isSwitchDisabled, onSelect: onSwitchMode)
                    } else if section.isConfigured {
                        Text(section.value)
                            .font(.system(size: AppConfig.UI.smallFontSize, design: .monospaced))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AppConfig.UI.mediumPadding)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("未配置")
                            .font(.system(size: AppConfig.UI.smallFontSize))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(AppConfig.UI.mediumPadding)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(AppConfig.UI.extraLargePadding)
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

#Preview {
    ProjectCommandDetailsPopover(
        project: Project(
            name: "frontend-app",
            path: "/tmp/frontend-app",
            type: .devServer,
            startCommand: "pnpm dev",
            buildCommand: "pnpm build",
            cleanCommand: "rm -rf dist .vite",
            installCommand: "pnpm install",
            stopCommand: "pkill -f vite",
            discardChangesCommand: "git restore . && git clean -fd",
            commandProfileName: "Vite + pnpm",
            installStrategy: .ifMissing
        ), onSwitchMode: { _ in }
    )
}
