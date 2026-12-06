import SwiftUI

struct ProjectListView: View {
    let projectType: ProjectType
    let relatedServers: [UUID: DevServer]
    let weChatInstalled: Bool?
    @Binding var expandedTerminalProjectIDs: Set<UUID>
    let onAdd: () -> Void
    let onBrowser: (BrowserLaunchMode) -> Void
    let onError: (String) -> Void

    @Environment(ProjectService.self) private var projectService
    @Environment(ChromeDetectionService.self) private var chromeService
    @State private var projectToRemove: Project?
    @State private var showingInstances = false
    @State private var query = ""
    @State private var filter = ProjectListFilter.all

    private var projects: [Project] { projectService.projects.filter { $0.type == projectType } }

    var body: some View {
        let all = projects
        let visible = all.filter { filter.includes($0, query: query, detected: relatedServers[$0.id] != nil) }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                statistics(all)
                controls(all)
                if let error = projectService.persistenceError {
                    Label(AppLocalizedFormat(projectService.loadOrMigrationError == nil
                                             ? "error.project.save_warning" : "error.project.load_warning", error.localizedDescription),
                          systemImage: "exclamationmark.triangle")
                        .textSelection(.enabled)
                }
                if visible.isEmpty {
                    if projectService.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if all.isEmpty {
                        if projectService.loadOrMigrationError == nil {
                            ContentUnavailableView {
                                Label(AppLocalized(projectType == .devServer ? "暂无开发项目" : "暂无小程序项目"), systemImage: "folder")
                            } actions: {
                                Button("添加项目", action: onAdd)
                            }
                        }
                    } else {
                        ContentUnavailableView {
                            Label("project.no_matches", systemImage: "magnifyingglass")
                        } actions: {
                            Button("filter.clear") { query = ""; filter = .all }
                        }
                    }
                } else {
                    LazyVStack(spacing: AppConfig.UI.largePadding) {
                        ForEach(visible) { project in card(project) }
                    }
                }
            }
            .padding()
        }
        .confirmationDialog("确定要移除项目吗？", isPresented: Binding(
            get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }
        ), titleVisibility: .visible, presenting: projectToRemove) { project in
            Button("移除", role: .destructive) { report(projectService.removeProject(project)) }
            Button("取消", role: .cancel) {}
        } message: { project in
            Text(AppLocalizedFormat("项目 '%@' 将从列表中移除，但不会删除磁盘上的文件。", project.name))
        }
    }

    private func statistics(_ projects: [Project]) -> some View {
        let running = projects.filter { $0.isRunning || relatedServers[$0.id] != nil }.count
        return StatCardsRow(cards: [
            StatCardData(icon: "folder", labelKey: "已添加项目", value: String(projects.count)),
            StatCardData(icon: "play.circle", labelKey: "运行中项目", value: String(running), iconColor: .green),
            StatCardData(icon: "doc.badge.ellipsis", labelKey: "未提交变更",
                         value: String(projects.reduce(0) { $0 + $1.uncommittedFileCount }), iconColor: .orange)
        ], joinsCards: true) {
            if projectType == .devServer {
                StatCard(data: StatCardData(icon: "globe", labelKey: "运行中的实例", value: String(chromeService.instances.count),
                                            action: { showingInstances.toggle() }))
                    .popover(isPresented: $showingInstances) { BrowserInstancesPopover(onKill: closeInstance) }
            } else {
                StatCard(data: StatCardData(icon: "app.badge", labelKey: "微信工具",
                                            value: weChatInstalled.map { AppLocalized($0 ? "wechat.tools_detected" : "wechat.tools_missing") }
                                                ?? AppLocalized("wechat.checking"),
                                            iconColor: weChatInstalled == true ? .green : .secondary))
            }
        }
    }

    private func controls(_ projects: [Project]) -> some View {
        let ids = Set(projects.filter { ProjectTerminalVisibility.showsToggle(for: $0) }.map(\.id))
        let allExpanded = ids.isSubset(of: expandedTerminalProjectIDs)
        return HStack {
            TextField("project.search", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
            Picker("project.filter", selection: $filter) {
                ForEach(ProjectListFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button(AppLocalized(allExpanded && !ids.isEmpty ? "project.collapse_logs" : "project.expand_logs")) {
                if allExpanded { expandedTerminalProjectIDs.subtract(ids) }
                else { expandedTerminalProjectIDs.formUnion(ids) }
            }
            .disabled(ids.isEmpty)
        }
    }

    private func card(_ project: Project) -> some View {
        let server = relatedServers[project.id]
        return ProjectCard(
            project: project, relatedServer: server,
            relatedInstances: server.map { server in chromeService.instances.filter { $0.isRelated(to: server) } } ?? [],
            isProjectTerminalExpanded: Binding(get: { expandedTerminalProjectIDs.contains(project.id) }, set: { expanded in
                if expanded { expandedTerminalProjectIDs.insert(project.id) }
                else { expandedTerminalProjectIDs.remove(project.id) }
            }),
            actions: actions(for: project)
        )
    }

    private func actions(for project: Project) -> ProjectCardActions {
        ProjectCardActions(
            onRemove: { projectToRemove = project },
            onSwitchBranch: { branch in
                Task { report(await projectService.switchBranch(at: project.path, to: branch, autoStart: projectType == .devServer)) }
            },
            onDiscardChanges: {
                Task {
                    report(await projectService.discardChanges(at: project.path))
                    projectService.refreshProjectStatusAsync(at: project.path)
                }
            },
            onStartServer: { Task { report(await projectService.replaceAndStartServer(for: project)) } },
            onStopServer: { Task { report(await projectService.stopServer(for: project)) } },
            onRestartServer: { Task { report(await projectService.restartServer(for: project)) } },
            onResetMiniAppFileWatching: { Task { report(await projectService.resetMiniAppFileWatching(for: project)) } },
            onSwitchStartupMode: { mode in Task { report(await projectService.switchStartupMode(for: project, to: mode)) } },
            onRefresh: { projectService.refreshProjectStatusAsync(at: project.path) },
            onBrowser: onBrowser, onError: onError, onKillInstance: closeInstance
        )
    }

    private func report<T>(_ result: Result<T, ProjectServiceError>) {
        if case .failure(let error) = result { onError(error.localizedDescription) }
    }

    private func closeInstance(_ instance: ChromeInstance) {
        Task {
            do { try await chromeService.killInstance(instance) }
            catch { showingInstances = false; onError(error.localizedDescription) }
        }
    }
}

enum ProjectListFilter: CaseIterable {
    case all, running, changed

    var title: String {
        switch self {
        case .all: AppLocalized("全部")
        case .running: AppLocalized("运行中")
        case .changed: AppLocalized("project.changed")
        }
    }

    func includes(_ project: Project, query: String, detected: Bool) -> Bool {
        if self == .running && !(project.isRunning || detected) { return false }
        if self == .changed && project.uncommittedFileCount == 0 { return false }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [project.name, project.currentBranch, project.path].contains { $0.localizedCaseInsensitiveContains(term) }
    }
}
