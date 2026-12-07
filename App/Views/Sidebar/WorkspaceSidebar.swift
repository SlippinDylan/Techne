import SwiftUI

struct WorkspaceSidebar: View {
    let projects: [Project]
    let servers: [UUID: DevServer]
    let pending: Set<UUID>
    let selection: WorkspaceDestination
    @Binding var query: String
    @Binding var devExpanded: Bool
    @Binding var miniExpanded: Bool
    let loading: Bool
    let select: (WorkspaceDestination) -> Void
    let add: () -> Void
    let refresh: () -> Void
    let newBrowser: () -> Void
    let onError: (String) -> Void

    @Environment(ChromeDetectionService.self) private var browsers
    @State private var showingBrowsers = false

    var body: some View {
        VStack(spacing: 0) {
            header
            List(selection: Binding<WorkspaceDestination?>(
                get: { selection }, set: { if let value = $0 { select(value) } }
            )) {
                group(.devServer, expanded: $devExpanded)
                group(.miniApp, expanded: $miniExpanded)
                Label(SidebarItem.adbDeploy.title, systemImage: SidebarItem.adbDeploy.icon)
                    .tag(WorkspaceDestination.page(.adbDeploy))
            }
            .listStyle(.sidebar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                List(SidebarItem.utilityItems, selection: Binding<SidebarItem?>(
                    get: { if case let .page(item) = selection { return item }; return nil },
                    set: { if let item = $0 { select(.page(item)) } }
                )) { item in
                    Label(item.title, systemImage: item.icon).tag(item)
                }
                .listStyle(.sidebar)
                .frame(height: 76)
            }
        }
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(min: 215, ideal: 245, max: 340)
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("项目").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("添加项目", systemImage: "plus", action: add).help("添加项目")
                Button { showingBrowsers.toggle() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "globe")
                        if !browsers.instances.isEmpty {
                            Text(verbatim: String(browsers.instances.count)).font(.caption2).monospacedDigit()
                        }
                    }
                }
                .accessibilityLabel(Text("运行中的浏览器实例"))
                .help("运行中的浏览器实例")
                .popover(isPresented: $showingBrowsers) {
                    BrowserInstancesPopover(onKill: { instance in
                        Task {
                            do { try await browsers.killInstance(instance) }
                            catch { showingBrowsers = false; onError(error.localizedDescription) }
                        }
                    }, onAdd: { showingBrowsers = false; newBrowser() })
                }
                Button(action: refresh) {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                    }
                }
                .accessibilityLabel(Text("刷新状态"))
                .disabled(loading)
                .help("刷新状态 (Cmd+R)")
                .keyboardShortcut("r")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索项目…", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func group(_ type: ProjectType, expanded: Binding<Bool>) -> some View {
        DisclosureGroup(isExpanded: expanded) {
            ForEach(projects.filter { $0.type == type }) { project in
                let destination = WorkspaceDestination.project(project.id, type)
                Button { select(destination) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: type == .devServer ? "folder" : "app.badge")
                            .foregroundStyle(.secondary)
                        Text(project.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if project.transitionState != .idle || pending.contains(project.id) {
                            ProgressView().controlSize(.mini)
                        } else if project.isRunning || servers[project.id] != nil {
                            Image(systemName: "play.circle.fill").foregroundStyle(.green)
                                .accessibilityLabel(Text("运行中"))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(project.path)
                .tag(destination)
            }
        } label: {
            Text(type.groupTitle).font(.subheadline.weight(.semibold))
        }
        .tag(WorkspaceDestination.page(type == .devServer ? .devEnvironment : .miniApp))
    }
}
