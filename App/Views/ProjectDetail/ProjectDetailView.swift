import SwiftUI

struct ProjectDetailView: View {
    let project: Project
    let server: DevServer?
    let weChatInstalled: Bool
    let refreshRevision: Int
    let browserLaunchService: BrowserLaunchService
    let onError: (String) -> Void

    @Environment(ProjectService.self) private var service
    @Environment(ChromeDetectionService.self) private var chrome
    @AppStorage("workspace.detailTab") private var tab = ProjectDetailTab.overview
    @State private var confirmRemoval = false
    @State private var confirmDiscard = false
    @State private var pathExists = true
    @State private var manualRecheck = 0
    @State private var repository: ProjectRepositoryInfo?
    @State private var hasDiscardableChanges = false
    @State private var repositoryError: String?
    @State private var readingRepository = true
    @State private var workspaceRoot: String?

    private struct MetadataRequest: Equatable {
        let path: String
        let revision: Int
        let recheck: Int
    }

    private var runtime: ProjectRuntimeSummary { ProjectRuntimeSummary(project: project, server: server) }
    private var busy: Bool { project.transitionState != .idle || service.projectsWithPendingOperations.contains(project.id) }
    private var canDiscard: Bool { pathExists && repository != nil && hasDiscardableChanges && !busy }

    private var relatedInstances: [ChromeInstance] {
        chrome.instances.filter { instance in
            if let path = instance.record.launchTarget?.projectPath { return path == project.path }
            return server.map { instance.isRelated(to: $0) } ?? false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProjectContextStrip(runtime: runtime, repository: repository, pathExists: pathExists, busy: busy,
                                browserLaunchService: browserLaunchService, showDiff: { tab = .diff },
                                switchMode: { mode in
                perform { await service.switchStartupMode(for: project, to: mode) }
            }, switchBranch: { branch in
                perform { await service.switchBranch(at: project.path, to: branch, autoStart: project.type == .devServer) }
            }, onError: onError)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            switch tab {
            case .overview:
                ProjectOverview(runtime: runtime, workspaceRoot: workspaceRoot, repository: repository,
                                repositoryError: repositoryError, readingRepository: readingRepository,
                                pathExists: pathExists, instances: relatedInstances, canDiscard: canDiscard,
                                weChatInstalled: weChatInstalled, browserLaunchService: browserLaunchService,
                                closeInstance: closeInstance,
                                openTerminal: { openProjectTerminal(at: project.path, onError: onError) },
                                recheckPath: { manualRecheck += 1; service.refreshProjectStatusAsync(at: project.path) },
                                removeProject: { confirmRemoval = true },
                                discard: { confirmDiscard = true },
                                onError: onError)
            case .terminal:
                ProjectTerminalView(runtime: runtime,
                                    openTerminal: { openProjectTerminal(at: project.path, onError: onError) })
            case .diff:
                ProjectDiffView(project: project, refreshRevision: refreshRevision + manualRecheck, busy: busy,
                                canDiscardWorkspace: canDiscard, discardWorkspace: {
                    perform {
                        let result = await service.discardChanges(at: project.path)
                        service.refreshProjectStatusAsync(at: project.path)
                        return result
                    }
                })
            }
        }
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .toolbar {
            ProjectDetailToolbar(project: project, running: runtime.running, busy: busy, pathExists: pathExists,
                                 canOpenBrowser: server != nil, serverPort: server?.port,
                                 browserLaunchService: browserLaunchService, tab: $tab,
                                 start: { perform { await service.replaceAndStartServer(for: project) } },
                                 stop: { perform { await service.stopServer(for: project) } },
                                 restart: { perform { await service.restartServer(for: project) } },
                                 resetWatcher: { perform { await service.resetMiniAppFileWatching(for: project) } },
                                 remove: { confirmRemoval = true }, onError: onError)
        }
        .focusedSceneValue(\.projectDetailTab, $tab)
        .task(id: MetadataRequest(path: project.path, revision: refreshRevision, recheck: manualRecheck)) {
            await readMetadata()
        }
        .task(id: MetadataRequest(path: project.path, revision: project.gitStatusRevision, recheck: manualRecheck)) {
            hasDiscardableChanges = false
            guard pathExists, project.uncommittedFileCount > 0 else { return }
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
        let exists = FileManager.default.fileExists(atPath: project.path)
        guard !Task.isCancelled else { return }
        pathExists = exists
        guard exists else {
            workspaceRoot = nil
            repository = nil
            repositoryError = nil
            readingRepository = false
            return
        }
        readingRepository = true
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

    private func closeInstance(_ instance: ChromeInstance) {
        Task {
            do { try await chrome.killInstance(instance) }
            catch { onError(error.localizedDescription) }
        }
    }
}
