import Foundation

extension ProjectService {
    @MainActor
    func startProjectThroughCoordinator(
        for project: Project,
        category: String
    ) -> Result<Void, ProjectServiceError> {
        let runID = UUID()
        let plan = ProjectStartupCoordinator.makePlan(
            for: project,
            fallbackCleanCommand: cleanCommand(for: project)
        )
        let result = processManager.startProject(
            for: project,
            category: category,
            plan: plan,
            onStart: { [weak self] pid in
                Self.performStartupUpdate(on: self) { service in
                    guard service.activeRunIDs[project.id] == runID else { return }
                    service.handleProjectProcessStart(for: project, pid: pid)
                }
            },
            onEvent: { [weak self] event in
                Self.performStartupUpdate(on: self) { service in
                    guard service.activeRunIDs[project.id] == runID else { return }
                    service.handleProjectStartupEvent(
                        event,
                        for: project,
                        dependencyFingerprint: plan.dependencyFingerprint
                    )
                }
            },
            onCompletion: { [weak self] completion in
                Self.performStartupUpdate(on: self) { service in
                    guard service.activeRunIDs[project.id] == runID else { return }
                    service.handleProjectStartupCompletion(completion, for: project.id)
                    service.activeRunIDs[project.id] = nil
                }
            }
        ) { [weak self] projectID, output in
            Self.performStartupUpdate(on: self) { service in
                guard service.activeRunIDs[project.id] == runID else { return }
                service.appendTerminalOutput(output, for: projectID)
                if ProjectStartupCoordinator.containsStartPhaseMessage(output) {
                    service.handleProjectStartupEvent(
                        .phaseStarted(.start),
                        for: project,
                        dependencyFingerprint: plan.dependencyFingerprint
                    )
                }
            }
        }
        if case .success = result {
            activeRunIDs[project.id] = runID
            applyInitialStartupState(for: project.id, shouldInstallDependencies: plan.shouldInstallDependencies)
        }
        return result
    }

    private nonisolated static func performStartupUpdate(
        on service: ProjectService?,
        _ update: @escaping @MainActor (ProjectService) -> Void
    ) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                guard let service else { return }
                update(service)
            }
            return
        }

        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                guard let service else { return }
                update(service)
            }
        }
    }

    @MainActor
    func stopDevServerWithoutOutput(for project: Project) async -> Result<Void, ProjectServiceError> {
        appendSystemTerminalMessage(AppLocalized("terminal.project.stopping_development_service"), for: project.id)

        let result = await processManager.stopDevServer(
            for: project,
            category: getCategoryName(for: project.type)
        ) { [weak self] projectID, output in
            Self.performStartupUpdate(on: self) { service in
                service.appendTerminalOutput(output, for: projectID)
            }
        }

        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        projects[index].transitionState = .idle
        switch result {
        case .success:
            resetProjectStartupState(at: index)
            appendSystemTerminalMessage(AppLocalized("terminal.project.development_service_stopped"), for: project.id)
            notifyDevServerStopped(project)
        case .failure(let error):
            appendSystemTerminalMessage(AppLocalizedFormat("terminal.project.development_service_stop_failed", error.localizedDescription), for: project.id)
        }
        return result
    }

    @MainActor
    func stopDevServerWithOutput(for project: Project, category: String) async -> Result<Void, ProjectServiceError> {
        let result = await processManager.stopDevServer(for: project, category: category) { [weak self] pid, output in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let idx = self.projects.firstIndex(where: { $0.id == pid }) {
                    self.projects[idx].terminalBuffer.append(output)
                }
            }
        }
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        if case .success = result { resetProjectStartupState(at: index) }
        projects[index].transitionState = .idle
        return result
    }

    @MainActor
    private func applyInitialStartupState(for projectID: UUID, shouldInstallDependencies: Bool) {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }
        devServerDetectionTriggeredProjectIDs.remove(projectID)
        projects[index].transitionState = shouldInstallDependencies ? .installing : .starting
    }

    @MainActor
    private func handleProjectProcessStart(
        for project: Project,
        pid: Int32
    ) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }

        projects[index].recordShellProcess(pid: pid)
    }

    @MainActor
    func handleProjectStartupEvent(
        _ event: ProjectStartupEvent,
        for project: Project,
        dependencyFingerprint: String?
    ) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        if projects[index].transitionState == .stopping,
           event != .dependenciesInstalled {
            return
        }

        switch event {
        case .phaseStarted(.install):
            if projects[index].transitionState != .idle {
                projects[index].transitionState = .installing
            }
        case .phaseStarted(.clean):
            break
        case .phaseStarted(.start):
            if projects[index].preparedDependencyFingerprint == nil,
               let dependencyFingerprint {
                projects[index].preparedDependencyFingerprint = dependencyFingerprint
                saveProjects()
            }
            // A listener scan may confirm readiness before the buffered start marker arrives.
            if projects[index].transitionState != .idle {
                projects[index].transitionState = project.type == .devServer ? .starting : .idle
            }
        case .dependenciesInstalled:
            if let dependencyFingerprint,
               projects[index].preparedDependencyFingerprint != dependencyFingerprint {
                projects[index].preparedDependencyFingerprint = dependencyFingerprint
                saveProjects()
            }
        case .startCommandStarted(let pid):
            // onStart recorded the shell first. A different live PID was discovered afterwards.
            if projects[index].isRunning, let currentPID = projects[index].runningProcessPID, currentPID != pid { return }
            projects[index].recordShellProcess(pid: pid)
            postDevServerDetectionIfNeeded(for: project.id, path: project.path, pid: pid)
        }
    }

    @MainActor
    private func postDevServerDetectionIfNeeded(for projectID: UUID, path: String, pid: Int32) {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }
        guard projects[index].type == .devServer else { return }
        guard devServerDetectionTriggeredProjectIDs.contains(projectID) == false else { return }

        devServerDetectionTriggeredProjectIDs.insert(projectID)
        notifications.post(
            name: .devServerProcessStarted,
            object: nil,
            userInfo: ["pid": pid, "path": path]
        )
    }

    @MainActor
    func clearDevServerDetectionTrigger(for projectID: UUID) {
        devServerDetectionTriggeredProjectIDs.remove(projectID)
    }

    @MainActor
    func resetProjectStartupState(at index: Int) {
        let projectID = projects[index].id
        clearDevServerDetectionTrigger(for: projectID)
        projects[index].recordShellProcess(pid: nil)
        projects[index].transitionState = .idle
    }

    @MainActor
    func appendTerminalOutput(_ output: String, for projectID: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }

        projects[index].terminalBuffer.append(output)
    }

    @MainActor
    func appendSystemTerminalMessage(_ message: String, for projectID: UUID) {
        appendTerminalOutput(AppLocalizedFormat("terminal.system_message", message), for: projectID)
    }

    @MainActor
    private func handleProjectStartupCompletion(_ completion: ProjectStartupCompletion, for projectID: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { return }

        let project = projects[index]
        if project.type == .devServer && project.runtimeKind == .shell {
            resetProjectStartupState(at: index)
            notifyDevServerStopped(project)
            return
        }

        switch completion {
        case .exited(let exitCode):
            if exitCode != 0 || projects[index].transitionState != .idle {
                resetProjectStartupState(at: index)
            } else {
                clearDevServerDetectionTrigger(for: projectID)
            }
        case .executionFailed:
            resetProjectStartupState(at: index)
        }
    }

    private func notifyDevServerStopped(_ project: Project) {
        notifications.post(name: .devServerStopped, object: self,
                           userInfo: ["path": project.path, "managedPaths": projects.map(\.path)])
    }
}
