import AppKit
import SwiftUI

struct ProjectDetailToolbar: ToolbarContent {
    let project: Project
    let running: Bool
    let statusText: String
    let busy: Bool
    let pathExists: Bool
    let canOpenBrowser: Bool
    let serverPort: Int?
    let browserLaunchService: BrowserLaunchService
    let start: () -> Void
    let stop: () -> Void
    let restart: () -> Void
    let resetWatcher: () -> Void
    let remove: () -> Void
    let openTerminal: () -> Void
    let onError: (String) -> Void

    @State private var showingBrowserPopover = false
    @State private var pathCopiedFeedback: UUID?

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
                }
            }
            .padding(.leading, 10)
            .frame(maxWidth: 440, alignment: .leading)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        ToolbarItemGroup(placement: .primaryAction) {
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else if running {
                action("停止", "stop.fill", stop)
                action("重新启动", "arrow.clockwise", restart).disabled(!pathExists)
                if project.type == .devServer, canOpenBrowser, let serverPort {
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
