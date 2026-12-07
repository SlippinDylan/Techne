import AppKit
import SwiftUI

struct ProjectDetailToolbar: ToolbarContent {
    let project: Project
    let running: Bool
    let busy: Bool
    let canOpenBrowser: Bool
    @Binding var tab: ProjectDetailTab
    let start: () -> Void
    let stop: () -> Void
    let restart: () -> Void
    let browser: () -> Void
    let resetWatcher: () -> Void
    let remove: () -> Void
    let onError: (String) -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name).font(.headline).lineLimit(1).truncationMode(.middle)
                ClickablePathLabel(path: project.path)
            }
            .padding(.leading, 10)
            .frame(maxWidth: 260, alignment: .leading)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.fixed, placement: .navigation)

        ToolbarItem(placement: .navigation) {
            Picker("项目视图", selection: $tab) {
                ForEach(ProjectDetailTab.allCases, id: \.self) { item in
                    Text(item.title(fileCount: project.uncommittedFileCount)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }

        ToolbarSpacer(.flexible)

        ToolbarItemGroup(placement: .primaryAction) {
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
            } else if running {
                action("停止", "stop.fill", stop)
                action("重新启动", "arrow.clockwise", restart)
            } else {
                action("启动", "play.fill", start)
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            action("在访达中打开", "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)])
            }
            action("在终端打开", "terminal", openTerminal)
            if project.type == .devServer {
                action("在浏览器打开", "globe", browser).disabled(!canOpenBrowser)
            } else {
                action("重置微信监听", "arrow.trianglehead.2.clockwise", resetWatcher).disabled(busy)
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

    private func openTerminal() {
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            onError(AppLocalized("project.terminal_unavailable"))
            return
        }
        Task {
            do {
                _ = try await NSWorkspace.shared.open([URL(fileURLWithPath: project.path, isDirectory: true)],
                                                      withApplicationAt: terminal, configuration: .init())
            } catch { onError(error.localizedDescription) }
        }
    }
}
