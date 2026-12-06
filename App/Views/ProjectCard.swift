//
//  ProjectCard.swift
//  Techne
//
//  统一的项目卡片
//  支持开发服务和小程序两种类型
//

import SwiftUI

/// 统一的项目卡片
/// 根据 project.type 显示不同内容
struct ProjectCard: View {
    let project: Project
    let relatedServer: DevServer?
    let relatedInstances: [ChromeInstance]
    let onRemove: () -> Void
    let onSwitchBranch: (String) -> Void
    let onDiscardChanges: () -> Void
    let onStartServer: () -> Void
    let onStopServer: () -> Void
    let onRestartServer: () -> Void
    let onResetMiniAppFileWatching: () -> Void
    let onSwitchStartupMode: (String) -> Void
    let onRefresh: () -> Void
    let onBrowser: (BrowserLaunchMode) -> Void
    let onError: (String) -> Void
    @Binding var isProjectTerminalExpanded: Bool
    let onKillInstance: (ChromeInstance) -> Void

    @Environment(ProjectService.self) var projectService
    @State private var branchPickerViewModel: BranchPickerViewModel
    @State private var showingBranchPicker = false
    @State private var showingDiscardAlert = false
    @State private var showingCommandDetails = false
    @State private var isDiscardHovered = false

    init(
        project: Project,
        relatedServer: DevServer?,
        relatedInstances: [ChromeInstance],
        onRemove: @escaping () -> Void,
        onSwitchBranch: @escaping (String) -> Void,
        onDiscardChanges: @escaping () -> Void,
        onStartServer: @escaping () -> Void,
        onStopServer: @escaping () -> Void,
        onRestartServer: @escaping () -> Void,
        onResetMiniAppFileWatching: @escaping () -> Void,
        onSwitchStartupMode: @escaping (String) -> Void,
        onRefresh: @escaping () -> Void,
        isProjectTerminalExpanded: Binding<Bool>,
        onBrowser: @escaping (BrowserLaunchMode) -> Void,
        onError: @escaping (String) -> Void,
        onKillInstance: @escaping (ChromeInstance) -> Void
    ) {
        self.project = project
        self.relatedServer = relatedServer
        self.relatedInstances = relatedInstances
        self.onRemove = onRemove
        self.onSwitchBranch = onSwitchBranch
        self.onDiscardChanges = onDiscardChanges
        self.onStartServer = onStartServer
        self.onStopServer = onStopServer
        self.onRestartServer = onRestartServer
        self.onResetMiniAppFileWatching = onResetMiniAppFileWatching
        self.onSwitchStartupMode = onSwitchStartupMode
        self.onRefresh = onRefresh
        _isProjectTerminalExpanded = isProjectTerminalExpanded
        self.onBrowser = onBrowser
        self.onError = onError
        self.onKillInstance = onKillInstance
        _branchPickerViewModel = State(
            wrappedValue: BranchPickerViewModel(
                projectPath: project.path,
                currentBranch: project.currentBranch
            )
        )
    }

    var body: some View {
        AppPanelCard {
            VStack(spacing: AppConfig.UI.mediumPadding) {
                projectInfoSection

                if project.uncommittedFileCount > 0 {
                    workingDirectoryWarning
                }

                // 开发服务：显示浏览器实例
                if project.type == .devServer && !relatedInstances.isEmpty {
                    relatedInstancesList
                }

                if shouldShowProjectTerminalSection {
                    terminalOutputView
                }
            }
            .padding(AppConfig.UI.largePadding)
        }
        .contextMenu { overflowItems }
        .alert("确认放弃更改", isPresented: $showingDiscardAlert) {
            Button("取消", role: .cancel) { }
            Button("放弃更改", role: .destructive) {
                onDiscardChanges()
                onRefresh()
            }
        } message: {
            Text("确定要放弃所有未提交的更改吗？此操作不可撤销。")
        }
        .task {
            branchPickerViewModel.updateProjectContext(path: project.path, currentBranch: project.currentBranch)
        }
        .onChange(of: project.path) { _, newPath in
            branchPickerViewModel.updateProjectContext(path: newPath, currentBranch: project.currentBranch)
        }
        .onChange(of: project.currentBranch) { _, newCurrentBranch in
            branchPickerViewModel.updateProjectContext(path: project.path, currentBranch: newCurrentBranch)
        }
    }

    // MARK: - Project Info Section

    private var projectInfoSection: some View {
        HStack(spacing: AppConfig.UI.largePadding) {
            Button(action: onRefresh) { projectIcon }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("刷新状态"))
                .help("刷新状态")
            projectDetails.layoutPriority(1)
            Spacer()
            actionButtons
        }
    }

    // MARK: - Project Icon

    private var projectIcon: some View {
        Group {
            if isTransitioning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: AppConfig.UI.iconContainerSize, height: AppConfig.UI.iconContainerSize)
            } else {
                Image(systemName: iconName)
                    .font(.system(size: AppConfig.UI.iconSize))
                    .foregroundStyle(Color.blue)
            }
        }
        .frame(width: AppConfig.UI.iconContainerSize, height: AppConfig.UI.iconContainerSize)
        .background(Color.blue.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius))
    }

    private var iconName: String {
        switch project.type {
        case .devServer:
            return isRunning ? "square.stack.3d.down.right.fill" : "square.stack.3d.down.right"
        case .miniApp:
            return isRunning ? "app.badge.fill" : "app.badge"
        }
    }

    // MARK: - Project Details

    private var projectDetails: some View {
        VStack(alignment: .leading, spacing: AppConfig.UI.mediumSpacing) {
            projectNameAndStatus
            projectMetadata
        }
    }

    private var projectNameAndStatus: some View {
        HStack(spacing: AppConfig.UI.mediumSpacing) {
            Text(project.name)
                .help(project.name)
                .lineLimit(1)
                .layoutPriority(1)
                .font(.system(size: AppConfig.UI.mediumFontSize + 2, weight: .semibold))

            Button { showingCommandDetails = true } label: {
                StatusPill(text: profileLabel, color: .accentColor)
            }
            .buttonStyle(.plain)
            .help(profileLabel)
            .popover(isPresented: $showingCommandDetails) {
                ProjectCommandDetailsPopover(project: project, isSwitchDisabled: isTransitioning, onSwitchMode: onSwitchStartupMode)
            }

            ClickableBranchLabel(
                branchName: project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch,
                onTap: {
                    branchPickerViewModel.updateProjectContext(path: project.path, currentBranch: project.currentBranch)
                    showingBranchPicker = true
                    branchPickerViewModel.open()
                }
            )
            .disabled(isTransitioning)
            .popover(isPresented: $showingBranchPicker, arrowEdge: .top) {
                BranchPickerPopover(
                    viewModel: branchPickerViewModel,
                    onSelect: { branch in
                        showingBranchPicker = false
                        onSwitchBranch(branch)
                    }
                )
            }

            if let statusLabel = transitionStatusLabel {
                StatusPill(text: statusLabel, color: .accentColor)
            } else if isRunning {
                StatusPill(text: AppLocalized("运行中"), color: .green)
            }
        }
        .lineLimit(1)
    }

    private var profileLabel: String {
        let name = ProjectCommandDetails.profileName(for: project)
        guard let mode = project.selectedStartupMode else { return name }
        return AppLocalizedFormat("project.profile_mode", name, mode.source == .autoDetected ? mode.id : mode.displayName)
    }

    private var projectMetadata: some View {
        HStack(spacing: AppConfig.UI.largePadding) {
            HStack(spacing: AppConfig.UI.smallSpacing) {
                ClickablePathLabel(path: project.path)

                ActionButton(
                    icon: "terminal",
                    action: openInTerminal,
                    tooltip: AppLocalized("在终端打开"),
                    presentation: .grouped
                )
            }

            if project.type == .devServer {
                serverInfo
            }
        }
    }

    private var serverInfo: some View {
        let displayPID: String
        if let pid = project.runningProcessPID {
            displayPID = AppLocalizedFormat("PID: %lld", Int64(pid))
        } else if let server = relatedServer {
            displayPID = AppLocalizedFormat("PID: %lld", Int64(server.id))
        } else {
            displayPID = AppLocalized("PID: -")
        }

        return HStack(spacing: AppConfig.UI.largePadding) {
            if let server = relatedServer {
                Button(action: { onBrowser(.project(port: server.port, path: project.path)) }) {
                    HStack(spacing: AppConfig.UI.smallSpacing) {
                        Image(systemName: "network")
                            .font(.system(size: AppConfig.UI.smallFontSize))
                        Text(AppLocalizedFormat("localhost: %lld", Int64(server.port)))
                            .font(.system(size: AppConfig.UI.smallFontSize))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            } else {
                Label(AppLocalized("localhost: -"), systemImage: "network")
                    .font(.system(size: AppConfig.UI.smallFontSize))
                    .foregroundStyle(.secondary)
            }

            Label(displayPID, systemImage: "number")
                .font(.system(size: AppConfig.UI.smallFontSize))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        HStack(spacing: 6) {
            runtimeButtons
            Menu { overflowItems } label: {
                Label("project.more_actions", systemImage: "ellipsis").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)
        }
    }

    private var runtimeButtons: some View {
        HStack(spacing: 0) {
            // 如果检测到关联的服务器或项目标记为运行中，显示停止按钮
            if isTransitioning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else if isRunning {
                ActionButton(
                    icon: "restart",
                    action: onRestartServer,
                    tooltip: AppLocalized("重新启动"),
                    presentation: .grouped
                )
                ActionButton(
                    icon: "stop.fill",
                    action: onStopServer,
                    tooltip: AppLocalized("停止服务器"),
                    presentation: .grouped
                )
            } else {
                ActionButton(
                    icon: "play.fill",
                    action: onStartServer,
                    tooltip: AppLocalized("启动服务器"),
                    presentation: .grouped
                )
            }

            if shouldShowProjectTerminalToggle {
                actionButtonDivider
                ActionButton(
                    icon: "apple.terminal.on.rectangle",
                    action: { isProjectTerminalExpanded.toggle() },
                    tooltip: AppLocalized("显示或隐藏日志"),
                    presentation: .grouped
                )
            }

        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    @ViewBuilder private var overflowItems: some View {
        Button("刷新状态", action: onRefresh)
        if project.type == .miniApp { Button("重建微信文件监听", action: onResetMiniAppFileWatching) }
        Divider()
        Button("移除项目", role: .destructive, action: onRemove)
    }

    private var actionButtonDivider: some View {
        Divider()
            .frame(height: 16)
            .padding(.horizontal, 2)
    }

    // MARK: - Working Directory Warning

    private var workingDirectoryWarning: some View {
        HStack(spacing: AppConfig.UI.largeSpacing) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: AppConfig.UI.largePadding))
                .foregroundStyle(.orange)

            Text(AppLocalizedFormat("工作目录有 %lld 个未提交的文件", Int64(project.uncommittedFileCount)))
                .font(.system(size: AppConfig.UI.mediumFontSize))
                .foregroundStyle(.secondary)

            Spacer()

            Button(action: { showingDiscardAlert = true }) {
                Text("放弃更改")
                    .font(.system(size: AppConfig.UI.smallFontSize, weight: .medium))
                    .foregroundStyle(Color.red)
                    .padding(.horizontal, AppConfig.UI.mediumPadding)
                    .padding(.vertical, AppConfig.UI.smallSpacing)
                    .background(
                        Color.red.opacity(isDiscardHovered ? 0.12 : 0),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isDiscardHovered = hovering
            }
        }
        .padding(AppConfig.UI.mediumPadding)
        .background(
            Color.orange.opacity(0.06),
            in: RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius)
        )
    }

    // MARK: - Related Instances List (DevServer only)

    private var relatedInstancesList: some View {
        VStack(spacing: 0) {
            ForEach(relatedInstances) { instance in
                BrowserInstanceRow(
                    instance: instance,
                    onKill: { onKillInstance(instance) }
                )
            }
        }
        .background(
            Color.secondary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius)
        )
    }

    // MARK: - Terminal Output View

    private var terminalOutputView: some View {
        TerminalPanel(
            output: project.terminalOutput,
            emptyText: AppLocalized("等待任务启动..."),
            height: ConsolePanelStyle.embeddedTerminalViewportHeight
        )
    }

    // MARK: - Helper Properties

    private var isRunning: Bool {
        relatedServer != nil || project.isRunning
    }

    private var isTransitioning: Bool {
        project.transitionState != .idle || projectService.projectsWithPendingOperations.contains(project.id)
    }

    private var shouldShowProjectTerminalToggle: Bool {
        ProjectTerminalVisibility.showsToggle(for: project)
    }

    private var shouldShowProjectTerminalSection: Bool {
        ProjectTerminalVisibility.showsConsole(for: project, expanded: isProjectTerminalExpanded)
    }

    private var transitionStatusLabel: String? {
        switch project.transitionState {
        case .idle:
            return nil
        case .installing:
            return AppLocalized("安装中")
        case .starting:
            return AppLocalized("启动中")
        case .stopping:
            return AppLocalized("停止中")
        }
    }

    // MARK: - Helper Methods

    private func openInTerminal() {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            onError(AppLocalized("project.terminal_unavailable"))
            return
        }
        let url = URL(fileURLWithPath: project.path, isDirectory: true)
        Task {
            do { _ = try await NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: .init()) }
            catch { onError(error.localizedDescription) }
        }
    }
}

#Preview {
    ProjectCard(
        project: Project(
            name: "Test Project",
            path: "/Users/test/project",
            type: .devServer,
            currentBranch: "main"
        ),
        relatedServer: DevServer(
            id: 12345,
            processName: "node",
            port: 3000,
            projectPath: "/Users/test/project",
            projectName: "Test Server",
            serverType: .vite,
            commandLine: "node server.js"
        ),
        relatedInstances: [],
        onRemove: {},
        onSwitchBranch: { _ in },
        onDiscardChanges: {},
        onStartServer: {},
        onStopServer: {},
        onRestartServer: {},
        onResetMiniAppFileWatching: {},
        onSwitchStartupMode: { _ in },
        onRefresh: {},
        isProjectTerminalExpanded: .constant(false),
        onBrowser: { _ in },
        onError: { _ in },
        onKillInstance: { _ in }
    )
    .environment(ProjectService(commandConfigService: CommandConfigService()))
    .padding()
}
