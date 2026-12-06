import SwiftUI

struct ProjectListToolbar: ToolbarContent {
    let item: SidebarItem
    let isLoading: Bool
    let refresh: () -> Void
    let openBrowser: () -> Void
    let addProject: () -> Void

    var body: some ToolbarContent {
        if item == .devEnvironment || item == .miniApp {
            ToolbarItem(placement: .primaryAction) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28, height: 28)
                } else {
                    Button(action: refresh) {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                    .help("刷新状态 (Cmd+R)")
                    .keyboardShortcut("r", modifiers: .command)
                }
            }

            if item == .devEnvironment {
                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItem(placement: .primaryAction) {
                    Button(action: openBrowser) {
                        Label("新建浏览器实例", systemImage: "globe.badge.chevron.backward")
                            .labelStyle(.iconOnly)
                    }
                    .help("新建浏览器实例")
                }
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            ToolbarItem(placement: .primaryAction) {
                Button(action: addProject) {
                    Label(
                        AppLocalized(item == .devEnvironment ? "添加服务" : "添加项目"),
                        systemImage: "plus"
                    )
                    .labelStyle(.iconOnly)
                }
                .help(AppLocalized(item == .devEnvironment ? "添加服务" : "添加项目"))
            }
        }
    }
}
