//
//  ProcessManager.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation

enum ProjectStartupCompletion: Sendable, Equatable {
    case exited(exitCode: Int32)
    case executionFailed(description: String)
}

/// 进程管理器
/// 统一管理项目进程的启动、停止和监控
@MainActor
class ProcessManager {
    private struct ManagedExecution {
        let runID: UUID
        let group: ManagedShellGroup
        let task: Task<Void, Never>
    }

    private let managedProjectPaths: @MainActor @Sendable () -> [String]
    private let processService: ProcessService
    private let logService: LogService
    private let terminalHandler = TerminalOutputHandler()
    private var managedExecutions: [UUID: ManagedExecution] = [:]

    init(processService: ProcessService = .shared, logService: LogService = .shared,
         managedProjectPaths: @escaping @MainActor @Sendable () -> [String]) {
        self.logService = logService
        self.managedProjectPaths = managedProjectPaths
        self.processService = processService
    }

    // MARK: - Process Control

    /// 启动开发服务器
    func startProject(
        for project: Project,
        category: String,
        plan: ProjectStartupPlan,
        onStart: @escaping @Sendable (Int32) -> Void,
        onEvent: @escaping @Sendable (ProjectStartupEvent) -> Void,
        onCompletion: @escaping @Sendable (ProjectStartupCompletion) -> Void,
        onOutputUpdate: @escaping @Sendable (UUID, String) -> Void
    ) -> Result<Void, ProjectServiceError> {
        guard managedExecutions[project.id] == nil else {
            return .failure(.processStartFailed(AppLocalized("error.process.managed_process_already_running")))
        }

        logService.info(AppLocalizedFormat("log.process.preparing_start", project.name), category: category)
        let logService = logService
        let terminalHandler = terminalHandler
        let startupOutputInterpreter = StartupOutputInterpreter()
        let startupStateTracker = StartupStateTracker()
        let runID = UUID()

        let group = ManagedShellGroup(projectPath: project.path, installDirectory: plan.installDirectory,
                                      managedProjectPaths: managedProjectPaths)
        let task = Task { [weak self] in
            @Sendable func publish(_ interpreted: StartupOutputInterpreter.Output) {
                let events = Self.normalizedStartupEvents(from: interpreted.events, visibleOutput: interpreted.visibleOutput)
                for event in events {
                    onEvent(event)
                    if case .phaseStarted(.start) = event, let pid = startupStateTracker.registerStartPhaseReached() {
                        onEvent(.startCommandStarted(pid: pid))
                    }
                }
                if !interpreted.logMessages.isEmpty {
                    Task { @MainActor in
                        for line in interpreted.logMessages { logService.info(line, category: project.name) }
                    }
                }
                if !interpreted.visibleOutput.isEmpty {
                    onOutputUpdate(project.id, interpreted.visibleOutput)
                }
            }

            do {
                for message in plan.messages {
                    logService.info(message, category: project.name)
                    onOutputUpdate(project.id, "\(message)\n")
                }

                onOutputUpdate(
                    project.id,
                    AppLocalizedFormat("terminal.process.starting_group", project.startCommand)
                )
                
                let result = try await ModernProcessExecutor.execute(
                    command: plan.shellScript,
                    in: URL(fileURLWithPath: project.path),
                    group: group,
                    onStart: { pid in
                        onStart(pid)
                        if startupStateTracker.registerProcessStart(pid: pid) {
                            onEvent(.startCommandStarted(pid: pid))
                        }
                    },
                    onOutput: { output in
                        publish(startupOutputInterpreter.consume(terminalHandler.stripANSICodes(output)))
                    }
                )
                publish(startupOutputInterpreter.consume(terminalHandler.stripANSICodes(result.finalOutput)))
                publish(startupOutputInterpreter.flush())

                onOutputUpdate(project.id, AppLocalizedFormat("terminal.process.exited", result.exitCode))
                onCompletion(.exited(exitCode: result.exitCode))
            } catch {
                publish(startupOutputInterpreter.flush())
                logService.error(AppLocalizedFormat("log.process.execution_failed", error.localizedDescription), category: category)
                onOutputUpdate(project.id, AppLocalizedFormat("terminal.process.start_failed", error.localizedDescription))
                onCompletion(.executionFailed(description: error.localizedDescription))
            }
            // Keep the identity for a retry if shutdown could not be verified.
            do {
                if try !group.isAlive() { self?.finishManagedExecution(projectID: project.id, runID: runID) }
            } catch { logService.error(error.localizedDescription, category: category) }
        }
        managedExecutions[project.id] = ManagedExecution(runID: runID, group: group, task: task)

        return .success(())
    }

    private func finishManagedExecution(projectID: UUID, runID: UUID) {
        guard managedExecutions[projectID]?.runID == runID else { return }
        managedExecutions[projectID] = nil
    }

    func cancelManagedExecution(for projectID: UUID) {
        managedExecutions[projectID]?.task.cancel()
    }

    private nonisolated static func normalizedStartupEvents(
        from events: [ProjectStartupEvent],
        visibleOutput: String
    ) -> [ProjectStartupEvent] {
        guard events.contains(.phaseStarted(.start)) == false,
              ProjectStartupCoordinator.containsStartPhaseMessage(visibleOutput) else {
            return events
        }

        return events + [.phaseStarted(.start)]
    }

    /// 停止开发服务器
    func stopDevServer(
        for project: Project,
        category: String,
        onOutputUpdate: @escaping @Sendable (UUID, String) -> Void
    ) async -> Result<Void, ProjectServiceError> {
        logService.info(AppLocalizedFormat("log.process.stopping", project.name), category: category)
        onOutputUpdate(project.id, AppLocalized("terminal.process.requesting_stop"))

        let stopResult = await stopAllExistingProjectProcesses(for: project)
        let result: Result<Void, ProjectServiceError>
        switch stopResult {
        case .success(.stopped):
            result = .success(())
        case .success(.notFound):
            result = .failure(.processStopFailed(AppLocalized("error.process.no_matching_project_process")))
        case .failure(let error):
            result = .failure(error)
        }

        if case .success = result {
            logService.success(AppLocalizedFormat("log.process.stopped", project.name), category: category)
        }

        return result
    }

    func stopAllExistingProjectProcesses(
        for project: Project,
        using snapshots: [ProjectProcessSnapshot]? = nil
    ) async -> Result<ProjectProcessStopOutcome, ProjectServiceError> {
        let stoppedManagedExecution: Bool
        if let managedExecution = managedExecutions[project.id] {
            managedExecution.task.cancel()
            await managedExecution.task.value
            do { try await managedExecution.group.stop() }
            catch { return .failure(.processStopFailed(error.localizedDescription)) }
            finishManagedExecution(projectID: project.id, runID: managedExecution.runID)
            stoppedManagedExecution = true
        } else {
            stoppedManagedExecution = false
        }

        let discoveredResult = await processService.stopAllProjectProcessesIfPresent(
            for: project,
            managedProjectPaths: managedProjectPaths() + [project.path],
            using: stoppedManagedExecution ? nil : snapshots
        )
        switch discoveredResult {
        case .success(.notFound) where stoppedManagedExecution:
            return .success(.stopped)
        default:
            return discoveredResult
        }
    }
}

private final class StartupStateTracker: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var shellPID: Int32?
    nonisolated(unsafe) private var startPhaseReached = false
    nonisolated(unsafe) private var emittedStartCommandStarted = false

    nonisolated
    func registerProcessStart(pid: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        shellPID = pid
        guard startPhaseReached, emittedStartCommandStarted == false else { return false }
        emittedStartCommandStarted = true
        return true
    }

    nonisolated
    func registerStartPhaseReached() -> Int32? {
        lock.lock()
        defer { lock.unlock() }

        startPhaseReached = true
        guard emittedStartCommandStarted == false, let shellPID else { return nil }
        emittedStartCommandStarted = true
        return shellPID
    }
}
