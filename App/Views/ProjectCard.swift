import SwiftUI

struct ProjectCard: View {
    let project: Project
    let relatedServer: DevServer?
    let relatedInstances: [ChromeInstance]
    @Binding var isProjectTerminalExpanded: Bool
    let actions: ProjectCardActions

    @Environment(ProjectService.self) private var projectService

    var body: some View {
        AppPanelCard {
            VStack(spacing: AppConfig.UI.mediumPadding) {
                HStack(spacing: AppConfig.UI.largePadding) {
                    ProjectCardHeader(project: project, relatedServer: relatedServer, isRunning: isRunning,
                                      isTransitioning: isTransitioning, actions: actions)
                        .layoutPriority(1)
                    Spacer()
                    ProjectCardActionBar(isTransitioning: isTransitioning, isRunning: isRunning,
                                         shouldShowProjectTerminalToggle: ProjectTerminalVisibility.showsToggle(for: project),
                                         isProjectTerminalExpanded: $isProjectTerminalExpanded, actions: actions) { overflowItems }
                }

                if project.uncommittedFileCount > 0 {
                    ProjectWorkspaceWarning(fileCount: project.uncommittedFileCount, onDiscardChanges: actions.onDiscardChanges)
                }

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
    }

    @ViewBuilder private var overflowItems: some View {
        Button("刷新状态", action: actions.onRefresh)
        if project.type == .miniApp { Button("重建微信文件监听", action: actions.onResetMiniAppFileWatching) }
        Divider()
        Button("移除项目", role: .destructive, action: actions.onRemove)
    }

    // MARK: - Related Instances List (DevServer only)

    private var relatedInstancesList: some View {
        VStack(spacing: 0) {
            ForEach(relatedInstances) { instance in
                BrowserInstanceRow(
                    instance: instance,
                    onKill: { actions.onKillInstance(instance) }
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
            position: project.terminalBuffer.position,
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

    private var shouldShowProjectTerminalSection: Bool {
        ProjectTerminalVisibility.showsConsole(for: project, expanded: isProjectTerminalExpanded)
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
            pid: 12345,
            processName: "node",
            port: 3000,
            projectPath: "/Users/test/project",
            projectName: "Test Server",
            serverType: .vite,
            commandLine: "node server.js"
        ),
        relatedInstances: [],
        isProjectTerminalExpanded: .constant(false),
        actions: ProjectCardActions(
            onRemove: {},
            onSwitchBranch: { _ in },
            onDiscardChanges: {},
            onStartServer: {},
            onStopServer: {},
            onRestartServer: {},
            onResetMiniAppFileWatching: {},
            onSwitchStartupMode: { _ in },
            onRefresh: {},
            onBrowser: { _ in },
            onError: { _ in },
            onKillInstance: { _ in }
        )
    )
    .environment(ProjectService(commandConfigService: CommandConfigService()))
    .padding()
}
