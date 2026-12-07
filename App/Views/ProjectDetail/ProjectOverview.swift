import AppKit
import SwiftUI

struct ProjectOverview: View {
    let runtime: ProjectRuntimeSummary
    let workspaceRoot: String?
    let repository: ProjectRepositoryInfo?
    let repositoryError: String?
    let readingRepository: Bool
    let instances: [ChromeInstance]
    let canDiscard: Bool
    let weChatInstalled: Bool
    let launchBrowser: () -> Void
    let closeInstance: (ChromeInstance) -> Void
    let showDiff: () -> Void
    let discard: () -> Void

    private var project: Project { runtime.project }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("detail.project") {
                    row(AppLocalized("完整路径")) {
                        Text(project.path).textSelection(.enabled)
                        copyButton(project.path)
                        Button("在访达中打开", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
                        }
                        .labelStyle(.iconOnly).help("在访达中打开")
                    }
                    if let root = workspaceRoot, root != project.path {
                        row(AppLocalized("工作区根目录")) { Text(root).textSelection(.enabled) }
                    }
                    row(AppLocalized("项目类型")) { Text(runtime.profile) }
                    if project.uncommittedFileCount > 0 {
                        row(AppLocalized("工作目录")) { ProjectWorkspaceWarning(fileCount: project.uncommittedFileCount) }
                    }
                }
                section("detail.runtime") {
                    row(AppLocalized("运行状态")) { Text(runtime.status) }
                    row(AppLocalized("PID")) { Text(runtime.pid.map { String($0) } ?? "–").textSelection(.enabled) }
                    row(AppLocalized("监听地址")) { Button(runtime.address, action: launchBrowser).disabled(runtime.server == nil) }
                    if project.type == .devServer {
                        row(AppLocalized("浏览器实例")) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(instances) { instance in
                                    BrowserInstanceRow(instance: instance) { closeInstance(instance) }
                                }
                                Button("新建实例", systemImage: "plus", action: launchBrowser)
                                    .disabled(runtime.server == nil)
                            }
                        }
                    } else {
                        row(AppLocalized("微信工具")) { Text(AppLocalized(weChatInstalled ? "wechat.tools_detected" : "wechat.tools_missing")) }
                    }
                }
                section("detail.repository") { repositoryRows }
                section("detail.commands") { commandRows }
            }
            .padding(.horizontal, 30).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .monospacedDigit()
    }

    @ViewBuilder private var repositoryRows: some View {
        if let repository {
            row(AppLocalized("当前分支")) {
                Text(project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch)
                    .textSelection(.enabled)
            }
            row(AppLocalized("远程 origin")) { Text(repository.origin ?? AppLocalized("未配置")).textSelection(.enabled) }
            row(AppLocalized("工作目录")) {
                Text(runtime.workingTree)
                Spacer()
                Button("查看对比", action: showDiff)
                Button("detail.discard_project_changes", role: .destructive, action: discard).disabled(!canDiscard)
            }
        } else if let repositoryError {
            Text(repositoryError).textSelection(.enabled)
        } else if readingRepository {
            ProgressView().controlSize(.small)
        } else {
            Text("此项目不在 Git 仓库中").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var commandRows: some View {
        if project.runtimeKind == .weChatNative {
            Text("使用微信开发者工具管理打开、关闭和文件监听，无需配置 Shell 命令。")
                .foregroundStyle(.secondary)
        } else {
            ForEach(ProjectCommandDetails(project: project).sections) { section in
                if section.titleKey == "可选启动模式" {
                    ForEach(project.availableStartupModes) { mode in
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

    private func section(_ key: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AppLocalized(key)).font(.caption.weight(.semibold)).tracking(1)
                .foregroundStyle(.secondary).padding(.bottom, 8)
            Divider()
            rows()
        }
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: title).foregroundStyle(.secondary)
                    .frame(width: 138, alignment: .trailing)
                HStack(alignment: .firstTextBaseline, spacing: 8, content: value)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            Divider()
        }
    }
}
