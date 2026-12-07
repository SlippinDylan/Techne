import SwiftUI

struct ProjectDetailView: View {
    let project: Project
    let server: DevServer?
    let weChatInstalled: Bool
    let refreshRevision: Int
    let onBrowser: (BrowserLaunchMode) -> Void
    let onError: (String) -> Void

    @Environment(ProjectService.self) private var service
    @Environment(ChromeDetectionService.self) private var chrome
    @AppStorage("workspace.detailTab") private var tab = ProjectDetailTab.overview
    @State private var confirmRemoval = false
    @State private var confirmDiscard = false
    @State private var repository: ProjectRepositoryInfo?
    @State private var hasDiscardableChanges = false
    @State private var repositoryError: String?
    @State private var readingRepository = true
    @State private var workspaceRoot: String?

    private struct MetadataRequest: Equatable {
        let path: String
        let revision: Int
    }

    private var runtime: ProjectRuntimeSummary { ProjectRuntimeSummary(project: project, server: server) }
    private var busy: Bool { project.transitionState != .idle || service.projectsWithPendingOperations.contains(project.id) }
    private var canDiscard: Bool { repository != nil && hasDiscardableChanges && !busy }

    private var relatedInstances: [ChromeInstance] {
        chrome.instances.filter { instance in
            if let path = instance.record.launchTarget?.projectPath { return path == project.path }
            return server.map { instance.isRelated(to: $0) } ?? false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProjectContextStrip(runtime: runtime, repository: repository, busy: busy, openAddress: launchBrowser,
                                showDiff: { tab = .diff }, switchMode: { mode in
                perform { await service.switchStartupMode(for: project, to: mode) }
            }, switchBranch: { branch in
                perform { await service.switchBranch(at: project.path, to: branch, autoStart: project.type == .devServer) }
            })
            Divider()
            switch tab {
            case .overview:
                ProjectOverview(runtime: runtime, workspaceRoot: workspaceRoot, repository: repository,
                                repositoryError: repositoryError, readingRepository: readingRepository,
                                instances: relatedInstances, canDiscard: canDiscard, weChatInstalled: weChatInstalled,
                                launchBrowser: launchBrowser, closeInstance: closeInstance,
                                showDiff: { tab = .diff }, discard: { confirmDiscard = true })
            case .terminal: ProjectTerminalView(runtime: runtime)
            case .diff:
                ContentUnavailableView {
                    Label("变更对比", systemImage: "arrow.left.arrow.right")
                } description: {
                    VStack(spacing: 6) {
                        Text(AppLocalizedFormat("工作目录有 %lld 个未提交的文件", Int64(project.uncommittedFileCount)))
                        Text("detail.diff_placeholder")
                    }
                } actions: {
                    if project.uncommittedFileCount > 0 {
                        Button("detail.discard_project_changes", role: .destructive) { confirmDiscard = true }.disabled(!canDiscard)
                    }
                }
            }
        }
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .toolbar {
            ProjectDetailToolbar(project: project, running: runtime.running, busy: busy, canOpenBrowser: server != nil,
                                 tab: $tab, start: { perform { await service.replaceAndStartServer(for: project) } },
                                 stop: { perform { await service.stopServer(for: project) } },
                                 restart: { perform { await service.restartServer(for: project) } },
                                 browser: launchBrowser, resetWatcher: { perform { await service.resetMiniAppFileWatching(for: project) } },
                                 remove: { confirmRemoval = true }, onError: onError)
        }
        .focusedSceneValue(\.projectDetailTab, $tab)
        .task(id: MetadataRequest(path: project.path, revision: refreshRevision)) { await readMetadata() }
        .task(id: MetadataRequest(path: project.path, revision: project.gitStatusRevision)) {
            hasDiscardableChanges = false
            guard project.uncommittedFileCount > 0 else { return }
            do {
                let changes = try await GitService.shared.discardableChanges(at: project.path)
                if !Task.isCancelled { hasDiscardableChanges = !changes.isEmpty }
            } catch {
                if !Task.isCancelled { onError(error.localizedDescription) }
            }
        }
        .confirmationDialog("确定要移除项目吗？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if case let .failure(error) = service.removeProject(project) { onError(error.localizedDescription) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(AppLocalizedFormat("项目 '%@' 将从列表中移除，但不会删除磁盘上的文件。", project.name))
        }
        .alert("detail.discard_project_changes", isPresented: $confirmDiscard) {
            Button("取消", role: .cancel) {}
            Button("detail.discard_project_changes", role: .destructive) {
                perform {
                    let result = await service.discardChanges(at: project.path)
                    service.refreshProjectStatusAsync(at: project.path)
                    return result
                }
            }
        } message: {
            Text("detail.discard_confirmation")
        }
    }

    private func readMetadata() async {
        let root = await Self.root(at: project.path)
        guard !Task.isCancelled else { return }
        workspaceRoot = root
        do {
            let info = try await GitService.shared.repositoryInfo(at: project.path)
            guard !Task.isCancelled else { return }
            repository = info
            repositoryError = nil
        } catch {
            guard !Task.isCancelled else { return }
            repository = nil
            repositoryError = error.localizedDescription
        }
        readingRepository = false
    }

    @concurrent private static func root(at path: String) async -> String {
        ProjectDependencyResolver.workspaceRoot(for: URL(fileURLWithPath: path)).path
    }

    private func perform(_ action: @escaping @MainActor () async -> Result<Void, ProjectServiceError>) {
        Task { if case let .failure(error) = await action() { onError(error.localizedDescription) } }
    }

    private func launchBrowser() {
        if let server { onBrowser(.project(port: server.port, path: project.path)) }
    }

    private func closeInstance(_ instance: ChromeInstance) {
        Task {
            do { try await chrome.killInstance(instance) }
            catch { onError(error.localizedDescription) }
        }
    }
}
