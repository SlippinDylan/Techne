import Foundation

extension ProjectService {
    func reopenNativeMiniApp(_ project: Project) async -> Result<Void, ProjectServiceError> {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        let wasRunning = projects[index].isRunning
        projects[index].transitionState = .stopping
        let closeResult = await weChatDevToolsService.closeProject(at: projects[index].path)
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        if case .failure(let error) = closeResult {
            projects[index].transitionState = .idle
            appendSystemTerminalMessage(
                AppLocalizedFormat("terminal.wechat.close_project_failed", error.localizedDescription),
                for: project.id
            )
            return .failure(.processStopFailed(error.localizedDescription))
        }

        projects[index].isRunning = false
        guard isShuttingDown == false else {
            projects[index].transitionState = .idle
            return .failure(.processStartFailed(AppLocalized("退出 Techne")))
        }
        if wasRunning {
            appendSystemTerminalMessage(AppLocalized("terminal.project.restarting"), for: project.id)
        }
        return await openNativeMiniApp(projects[index])
    }

    @MainActor
    func resetMiniAppFileWatching(for project: Project) async -> Result<Void, ProjectServiceError> {
        guard project.type == .miniApp else {
            return .failure(.invalidConfiguration(AppLocalized("error.project.file_watching_requires_mini_program")))
        }

        appendSystemTerminalMessage(AppLocalized("terminal.wechat.rebuilding_file_watching"), for: project.id)
        let result = await weChatDevToolsService.resetFileWatching(for: project.path)
        guard projects.contains(where: { $0.id == project.id }) else { return .failure(.pathNotFound(project.path)) }
        switch result {
        case .success(let output):
            if output.isEmpty == false {
                appendTerminalOutput("\(output)\n", for: project.id)
            }
            appendSystemTerminalMessage(AppLocalized("terminal.wechat.file_watching_rebuilt"), for: project.id)
            return .success(())
        case .failure(let error):
            appendSystemTerminalMessage(AppLocalizedFormat("terminal.wechat.file_watching_rebuild_failed", error.localizedDescription), for: project.id)
            return .failure(.processStartFailed(error.localizedDescription))
        }
    }

    @MainActor
    func openNativeMiniApp(_ project: Project) async -> Result<Void, ProjectServiceError> {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        projects[index].transitionState = .starting
        appendSystemTerminalMessage(AppLocalized("terminal.wechat.opening_native_mini_program"), for: project.id)

        let result = await weChatDevToolsService.openProject(at: project.path)
        guard let currentIndex = projects.firstIndex(where: { $0.id == project.id }) else { return .failure(.pathNotFound(project.path)) }
        projects[currentIndex].transitionState = .idle
        switch result {
        case .success(let output):
            projects[currentIndex].isRunning = true
            if output.isEmpty == false {
                appendTerminalOutput("\(output)\n", for: project.id)
            }
            appendSystemTerminalMessage(AppLocalized("terminal.wechat.project_opened"), for: project.id)
            return .success(())
        case .failure(let error):
            projects[currentIndex].isRunning = false
            appendSystemTerminalMessage(AppLocalizedFormat("terminal.wechat.open_project_failed", error.localizedDescription), for: project.id)
            return .failure(.processStartFailed(error.localizedDescription))
        }
    }

    @MainActor
    func closeNativeMiniApp(_ project: Project) async -> Result<Void, ProjectServiceError> {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        projects[index].transitionState = .stopping
        appendSystemTerminalMessage(AppLocalized("terminal.wechat.closing_project"), for: project.id)
        let result = await weChatDevToolsService.closeProject(at: project.path)
        guard let currentIndex = projects.firstIndex(where: { $0.id == project.id }) else {
            return .failure(.pathNotFound(project.path))
        }
        projects[currentIndex].transitionState = .idle
        switch result {
        case .success(let output):
            projects[currentIndex].isRunning = false
            if output.isEmpty == false {
                appendTerminalOutput("\(output)\n", for: project.id)
            }
            appendSystemTerminalMessage(AppLocalized("terminal.wechat.project_closed"), for: project.id)
            return .success(())
        case .failure(let error):
            appendSystemTerminalMessage(AppLocalizedFormat("terminal.wechat.close_project_failed", error.localizedDescription), for: project.id)
            return .failure(.processStopFailed(error.localizedDescription))
        }
    }
}
