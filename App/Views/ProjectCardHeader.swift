import SwiftUI

struct ProjectCardHeader: View {
    let project: Project
    let relatedServer: DevServer?
    let isRunning: Bool
    let isTransitioning: Bool
    let actions: ProjectCardActions
    @State private var branchPickerViewModel = BranchPickerViewModel(projectPath: "", currentBranch: "")
    @State private var showingBranchPicker = false
    @State private var showingCommandDetails = false

    var body: some View {
        HStack(spacing: AppConfig.UI.largePadding) {
            Button(action: actions.onRefresh) { projectIcon }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("刷新状态"))
                .help("刷新状态")
            projectDetails.layoutPriority(1)
        }
        .onChange(of: project.path) { _, newPath in
            branchPickerViewModel.updateProjectContext(path: newPath, currentBranch: project.currentBranch)
        }
        .onChange(of: project.currentBranch) { _, newCurrentBranch in
            branchPickerViewModel.updateProjectContext(path: project.path, currentBranch: newCurrentBranch)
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
                ProjectCommandDetailsPopover(project: project, isSwitchDisabled: isTransitioning, onSwitchMode: actions.onSwitchStartupMode)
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
                        actions.onSwitchBranch(branch)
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
            displayPID = AppLocalizedFormat("PID: %lld", Int64(server.pid))
        } else {
            displayPID = AppLocalized("PID: -")
        }

        return HStack(spacing: AppConfig.UI.largePadding) {
            if let server = relatedServer {
                Button(action: { actions.onBrowser(.project(port: server.port, path: project.path)) }) {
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
            actions.onError(AppLocalized("project.terminal_unavailable"))
            return
        }
        let url = URL(fileURLWithPath: project.path, isDirectory: true)
        Task {
            do { _ = try await NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: .init()) }
            catch { actions.onError(error.localizedDescription) }
        }
    }
}
