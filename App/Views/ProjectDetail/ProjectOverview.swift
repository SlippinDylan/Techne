import AppKit
import SwiftUI

struct ProjectOverview: View {
    let runtime: ProjectRuntimeSummary
    let workspaceRoot: String?
    let repository: ProjectRepositoryInfo?
    let repositoryError: String?
    let readingRepository: Bool
    let pathExists: Bool
    let instances: [ChromeInstance]
    let canDiscard: Bool
    let weChatInstalled: Bool
    let browserLaunchService: BrowserLaunchService
    let closeInstance: (ChromeInstance) -> Void
    let openTerminal: () -> Void
    let recheckPath: () -> Void
    let removeProject: () -> Void
    let discard: () -> Void
    let onError: (String) -> Void

    @State private var commandsExpanded = false
    @State private var showingAddressPopover = false
    @State private var showingNewInstancePopover = false

    private var project: Project { runtime.project }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !pathExists {
                    missingPathBanner
                }

                groupCard("detail.project") {
                    row(AppLocalized("完整路径")) {
                        Text(project.path)
                            .foregroundStyle(pathExists ? .primary : .secondary)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        copyButton(project.path)
                        Button("在访达中打开", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
                        }
                        .labelStyle(.iconOnly)
                        .help("在访达中打开")
                        .disabled(!pathExists)
                        Button("在终端打开", systemImage: "terminal", action: openTerminal)
                            .labelStyle(.iconOnly)
                            .help("在终端打开")
                            .disabled(!pathExists)
                    }
                    if pathExists, let root = workspaceRoot, root != project.path {
                        rowDivider
                        row(AppLocalized("工作区根目录")) { Text(root).textSelection(.enabled) }
                    }
                    rowDivider
                    row(AppLocalized("项目类型")) { Text(runtime.profile) }
                }

                groupCard("detail.runtime") {
                    row(AppLocalized("运行状态")) {
                        Circle().fill(runtime.running ? Color.green : .secondary).frame(width: 7, height: 7)
                        Text(runtime.status)
                    }
                    rowDivider
                    row(AppLocalized("PID")) { Text(runtime.pid.map { String($0) } ?? "–").textSelection(.enabled) }
                    rowDivider
                    row(AppLocalized("监听地址")) {
                        Button(runtime.address) {
                            if runtime.server != nil { showingAddressPopover.toggle() }
                        }
                        .disabled(runtime.server == nil || !pathExists)
                        .foregroundStyle(runtime.server == nil || !pathExists ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .popover(isPresented: $showingAddressPopover) {
                            if let port = runtime.server?.port {
                                ProjectBrowserPickerPopover(
                                    port: port,
                                    projectPath: project.path,
                                    service: browserLaunchService,
                                    onDismiss: { showingAddressPopover = false },
                                    onError: onError
                                )
                            }
                        }
                    }
                    rowDivider
                    if project.type == .devServer {
                        row(AppLocalized("浏览器实例")) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    if instances.isEmpty {
                                        Text("暂无运行中的实例")
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Button("新建实例", systemImage: "plus") {
                                        showingNewInstancePopover.toggle()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(runtime.server == nil || !pathExists)
                                    .popover(isPresented: $showingNewInstancePopover) {
                                        if let port = runtime.server?.port {
                                            ProjectBrowserPickerPopover(
                                                port: port,
                                                projectPath: project.path,
                                                service: browserLaunchService,
                                                onDismiss: { showingNewInstancePopover = false },
                                                onError: onError
                                            )
                                        }
                                    }
                                }
                                ForEach(instances) { instance in
                                    BrowserInstanceRow(instance: instance, onKill: { closeInstance(instance) }, compact: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        row(AppLocalized("微信工具")) { Text(AppLocalized(weChatInstalled ? "wechat.tools_detected" : "wechat.tools_missing")) }
                    }
                }

                if pathExists {
                    groupCard("detail.repository") { repositoryRows }
                }

                collapsibleCommandsCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .monospacedDigit()
    }

    private var missingPathBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("项目路径不存在")
                    .font(.callout.weight(.semibold))
                Text("该目录可能已被移动、重命名或删除，无法启动服务或读取变更。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("重新检查", action: recheckPath)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("移除项目", role: .destructive, action: removeProject)
                .buttonStyle(.bordered)
                .tint(.red)
                .foregroundStyle(.red)
                .controlSize(.small)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.25)))
    }

    @ViewBuilder private var repositoryRows: some View {
        if let repository {
            row(AppLocalized("当前分支")) {
                Text(project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch)
                    .textSelection(.enabled)
            }
            rowDivider
            row(AppLocalized("远程 origin")) {
                Text(repository.origin ?? AppLocalized("未配置"))
                    .foregroundStyle(repository.origin == nil ? .secondary : .primary)
                    .textSelection(.enabled)
            }
            rowDivider
            row(AppLocalized("工作目录")) {
                Text(runtime.workingTree)
                    .foregroundStyle(project.uncommittedFileCount > 0 ? Color.orange : .secondary)
                Spacer(minLength: 0)
                Button("detail.discard_project_changes", role: .destructive, action: discard)
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .foregroundStyle(canDiscard ? Color.red : Color.red.opacity(0.45))
                    .controlSize(.small)
                    .disabled(!canDiscard)
            }
        } else if let repositoryError {
            Text(repositoryError).textSelection(.enabled).padding(14)
        } else if readingRepository {
            ProgressView().controlSize(.small).padding(14)
        } else {
            Text("此项目不在 Git 仓库中").foregroundStyle(.secondary).padding(14)
        }
    }

    private var collapsibleCommandsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { commandsExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(AppLocalized("detail.commands"))
                        .font(.caption.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    if !commandsExpanded, let preview = commandPreview {
                        Text(verbatim: preview)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: commandsExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if commandsExpanded {
                surfaceCard { commandRows }
            }
        }
    }

    private var commandPreview: String? {
        guard project.runtimeKind != .weChatNative else { return nil }
        return project.startCommand.isEmpty ? nil : project.startCommand
    }

    @ViewBuilder private var commandRows: some View {
        if project.runtimeKind == .weChatNative {
            Text("使用微信开发者工具管理打开、关闭和文件监听，无需配置 Shell 命令。")
                .foregroundStyle(.secondary)
                .padding(14)
        } else {
            let sections = ProjectCommandDetails(project: project).sections
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 { rowDivider }
                if section.titleKey == "可选启动模式" {
                    ForEach(Array(project.availableStartupModes.enumerated()), id: \.element.id) { modeIndex, mode in
                        if modeIndex > 0 { rowDivider }
                        row(mode.displayTitle) { command(mode.startCommand) }
                    }
                } else {
                    row(section.title) { command(section.value) }
                }
            }
        }
    }

    @ViewBuilder
    private func command(_ text: String) -> some View {
        if text.isEmpty {
            Text("未配置").foregroundStyle(.secondary)
        } else {
            Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            Spacer(minLength: 0)
            copyButton(text)
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button("复制", systemImage: "doc.on.doc") { copyProjectText(text) }
            .labelStyle(.iconOnly).help("复制")
    }

    private func groupCard(_ key: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppLocalized(key))
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            surfaceCard(content: content)
        }
    }

    private func surfaceCard(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 14)
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(verbatim: title)
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .trailing)
            HStack(alignment: .firstTextBaseline, spacing: 8, content: value)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
