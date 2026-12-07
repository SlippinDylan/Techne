import SwiftUI

struct ProjectDetailToolbar: ToolbarContent {
    let project: Project
    let running: Bool
    let busy: Bool
    let pathExists: Bool
    let canOpenBrowser: Bool
    let serverPort: Int?
    let browserLaunchService: BrowserLaunchService
    @Binding var tab: ProjectDetailTab
    let start: () -> Void
    let stop: () -> Void
    let restart: () -> Void
    let resetWatcher: () -> Void
    let remove: () -> Void
    let onError: (String) -> Void

    @State private var showingBrowserPopover = false
    @Namespace private var tabNamespace

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ClickablePathLabel(path: project.path, pathExists: pathExists)
            }
            .padding(.leading, 10)
            .frame(maxWidth: 280, alignment: .leading)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        ToolbarItem(placement: .primaryAction) {
            tabSwitcher
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.fixed, placement: .primaryAction)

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

    private var tabSwitcher: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(ProjectDetailTab.allCases, id: \.self) { item in
                    let selected = tab == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { tab = item }
                    } label: {
                        Text(item.title(fileCount: project.uncommittedFileCount))
                            .font(.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 30)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.11))
                                        .matchedGeometryEffect(id: "projectDetailTab", in: tabNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .padding(3)
            .frame(height: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private func action(_ key: String, _ icon: String, _ perform: @escaping () -> Void) -> some View {
        Button(AppLocalized(key), systemImage: icon, action: perform)
            .labelStyle(.iconOnly)
            .help(AppLocalized(key))
    }
}
