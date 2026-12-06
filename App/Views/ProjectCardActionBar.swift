import SwiftUI

struct ProjectCardActions {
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
    let onKillInstance: (ChromeInstance) -> Void
}

struct ProjectCardActionBar<Overflow: View>: View {
    let isTransitioning: Bool
    let isRunning: Bool
    let shouldShowProjectTerminalToggle: Bool
    @Binding var isProjectTerminalExpanded: Bool
    let actions: ProjectCardActions
    @ViewBuilder let overflow: () -> Overflow

    var body: some View {
        HStack(spacing: 6) {
            runtimeButtons
            Menu { overflow() } label: {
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

            if isTransitioning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else if isRunning {
                ActionButton(
                    icon: "restart",
                    action: actions.onRestartServer,
                    tooltip: AppLocalized("重新启动"),
                    presentation: .grouped
                )
                ActionButton(
                    icon: "stop.fill",
                    action: actions.onStopServer,
                    tooltip: AppLocalized("停止服务器"),
                    presentation: .grouped
                )
            } else {
                ActionButton(
                    icon: "play.fill",
                    action: actions.onStartServer,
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

    private var actionButtonDivider: some View {
        Divider()
            .frame(height: 16)
            .padding(.horizontal, 2)
    }
}
