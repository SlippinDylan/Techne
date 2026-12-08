import SwiftUI

struct ProjectCommandsPopover: View {
    let project: Project
    let workspaceRoot: String?
    let profileDisplayName: String

    @State private var copiedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(AppLocalized("detail.commands"), systemImage: "terminal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(profileDisplayName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)

            if let workspaceRoot, workspaceRoot != project.path {
                commandItem(id: "workspace-root", title: AppLocalized("工作区根目录"), value: workspaceRoot)
                Divider()
            }

            if project.runtimeKind == .weChatNative {
                Text("使用微信开发者工具管理打开、关闭和文件监听，无需配置 Shell 命令。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(6)
            } else {
                let details = ProjectCommandDetails(project: project)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(details.sections) { section in
                            if section.titleKey == "可选启动模式" {
                                if !project.availableStartupModes.isEmpty {
                                    ForEach(project.availableStartupModes) { mode in
                                        commandItem(id: "mode-\(mode.id)", title: mode.displayTitle, value: mode.startCommand)
                                    }
                                }
                            } else {
                                commandItem(id: section.id, title: section.title, value: section.value)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxHeight: 300)
            }
        }
        .padding(12)
        .frame(width: 390, alignment: .leading)
        .presentationBackground(.thickMaterial)
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            copiedID = nil
        }
    }

    private func commandItem(id: String, title: String, value: String) -> some View {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !trimmed.isEmpty {
                    HoverIconButton(
                        titleKey: copiedID == id ? "已复制" : "复制",
                        systemImage: copiedID == id ? "checkmark" : "doc.on.doc",
                        font: .caption2
                    ) {
                        if copyProjectText(trimmed) { copiedID = id }
                    }
                }
            }
            if trimmed.isEmpty {
                Text("未配置")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Text(verbatim: trimmed)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
