import AppKit
import SwiftUI

struct ProjectDetailToolbar: ToolbarContent {
    let runtime: ProjectRuntimeSummary
    let workspaceRoot: String?
    let repository: ProjectRepositoryInfo?
    let busy: Bool
    let pathExists: Bool
    let instances: [ChromeInstance]
    let weChatInstalled: Bool
    let browserLaunchService: BrowserLaunchService
    let switchMode: (String) -> Void
    let switchBranch: (String) -> Void
    let closeInstance: (ChromeInstance) -> Void
    let start: () -> Void
    let stop: () -> Void
    let restart: () -> Void
    let resetWatcher: () -> Void
    let remove: () -> Void
    let openTerminal: () -> Void
    let onError: (String) -> Void

    @State private var showingBrowserPopover = false
    @State private var showingCommands = false
    @State private var pathCopiedFeedback: UUID?
    @State private var originCopyFeedback: UUID?

    private var project: Project { runtime.project }
    private var running: Bool { runtime.running }
    private var statusText: String { runtime.status }

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(running ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 8, height: 8)
                        .help(statusText)
                    Text(project.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 6) {
                    ClickablePathLabel(path: project.path, pathExists: pathExists)
                    HoverIconButton(
                        titleKey: pathCopiedFeedback == nil ? "复制" : "已复制",
                        systemImage: pathCopiedFeedback == nil ? "doc.on.doc" : "checkmark",
                        font: .caption2
                    ) {
                        if copyProjectText(project.path) { pathCopiedFeedback = UUID() }
                    }
                    .task(id: pathCopiedFeedback) {
                        guard pathCopiedFeedback != nil else { return }
                        do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                        pathCopiedFeedback = nil
                    }
                    HoverIconButton(
                        titleKey: "在终端打开",
                        systemImage: "terminal",
                        font: .caption2,
                        disabled: !pathExists,
                        action: openTerminal
                    )
                    if pathExists, let origin = repository?.origin {
                        HoverIconButton(
                            titleKey: originCopyFeedback == nil ? "复制远程地址" : "已复制",
                            systemImage: originCopyFeedback == nil ? "link" : "checkmark",
                            font: .caption2
                        ) {
                            if copyProjectText(origin) { originCopyFeedback = UUID() }
                        }
                        .help(originCopyFeedback == nil ? origin : AppLocalized("已复制"))
                        .task(id: originCopyFeedback) {
                            guard originCopyFeedback != nil else { return }
                            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                            originCopyFeedback = nil
                        }
                    }
                    HoverIconButton(
                        titleKey: "detail.commands",
                        systemImage: "slider.horizontal.3",
                        font: .caption2
                    ) {
                        showingCommands.toggle()
                    }
                    .help(runtime.profile)
                    .popover(isPresented: $showingCommands, arrowEdge: .bottom) {
                        ProjectCommandsPopover(
                            project: project,
                            workspaceRoot: workspaceRoot,
                            profileDisplayName: runtime.profile
                        )
                    }
                }
            }
            .padding(.leading, 10)
            .frame(maxWidth: 320, alignment: .leading)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        if ProjectRuntimeTelemetryView.hasContent(
            runtime: runtime,
            pathExists: pathExists,
            instances: instances,
            weChatInstalled: weChatInstalled
        ) {
            ToolbarItem(placement: .primaryAction) {
                ProjectRuntimeTelemetryView(
                    runtime: runtime,
                    pathExists: pathExists,
                    instances: instances,
                    weChatInstalled: weChatInstalled,
                    browserLaunchService: browserLaunchService,
                    closeInstance: closeInstance,
                    onError: onError
                )
            }
            .sharedBackgroundVisibility(.hidden)
        }

        if !pathExists {
            ToolbarItem(placement: .primaryAction) {
                Label("路径不存在", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 4)
            }
        } else {
            if let repository {
                ToolbarItem(placement: .primaryAction) {
                    ProjectBranchToolbarButton(
                        project: project,
                        repository: repository,
                        busy: busy,
                        switchBranch: switchBranch
                    )
                }
            }

            if repository != nil && project.availableStartupModes.count > 1 {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            if project.availableStartupModes.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    StartupModePicker(
                        modes: project.availableStartupModes,
                        selectedModeID: project.selectedStartupModeID,
                        isDisabled: busy,
                        onSelect: switchMode
                    )
                }
            }
        }

        if !pathExists || repository != nil || project.availableStartupModes.count > 1 {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else if running {
                action("停止", "stop.fill", stop)
                action("重新启动", "arrow.clockwise", restart).disabled(!pathExists)
                if project.type == .devServer, let serverPort = runtime.server?.port {
                    Button("在浏览器打开", systemImage: "globe") {
                        showingBrowserPopover.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .help("在浏览器打开")
                    .popover(isPresented: $showingBrowserPopover, arrowEdge: .bottom) {
                        ProjectBrowserPickerPopover(
                            target: .project(port: serverPort, projectPath: project.path),
                            service: browserLaunchService,
                            onDismiss: { showingBrowserPopover = false },
                            onError: onError
                        )
                    }
                } else if project.type == .miniApp {
                    action("重置微信监听", "arrow.trianglehead.2.clockwise", resetWatcher).disabled(!pathExists)
                }
            } else {
                action("启动", "play.fill", start).disabled(!pathExists)
                if project.type == .miniApp {
                    action("重置微信监听", "arrow.trianglehead.2.clockwise", resetWatcher).disabled(!pathExists)
                }
            }
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button(role: .destructive, action: remove) {
                Image(systemName: "trash")
                    .foregroundStyle(busy ? Color.red.opacity(0.4) : Color.red)
            }
            .accessibilityLabel(Text("移除项目"))
            .help("移除项目")
            .disabled(busy)
        }
    }

    private func action(_ key: String, _ icon: String, _ perform: @escaping () -> Void) -> some View {
        Button(AppLocalized(key), systemImage: icon, action: perform)
            .labelStyle(.iconOnly)
            .help(AppLocalized(key))
    }
}
