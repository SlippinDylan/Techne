import Foundation

extension ProjectService {
    // MARK: - Git & Process Logic

    @MainActor
    func discardChanges(at path: String) async -> Result<Void, ProjectServiceError> {
        guard let project = projects.first(where: { $0.path == path }) else { return .failure(.pathNotFound(path)) }
        guard project.transitionState == .idle else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.operation_in_progress")))
        }
        return await withExclusiveOperation(for: project.id) {
            await operationsManager.discardChanges(at: path, projectName: project.name, category: getCategoryName(for: project.type))
        }
    }

    func discardFile(_ file: DiffFile, in snapshot: GitDiffSnapshot, for project: Project) async -> Result<Void, ProjectServiceError> {
        guard let current = projects.first(where: { $0.id == project.id && $0.path == project.path }) else {
            return .failure(.pathNotFound(project.path))
        }
        guard current.transitionState == .idle else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.operation_in_progress")))
        }
        return await withExclusiveOperation(for: project.id) {
            defer { refreshProjectStatusAsync(at: project.path) }
            do {
                try await GitDiffService().discardFile(file, in: snapshot, project: project.path)
                return .success(())
            } catch {
                return .failure(.gitOperationFailed(operation: AppLocalized("diff.discard_file"), reason: error.localizedDescription))
            }
        }
    }

    @MainActor
    func switchBranch(at path: String, to branch: String, autoStart: Bool = true) async -> Result<Void, ProjectServiceError> {
        guard let project = projects.first(where: { $0.path == path }) else { return .failure(.pathNotFound(path)) }
        guard project.transitionState == .idle else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.operation_in_progress")))
        }
        return await withExclusiveOperation(for: project.id) {
            await switchBranchUnlocked(project, to: branch, autoStart: autoStart)
        }
    }

    private func switchBranchUnlocked(_ project: Project, to branch: String, autoStart: Bool) async -> Result<Void, ProjectServiceError> {
        let path = project.path
        func index() -> Int? { projects.firstIndex { $0.id == project.id } }
        return await operationsManager.switchBranch(
            at: path, to: branch, projectName: project.name, category: getCategoryName(for: project.type),
            cleanCommand: project.cleanCommand,
            isCurrent: { index() != nil },
            stopProcess: {
                guard let index = index() else { return .failure(.pathNotFound(path)) }
                let current = projects[index]
                if current.runtimeKind == .weChatNative {
                    return current.isRunning ? await closeNativeMiniApp(current).map { true } : .success(false)
                }
                let result = await processManager.stopAllExistingProjectProcesses(for: current)
                guard let index = projects.firstIndex(where: { $0.id == current.id }) else { return .failure(.pathNotFound(path)) }
                switch result {
                case .failure(let error): return .failure(error)
                case .success(.notFound) where current.isRunning:
                    return .failure(.processStopFailed(AppLocalized("error.process.no_matching_project_process")))
                case .success(let outcome):
                    activeRunIDs[current.id] = nil
                    resetProjectStartupState(at: index)
                    return .success(outcome == .stopped)
                }
            },
            startProcess: {
                guard let index = index() else { return .failure(.pathNotFound(path)) }
                return await startUnlocked(for: projects[index])
            },
            autoStart: autoStart,
            onBranchChanged: {
                guard let index = index() else { return .failure(.pathNotFound(path)) }
                projects[index].currentBranch = branch
                return saveProjects()
            },
            onStatusUpdate: { count in
                if let index = index() { projects[index].uncommittedFileCount = count }
            }
        )
    }

    func withExclusiveOperation(
        for id: UUID, _ operation: () async -> Result<Void, ProjectServiceError>
    ) async -> Result<Void, ProjectServiceError> {
        guard !isShuttingDown, projectsWithPendingOperations.insert(id).inserted else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.operation_in_progress")))
        }
        defer { projectsWithPendingOperations.remove(id) }
        return await operation()
    }

    @MainActor
    func switchStartupMode(for project: Project, to modeID: String) async -> Result<Void, ProjectServiceError> {
        await withExclusiveOperation(for: project.id) { await switchModeUnlocked(for: project, to: modeID) }
    }

    private func switchModeUnlocked(for project: Project, to modeID: String) async -> Result<Void, ProjectServiceError> {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        guard projects[index].availableStartupModes.contains(where: { $0.id == modeID }) else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.invalid_startup_mode")))
        }

        let current = projects[index]
        let wasRunning = current.isRunning || current.runningProcessPID != nil
        if wasRunning {
            let result = await stopUnlocked(for: current)
            if case .failure = result { return result }
        }
        guard let currentIndex = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        let stopped = projects[currentIndex]
        projects[currentIndex].selectStartupMode(id: modeID)
        let updatedProject = projects[currentIndex]
        if case .failure(let error) = saveProjects() {
            projects[currentIndex] = stopped
            return .failure(error)
        }
        appendSystemTerminalMessage(
            AppLocalizedFormat("terminal.project.startup_mode_changed", updatedProject.selectedStartupMode?.displayTitle ?? AppLocalized("startup_mode.default")),
            for: project.id
        )
        return wasRunning ? await startUnlocked(for: updatedProject) : .success(())
    }
}
