import SwiftUI

struct ContentView: View {
    let commandConfigService: CommandConfigService
    let projectService: ProjectService
    let updateController: ApplicationUpdateController
    let browserLaunchService: BrowserLaunchService
    @Environment(MainWindowNavigationCoordinator.self) private var navigation
    @Environment(ChromeDetectionService.self) private var chrome
    @Environment(DevServerDetectionService.self) private var detection
    @State private var browsers = BrowserDetectionService()
    @State private var adb = ADBDeployViewModel()

    @AppStorage("workspace.destination") private var destination = WorkspaceDestination.page(.devEnvironment)
    @AppStorage("workspace.devExpanded") private var devExpanded = true
    @AppStorage("workspace.miniExpanded") private var miniExpanded = true
    @State private var pendingMenuGroup: SidebarItem?
    @State private var query = ""
    @State private var sheet: ProjectSheet?
    @State private var errorMessage: String?
    @State private var relatedServers: [UUID: DevServer] = [:]
    @State private var weChatInstalled = false
    @State private var refreshRevision = 0

    private enum ProjectSheet: Hashable, Identifiable {
        case add(ProjectType)
        case browser(BrowserLaunchMode)
        var id: Self { self }
    }

    private struct MatchKey: Equatable {
        let id: UUID
        let path: String
        let type: ProjectType
        let runtime: ProjectRuntimeKind
        let pid: Int32?
    }

    private var matchKeys: [MatchKey] {
        projectService.projects.map {
            MatchKey(id: $0.id, path: $0.path, type: $0.type, runtime: $0.runtimeKind, pid: $0.runningProcessPID)
        }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var standaloneInstances: [ChromeInstance] {
        chrome.instances.filter { instance in
            !projectService.projects.contains { instance.belongs(to: $0, server: relatedServers[$0.id]) }
        }
    }

    private func hasBrowser(for project: Project) -> Bool {
        chrome.instances.contains { $0.belongs(to: project, server: relatedServers[project.id]) }
    }

    var body: some View {
        let visible = projectService.projects.filter { WorkspaceDestination.matches($0, query: query) }
        let selection = displayedDestination(in: visible)
        NavigationSplitView {
            WorkspaceSidebar(projects: visible, servers: relatedServers, pending: projectService.projectsWithPendingOperations,
                             standaloneInstances: standaloneInstances, hasBrowser: hasBrowser(for:),
                             selection: pendingMenuGroup.map(WorkspaceDestination.page) ?? destination, query: $query, devExpanded: expansion($devExpanded),
                             miniExpanded: expansion($miniExpanded), loading: projectService.isLoading || chrome.isLoading || detection.isLoading,
                             select: select, add: { sheet = .add(selection.projectType ?? .devServer) },
                             refresh: refresh, newBrowser: { sheet = .browser(.manual) }, onError: { errorMessage = $0 })
        } detail: {
            VStack(spacing: 0) {
                if let error = projectService.persistenceError {
                    Label(AppLocalizedFormat(projectService.loadOrMigrationError == nil ? "error.project.save_warning" : "error.project.load_warning",
                                             error.localizedDescription), systemImage: "exclamationmark.triangle")
                        .textSelection(.enabled).padding(8)
                    Divider()
                }
                if searching && visible.isEmpty {
                    ContentUnavailableView {
                        Label("project.no_matches", systemImage: "magnifyingglass")
                    } actions: {
                        Button("清除搜索") { query = "" }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                    }
                } else if case let .project(id, _) = selection, let project = visible.first(where: { $0.id == id }) {
                    ProjectDetailView(project: project, server: relatedServers[id], weChatInstalled: weChatInstalled,
                                      refreshRevision: refreshRevision, browserLaunchService: browserLaunchService,
                                      onError: { errorMessage = $0 })
                        .id(project.id)
                } else if case let .page(item) = selection {
                    page(item)
                        .navigationTitle(item.title)
                        .navigationSubtitle(item.subtitle)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationSplitViewStyle(.prominentDetail)
        .environment(projectService)
        .environment(LogService.shared)
        .environment(browsers)
        .sheet(item: $sheet) { target in
            switch target {
            case .add(let type):
                AddProjectSheet(projectType: type) { path, chosenType in
                    let result = projectService.addProject(path: path, type: chosenType)
                    if case let .success(project) = result {
                        query = ""
                        expand(chosenType)
                        select(.project(project.id, chosenType))
                    }
                    return result
                }
            case .browser(let mode):
                BrowserLaunchSheet(target: mode, service: browserLaunchService).environment(browsers)
            }
        }
        .alert("错误", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .onChange(of: matchKeys, initial: true) { reconcileServers() }
        .onChange(of: detection.servers) { reconcileServers() }
        .onAppear {
            weChatInstalled = projectService.weChatDevToolsService.isInstalled
            applyNavigation()
            if pendingMenuGroup == nil { detection.refresh() }
            chrome.refresh()
        }
        .onChange(of: pendingMenuGroup != nil && !projectService.isLoading && !detection.isLoading) {
            finishMenuNavigation()
        }
        .onChange(of: navigation.selectionRevision) { applyNavigation() }
        .onChange(of: projectService.projects.map(\.id), initial: true) {
            guard pendingMenuGroup == nil, projectService.loadOrMigrationError == nil, let type = destination.projectType else { return }
            if case .project(let id, _) = destination, projectService.projects.contains(where: { $0.id == id }) { return }
            destination = preferred(type)
        }
    }

    @ViewBuilder
    private func page(_ item: SidebarItem) -> some View {
        switch item {
        case .devEnvironment, .miniApp:
            if pendingMenuGroup != nil || projectService.isLoading {
                ProgressView()
            } else if projectService.loadOrMigrationError == nil {
                ContentUnavailableView {
                    Label(AppLocalized(item == .devEnvironment ? "暂无开发项目" : "暂无小程序项目"), systemImage: "folder")
                } actions: {
                    Button("添加项目") { sheet = .add(item == .devEnvironment ? .devServer : .miniApp) }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
            }
        case .adbDeploy: ADBDeployView(viewModel: adb)
        case .settings:
            SettingsContentView(projectService: projectService, commandConfigService: commandConfigService, updateController: updateController)
        case .logs: LogView()
        }
    }

    private func displayedDestination(in visible: [Project]) -> WorkspaceDestination {
        if let pendingMenuGroup { return .page(pendingMenuGroup) }
        if searching {
            if case let .project(id, _) = destination, visible.contains(where: { $0.id == id }) { return destination }
            if let first = visible.first { return .project(first.id, first.type) }
        }
        if case let .page(page) = destination, let type = WorkspaceDestination.page(page).projectType {
            return preferred(type)
        }
        return destination
    }

    private func preferred(_ type: ProjectType) -> WorkspaceDestination {
        .preferred(in: type, projects: projectService.projects, servers: relatedServers)
    }

    private func select(_ item: WorkspaceDestination) {
        pendingMenuGroup = nil
        if case .page = item {
            query = ""
            if let type = item.projectType {
                expand(type)
                destination = preferred(type)
                return
            }
        }
        destination = item
    }

    private func expansion(_ stored: Binding<Bool>) -> Binding<Bool> {
        // Searching reveals matches without replacing the user's saved disclosure state.
        Binding(get: { searching || stored.wrappedValue }, set: { if !searching { stored.wrappedValue = $0 } })
    }

    private func expand(_ type: ProjectType) {
        if type == .devServer { devExpanded = true } else { miniExpanded = true }
    }

    private func applyNavigation() {
        guard let item = navigation.consumePendingSidebarItem() else { return }
        guard let type = WorkspaceDestination.page(item).projectType else {
            select(.page(item))
            return
        }
        query = ""
        expand(type)
        pendingMenuGroup = item
        projectService.refreshAll()
        detection.refresh()
    }

    private func finishMenuNavigation() {
        guard let item = pendingMenuGroup, let type = WorkspaceDestination.page(item).projectType,
              !projectService.isLoading, !detection.isLoading else { return }
        reconcileServers()
        select(preferred(type))
    }

    private func reconcileServers() {
        relatedServers = DevServerProjectMatcher.relatedServers(detection.servers, projects: projectService.projects)
    }

    private func refresh() {
        projectService.refreshAll()
        detection.refresh()
        chrome.refresh()
        browsers.refresh()
        weChatInstalled = projectService.weChatDevToolsService.isInstalled
        refreshRevision += 1
    }
}
