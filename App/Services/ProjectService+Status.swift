import Foundation

extension ProjectService {

    func refreshAll() {
        guard !isLoading else {
            fullRefreshPending = true
            return
        }
        isLoading = true
        Task {
            repeat {
                fullRefreshPending = false
                let snapshot = projects
                let request = UUID()
                for project in snapshot { statusRequests[project.id] = request }
                let matches = await Self.detectRuntimes(for: snapshot, using: processService)
                for project in snapshot {
                    if fullRefreshPending { break }
                    if let pid = matches[project.id]?.representativePID,
                       let index = projects.firstIndex(where: { $0.id == project.id && $0.path == project.path }),
                       projects[index].acceptsRuntimeSample(from: project) {
                        // A discovered PID supersedes in-flight liveness checks against the old PID.
                        projects[index].recordShellProcess(pid: pid)
                    }
                    guard statusRequests[project.id] == request else { continue }
                    let status = await readStatus(project.path, project.runningProcessPID)
                    if !fullRefreshPending {
                        apply(status, to: project, request: request)
                    }
                }
            } while fullRefreshPending
            isLoading = false
        }
    }

    @concurrent
    private static func detectRuntimes(for projects: [Project], using service: ProcessService) async -> [UUID: ProjectRuntimeProcessMatch] {
        guard projects.contains(where: { $0.runtimeKind == .shell }) else { return [:] }
        return ProjectRuntimeProcessMatcher.reconcile(projects: projects, snapshots: await service.processSnapshots())
    }

    func refreshAllProjectsStatus() { refreshAll() }
    func refreshAllWorkingDirectoryStatus() { refreshAll() }
    func refreshAllProjectsStatusAsync() { refreshAll() }
    func refreshAllWorkingDirectoryStatusAsync() { refreshAll() }

    nonisolated func refreshProjectStatusAsync(at path: String) {
        Task(priority: .utility) { @MainActor in
            let ids = projects.filter { $0.path == path }.map(\.id)
            for id in ids { await refreshStatus(for: id) }
        }
    }

    func refreshStatus(for id: UUID) async {
        guard refreshingProjectIDs.insert(id).inserted else {
            pendingProjectRefreshes.insert(id)
            return
        }
        defer { refreshingProjectIDs.remove(id) }
        repeat {
            pendingProjectRefreshes.remove(id)
            guard let project = projects.first(where: { $0.id == id }) else { return }
            let request = UUID()
            statusRequests[id] = request
            let status = await readStatus(project.path, project.runningProcessPID)
            apply(status, to: project, request: request)
        } while pendingProjectRefreshes.contains(id)
    }

    private func apply(_ status: StatusSample, to snapshot: Project, request: UUID) {
        guard statusRequests[snapshot.id] == request else { return }
        statusRequests[snapshot.id] = nil
        guard let index = projects.firstIndex(where: { $0.id == snapshot.id && $0.path == snapshot.path }) else { return }
        // Staging a file can change discard eligibility without changing the repo-wide count.
        projects[index].gitStatusRevision += 1
        let branch = status.branch ?? ""
        if projects[index].currentBranch != branch { projects[index].currentBranch = branch }
        if projects[index].uncommittedFileCount != status.fileCount { projects[index].uncommittedFileCount = status.fileCount }
        guard projects[index].acceptsRuntimeSample(from: snapshot) else { return }
        let running = status.isRunning
        let pid = running ? snapshot.runningProcessPID : nil
        if projects[index].isRunning != running { projects[index].isRunning = running }
        if projects[index].runningProcessPID != pid { projects[index].runningProcessPID = pid }
    }

    // MARK: - Monitor Management

    @MainActor
    func synchronizeMonitorsWithProjects() {
        monitoredProjects = Dictionary(grouping: projects) { GitWorkspaceMonitor.Location(for: $0.path) }
            .mapValues { $0.map(\.id) }
        for location in gitMonitors.keys where monitoredProjects[location] == nil {
            gitMonitors.removeValue(forKey: location)?.stop()
        }
        for location in monitoredProjects.keys where gitMonitors[location] == nil {
            let monitor = GitWorkspaceMonitor(location: location) { [weak self] in
                Task { @MainActor in await self?.refreshMonitoredProjects(at: location) }
            }
            // A failed start must remain eligible for the next monitor synchronization.
            if monitor.start() { gitMonitors[location] = monitor }
        }
    }

    func refreshMonitoredProjects(at location: GitWorkspaceMonitor.Location) async {
        for id in monitoredProjects[location] ?? [] { await refreshStatus(for: id) }
    }

    @MainActor
    func reconcileDetectedDevServers(_ servers: [DevServer]) {
        let related = DevServerProjectMatcher.relatedServers(servers, projects: projects)
        for index in projects.indices where projects[index].type == .devServer && projects[index].runtimeKind == .shell {
            if let matchedServer = related[projects[index].id] {
                projects[index].recordShellProcess(pid: matchedServer.pid)

                if projects[index].transitionState == .installing || projects[index].transitionState == .starting {
                    projects[index].transitionState = .idle
                }
                clearDevServerDetectionTrigger(for: projects[index].id)
            } else if projects[index].transitionState == .stopping {
                projects[index].recordShellProcess(pid: nil)
                projects[index].transitionState = .idle
                clearDevServerDetectionTrigger(for: projects[index].id)
            }
        }
    }
}
