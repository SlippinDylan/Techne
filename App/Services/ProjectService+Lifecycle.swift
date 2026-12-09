import Foundation

extension ProjectService {
    @MainActor
    func startServer(for project: Project) async -> Result<Void, ProjectServiceError> {
        await withExclusiveOperation(for: project.id) { await startUnlocked(for: project) }
    }

    func startUnlocked(for project: Project) async -> Result<Void, ProjectServiceError> {
        guard !isShuttingDown else {
            return .failure(.processStartFailed(AppLocalized("退出 Relay")))
        }
        guard let current = projects.first(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        if current.runtimeKind == .weChatNative { return await openNativeMiniApp(current) }
        return startProjectThroughCoordinator(for: current, category: getCategoryName(for: current.type))
    }

    @MainActor
    func stopServer(for project: Project) async -> Result<Void, ProjectServiceError> {
        await withExclusiveOperation(for: project.id) { await stopUnlocked(for: project) }
    }

    func stopUnlocked(for project: Project) async -> Result<Void, ProjectServiceError> {
        guard projects.contains(where: { $0.id == project.id }) else { return .failure(.pathNotFound(project.path)) }
        if project.runtimeKind == .weChatNative {
            return await closeNativeMiniApp(project)
        }
        let category = getCategoryName(for: project.type)
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx].transitionState = .stopping
        }
        switch project.type {
        case .devServer: return await stopDevServerWithoutOutput(for: project)
        case .miniApp: return await stopDevServerWithOutput(for: project, category: category)
        }
    }

    @MainActor
    func restartServer(for project: Project) async -> Result<Void, ProjectServiceError> {
        await replaceAndStartServer(for: project)
    }

    @MainActor
    func replaceAndStartServer(for project: Project) async -> Result<Void, ProjectServiceError> {
        await withExclusiveOperation(for: project.id) { await replaceAndStartUnlocked(for: project) }
    }

    private func replaceAndStartUnlocked(for project: Project) async -> Result<Void, ProjectServiceError> {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        guard isShuttingDown == false else {
            return .failure(.processStartFailed(AppLocalized("退出 Relay")))
        }
        guard projects[index].transitionState == .idle else {
            return .failure(.processStartFailed(AppLocalized("error.process.managed_process_already_running")))
        }

        if projects[index].runtimeKind == .weChatNative {
            return await reopenNativeMiniApp(projects[index])
        }

        projects[index].transitionState = .stopping
        let stopResult = await processManager.stopAllExistingProjectProcesses(for: projects[index])
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        let stoppedExistingProcesses: Bool
        switch stopResult {
        case .failure(let error):
            projects[index].transitionState = .idle
            appendSystemTerminalMessage(
                AppLocalizedFormat("terminal.project.development_service_stop_failed", error.localizedDescription),
                for: project.id
            )
            return .failure(error)
        case .success(let outcome):
            stoppedExistingProcesses = outcome == .stopped
        }

        activeRunIDs[project.id] = nil
        projects[index].recordShellProcess(pid: nil)
        projects[index].transitionState = .idle
        guard isShuttingDown == false else {
            return .failure(.processStartFailed(AppLocalized("退出 Relay")))
        }
        if stoppedExistingProcesses {
            appendSystemTerminalMessage(AppLocalized("terminal.project.restarting"), for: project.id)
        }
        return await startUnlocked(for: projects[index])
    }

    @MainActor
    func shutdownAllProjects() async -> [ProjectShutdownFailure] {
        defer { flushTerminalOutputs() }
        let busy = projects.filter { projectsWithPendingOperations.contains($0.id) }
        if !busy.isEmpty {
            return busy.map { ProjectShutdownFailure(projectName: $0.name, message: AppLocalized("error.project.operation_in_progress")) }
        }
        isShuttingDown = true
        let projectsToStop = projects
        let hasShellProjects = projectsToStop.contains { $0.runtimeKind == .shell }
        let processSnapshots = hasShellProjects
            ? await processService.processSnapshots()
            : []
        var failures: [ProjectShutdownFailure] = []

        for project in projectsToStop {
            guard project.runtimeKind != .weChatNative, projects.contains(where: { $0.id == project.id }) else { continue }
            let result = await processManager.stopAllExistingProjectProcesses(
                for: project, using: processSnapshots
            )

            guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
                continue
            }
            projects[index].transitionState = .idle

            switch result {
            case .success:
                activeRunIDs[project.id] = nil
                projects[index].recordShellProcess(pid: nil)
            case .failure(let error):
                failures.append(
                    ProjectShutdownFailure(
                        projectName: project.name,
                        message: error.localizedDescription
                    )
                )
            }
        }

        if failures.isEmpty == false {
            isShuttingDown = false
        }
        return failures
    }
}
