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
    @Environment(DevServerDetectionService.self) private var detection
    @AppStorage("workspace.terminal.drawerMode") private var drawerMode = TerminalDrawerMode.collapsed
    @AppStorage("workspace.terminal.drawerHeight") private var drawerHeight: Double = 240
    @State private var confirmRemoval = false
    @State private var pathExists = true
    @State private var manualRecheck = 0
    @State private var repository: ProjectRepositoryInfo?
    @State private var hasDiscardableChanges = false
    @State private var workspaceRoot: String?
    @State private var dragStartHeight: Double?

    private struct MetadataRequest: Equatable {
        let path: String
        let revision: Int
        let recheck: Int
    }

    private var matchingServers: [DevServer] {
        DevServerProjectMatcher.matchingServers(detection.servers, for: project, allProjects: service.projects)
    }

    private var runtime: ProjectRuntimeSummary {
        ProjectRuntimeSummary(project: project, server: server, matchingServers: matchingServers)
    }

    private var busy: Bool {
        project.transitionState != .idle || service.projectsWithPendingOperations.contains(project.id)
    }

    private var canDiscard: Bool { pathExists && repository != nil && hasDiscardableChanges && !busy }

    private var relatedInstances: [ChromeInstance] {
        chrome.instances.filter { $0.belongs(to: project, server: server) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ProjectContextStrip(
                runtime: runtime,
                workspaceRoot: workspaceRoot,
                repository: repository,
                pathExists: pathExists,
                busy: busy,
                instances: relatedInstances,
                weChatInstalled: weChatInstalled,
                browserLaunchService: browserLaunchService,
                switchMode: { mode in perform { await service.switchStartupMode(for: project, to: mode) } },
                switchBranch: { branch in
                    perform { await service.switchBranch(at: project.path, to: branch, autoStart: project.type == .devServer) }
                },
                closeInstance: closeInstance,
                onError: onError
            )
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)

            GeometryReader { proxy in
                let maxDrawerHeight = max(180, proxy.size.height * 0.68)
                let clampedHeight = min(max(drawerHeight, 140), maxDrawerHeight)
                let currentTerminalHeight = terminalHeight(total: proxy.size.height, clamped: clampedHeight)
                let diffHeight = max(1, proxy.size.height - (drawerMode == .maximized ? clampedHeight : currentTerminalHeight))
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        if pathExists {
                            ProjectDiffView(
                                project: project,
                                refreshRevision: refreshRevision + manualRecheck,
                                busy: busy,
                                canDiscardWorkspace: canDiscard,
                                discardWorkspace: {
                                    perform {
                                        let result = await service.discardChanges(at: project.path)
                                        service.refreshProjectStatusAsync(at: project.path)
                                        return result
                                    }
                                }
                            )
                            .frame(width: proxy.size.width, height: diffHeight)
                        } else {
                            ContentUnavailableView {
                                Label("项目路径不存在", systemImage: "exclamationmark.triangle.fill")
                            } description: {
                                Text("该目录可能已被移动、重命名或删除，无法启动服务或读取变更。")
                            } actions: {
                                HStack(spacing: 10) {
                                    Button("重新检查") {
                                        manualRecheck += 1
                                        service.refreshProjectStatusAsync(at: project.path)
                                    }
                                    .buttonStyle(.glass)
                                    .buttonBorderShape(.capsule)

                                    Button("移除项目", role: .destructive) {
                                        confirmRemoval = true
                                    }
                                    .buttonStyle(.glassProminent)
                                    .buttonBorderShape(.capsule)
                                    .tint(.red)
                                }
                            }
                            .frame(width: proxy.size.width, height: diffHeight)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .opacity(drawerMode == .maximized ? 0 : 1)
                    .disabled(drawerMode == .maximized)
                    .allowsHitTesting(drawerMode != .maximized)
                    .accessibilityHidden(drawerMode == .maximized)

                    ProjectTerminalView(
                        runtime: runtime,
                        pathExists: pathExists,
                        drawerMode: $drawerMode,
                        openTerminal: { openProjectTerminal(at: project.path, onError: onError) },
                        onDragHeight: { translationY in
                            let origin = dragStartHeight ?? clampedHeight
                            if dragStartHeight == nil { dragStartHeight = origin }
                            // Dragging upward produces negative translationY and increases drawer height.
                            drawerHeight = min(max(origin - translationY, 140), maxDrawerHeight)
                        },
                        onDragEnded: { dragStartHeight = nil }
                    )
                    .frame(width: proxy.size.width, height: currentTerminalHeight)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .toolbar {
            ProjectDetailToolbar(
                project: project,
                running: runtime.running,
                statusText: runtime.status,
                busy: busy,
                pathExists: pathExists,
                canOpenBrowser: server != nil,
                serverPort: server?.port,
                browserLaunchService: browserLaunchService,
                start: {
                    if drawerMode == .collapsed {
                        withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .expanded }
                    }
                    perform { await service.replaceAndStartServer(for: project) }
                },
                stop: { perform { await service.stopServer(for: project) } },
                restart: {
                    if drawerMode == .collapsed {
                        withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .expanded }
                    }
                    perform { await service.restartServer(for: project) }
                },
                resetWatcher: { perform { await service.resetMiniAppFileWatching(for: project) } },
                remove: { confirmRemoval = true },
                openTerminal: { openProjectTerminal(at: project.path, onError: onError) },
                onError: onError
            )
        }
        .focusedSceneValue(\.terminalDrawerMode, $drawerMode)
        .task(id: MetadataRequest(path: project.path, revision: refreshRevision, recheck: manualRecheck)) {
            await readMetadata()
        }
        .task(id: MetadataRequest(path: project.path, revision: project.gitStatusRevision, recheck: manualRecheck)) {
            await refreshDiscardableStatus()
        }
        .task(id: pathExists) {
            await refreshDiscardableStatus()
        }
        .confirmationDialog("确定要移除项目吗？", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if case let .failure(error) = service.removeProject(project) { onError(error.localizedDescription) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(AppLocalizedFormat("项目 '%@' 将从列表中移除，但不会删除磁盘上的文件。", project.name))
        }
    }

    private func terminalHeight(total: CGFloat, clamped: CGFloat) -> CGFloat {
        switch drawerMode {
        case .collapsed: return 31
        case .expanded: return clamped
        case .maximized: return max(total, 1)
        }
    }

    private func refreshDiscardableStatus() async {
        hasDiscardableChanges = false
        guard pathExists, FileManager.default.fileExists(atPath: project.path), project.uncommittedFileCount > 0 else {
            return
        }
        do {
            let changes = try await GitService.shared.discardableChanges(at: project.path)
            if !Task.isCancelled { hasDiscardableChanges = !changes.isEmpty }
        } catch {
            if !Task.isCancelled, FileManager.default.fileExists(atPath: project.path) {
                onError(error.localizedDescription)
            }
        }
    }

    private func readMetadata() async {
        let exists = FileManager.default.fileExists(atPath: project.path)
        guard !Task.isCancelled else { return }
        pathExists = exists
        guard exists else {
            workspaceRoot = nil
            repository = nil
            return
        }
        let root = await Self.root(at: project.path)
        guard !Task.isCancelled else { return }
        workspaceRoot = root
        do {
            let info = try await GitService.shared.repositoryInfo(at: project.path)
            guard !Task.isCancelled else { return }
            repository = info
        } catch {
            guard !Task.isCancelled else { return }
            repository = nil
            onError(error.localizedDescription)
        }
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
