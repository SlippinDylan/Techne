//
//  ProjectService.swift
//  Relay
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation
import Observation

enum ProjectServiceStartupBehavior: Sendable {
    case restoreAndRefresh
    case restoreWithoutRefresh
    case empty
}

struct ProjectShutdownFailure: Equatable, Sendable {
    let projectName: String
    let message: String
}

@Observable
final class ProjectService {

    @MainActor var projects: [Project] = []
    @MainActor private(set) var loadOrMigrationError: ProjectServiceError?
    @MainActor private(set) var persistenceError: ProjectServiceError?
    @MainActor var isLoading = false
    @MainActor var isShuttingDown = false

    @ObservationIgnored var fullRefreshPending = false

    @ObservationIgnored var statusRequests: [UUID: UUID] = [:]
    @ObservationIgnored var refreshingProjectIDs: Set<UUID> = []
    @ObservationIgnored var pendingProjectRefreshes: Set<UUID> = []

    // MARK: - Dependencies

    typealias StatusSample = (branch: String?, fileCount: Int, isRunning: Bool)
    typealias StatusReader = @Sendable (String, Int32?) async -> StatusSample
    let readStatus: StatusReader
    let notifications: NotificationCenter
    let processService: ProcessService
    private let persistenceService: PersistenceService<Project>
    private let terminalPersistenceStore: ProjectTerminalPersistenceStore
    private let terminalSaveDebounceNanoseconds: UInt64
    private let logService: LogService
    let operationsManager: ProjectOperationsManager
    @ObservationIgnored lazy var processManager = ProcessManager(processService: processService, logService: logService) { [weak self] in
        self?.projects.map(\.path) ?? []
    }
    private let commandConfigService: CommandConfigService
    let weChatDevToolsService: WeChatDevToolsService

    @ObservationIgnored var gitMonitors: [GitWorkspaceMonitor.Location: GitWorkspaceMonitor] = [:]
    @ObservationIgnored var monitoredProjects: [GitWorkspaceMonitor.Location: [UUID]] = [:]
    var devServerDetectionTriggeredProjectIDs: Set<UUID> = []
    @MainActor var projectsWithPendingOperations: Set<UUID> = []
    @MainActor var activeRunIDs: [UUID: UUID] = [:]
    @ObservationIgnored private var dirtyTerminalProjectIDs: Set<UUID> = []
    @ObservationIgnored private var terminalBufferRevisions: [UUID: UInt64] = [:]
    @ObservationIgnored private var terminalSaveTasks: [UUID: Task<Void, Never>] = [:]

    // MARK: - Initialization

    @MainActor
    init(
        commandConfigService: CommandConfigService,
        processService: ProcessService = .shared,
        operationsManager: ProjectOperationsManager = ProjectOperationsManager(),
        weChatDevToolsService: WeChatDevToolsService = WeChatDevToolsService(),
        persistenceService: PersistenceService<Project> = PersistenceService(filename: "projects.json"),
        notifications: NotificationCenter = .default,
        logService: LogService = .shared,
        readStatus: @escaping StatusReader = BackgroundWorker.shared.getProjectStatus(path:pid:),
        startupBehavior: ProjectServiceStartupBehavior = .restoreAndRefresh,
        terminalPersistenceStore: ProjectTerminalPersistenceStore? = nil,
        terminalSaveDebounceNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.readStatus = readStatus
        self.logService = logService
        self.notifications = notifications
        self.commandConfigService = commandConfigService
        self.processService = processService
        self.operationsManager = operationsManager
        self.weChatDevToolsService = weChatDevToolsService
        self.persistenceService = persistenceService
        self.terminalPersistenceStore = terminalPersistenceStore
            ?? ProjectTerminalPersistenceStore(
                directoryURL: persistenceService.storageURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("terminals", isDirectory: true)
            )
        self.terminalSaveDebounceNanoseconds = terminalSaveDebounceNanoseconds
        applyStartupBehavior(startupBehavior)
    }

    // MARK: - Project Management (@MainActor)

    @MainActor
    func addProject(path: String, type: ProjectType, configId: UUID? = nil) -> Result<Project, ProjectServiceError> {
        let canonicalPath = ProjectPath.canonical(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalPath, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(.pathNotFound(canonicalPath))
        }
        if ProjectPersistenceMigration.isTemporaryProjectPath(canonicalPath) {
            return .failure(.invalidConfiguration(AppLocalized("error.project.temporary_directory")))
        }
        if projects.contains(where: { ProjectPath.canonical($0.path) == canonicalPath }) {
            return .failure(.projectAlreadyExists(canonicalPath))
        }
        let projectName = URL(fileURLWithPath: canonicalPath).lastPathComponent
        let project: Project
        if let configId {
            guard let commandConfig = commandConfigService.getConfig(by: configId) else {
                return .failure(.invalidConfiguration(AppLocalized("error.project.selected_command_configuration_not_found")))
            }
            project = ProjectCommandSnapshotResolver.makeProject(
                name: projectName,
                path: canonicalPath,
                type: type,
                commandConfigId: configId,
                legacyConfig: commandConfig
            )
        } else {
            switch ProjectCommandSnapshotResolver.analyzedSnapshot(for: type, path: canonicalPath) {
            case .success(let snapshot):
                project = ProjectCommandSnapshotResolver.makeProject(
                    name: projectName,
                    path: canonicalPath,
                    type: type,
                    snapshot: snapshot
                )
            case .failure(let error):
                return .failure(.invalidConfiguration(error.localizedDescription))
            }
        }
        if case .failure(let error) = persistProjects(projects + [project]) {
            return .failure(error)
        }

        bindTerminalBuffer(for: project)
        synchronizeMonitorsWithProjects()
        refreshProjectStatusAsync(at: canonicalPath)
        return .success(project)
    }

    @MainActor
    @discardableResult
    func removeProject(_ project: Project) -> Result<Void, ProjectServiceError> {
        let result = persistProjects(projects.filter { $0.id != project.id })
        guard case .success = result else { return result }
        terminalSaveTasks[project.id]?.cancel()
        terminalSaveTasks[project.id] = nil
        dirtyTerminalProjectIDs.remove(project.id)
        terminalBufferRevisions.removeValue(forKey: project.id)
        removePersistedTerminalOutput(for: project.id)
        processManager.cancelManagedExecution(for: project.id)
        activeRunIDs[project.id] = nil
        statusRequests[project.id] = nil
        pendingProjectRefreshes.remove(project.id)
        synchronizeMonitorsWithProjects()
        return .success(())
    }

    @MainActor
    func updateProject(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            let oldPath = projects[index].path
            var proposed = projects
            proposed[index] = project
            guard case .success = persistProjects(proposed) else { return }
            if oldPath != project.path { synchronizeMonitorsWithProjects() }
        }
    }

    @MainActor
    func replaceProjectsForImport(_ proposed: [Project], configs: [CommandConfig]? = nil) throws {
        if let loadOrMigrationError { throw loadOrMigrationError }
        let proposedConfigs = configs ?? commandConfigService.configs
        guard Set(proposed.map(\.id)).count == proposed.count,
              Set(proposedConfigs.map(\.id)).count == proposedConfigs.count else {
            throw ProjectServiceError.invalidConfiguration(AppLocalized("error.backup.duplicate_id"))
        }
        let migrated = ProjectPersistenceMigration.migrate(projects: proposed, commandConfigs: proposedConfigs)
        try applyMigration(migrated)
        bindTerminalBuffers()
        synchronizeMonitorsWithProjects()
        refreshAll()
    }

    private func applyMigration(_ migrated: ProjectPersistenceMigrationResult) throws(ProjectServiceError) {
        let changed = ProjectPersistenceMigration.projectsChanged(from: projects, to: migrated.projects)
        do throws(ProjectServiceError) {
            try commandConfigService.applyImportedConfigs(migrated.commandConfigs, projectsChanged: changed) { () throws(ProjectServiceError) in
                if changed { try persistProjects(migrated.projects).get() }
            }
        } catch {
            persistenceError = error
            if commandConfigService.recoveryError != nil { loadOrMigrationError = error }
            throw error
        }
    }

    @MainActor
    func mergeImportedProjects(_ imported: [Project], configs: [CommandConfig]) throws {
        let mergedConfigs = BackupService.mergeConfigs(existing: commandConfigService.configs, incoming: configs)
        try replaceProjectsForImport(BackupService.mergeProjects(existing: projects, incoming: imported), configs: mergedConfigs)
    }

    func getCategoryName(for type: ProjectType) -> String {
        type == .devServer ? AppLocalized("log.category.development_project") : AppLocalized("log.category.mini_program")
    }

    @MainActor
    private func applyStartupBehavior(_ startupBehavior: ProjectServiceStartupBehavior) {
        switch startupBehavior {
        case .restoreAndRefresh:
            loadProjects(shouldRefresh: true)
        case .restoreWithoutRefresh:
            loadProjects(shouldRefresh: false)
        case .empty:
            projects = []
            isLoading = false
        }
    }

    @MainActor
    private func loadProjects(shouldRefresh: Bool) {
        do throws(ProjectServiceError) {
            let loaded = try persistenceService.load()
            projects = loaded
            if let error = commandConfigService.loadOrRecoveryError { throw error }
            let migrated = ProjectPersistenceMigration.migrate(projects: loaded, commandConfigs: commandConfigService.configs)
            if migrated.didChange { try applyMigration(migrated) }
        } catch {
            loadOrMigrationError = error
            persistenceError = error
            logService.error(error.localizedDescription)
        }
        restoreAndBindTerminalBuffers()
        synchronizeMonitorsWithProjects()
        if shouldRefresh { refreshAll() }
    }

    @MainActor
    @discardableResult
    func saveProjects() -> Result<Void, ProjectServiceError> {
        persistProjects(projects)
    }

    private func persistProjects(_ proposed: [Project]) -> Result<Void, ProjectServiceError> {
        if let error = loadOrMigrationError ?? commandConfigService.loadOrRecoveryError {
            persistenceError = error
            return .failure(error)
        }
        let result = persistenceService.save(proposed)
        switch result {
        case .success:
            persistenceError = nil
            projects = proposed
        case .failure(let error):
            persistenceError = error
            logService.error(error.localizedDescription)
        }
        return result
    }

    func cleanCommand(for project: Project) -> String {
        let trimmedCommand = project.cleanCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedCommand.isEmpty ? AppConfig.Git.cacheCleanCommand : trimmedCommand
    }

    @MainActor
    func flushTerminalOutputs() {
        for task in terminalSaveTasks.values {
            task.cancel()
        }
        terminalSaveTasks.removeAll()

        let pendingProjectIDs = dirtyTerminalProjectIDs
        for projectID in pendingProjectIDs {
            if persistTerminalOutputSyncIfPresent(for: projectID) {
                terminalBufferRevisions[projectID, default: 0] &+= 1
                dirtyTerminalProjectIDs.remove(projectID)
            }
        }
        terminalPersistenceStore.flush()
    }

    @MainActor
    private func restoreAndBindTerminalBuffers() {
        for project in projects {
            do {
                if let saved = try terminalPersistenceStore.load(for: project.id) {
                    let restored = ProjectTerminalPersistenceStore.restoredDisplayText(
                        from: saved,
                        divider: AppLocalized("terminal.previous_session_divider")
                    )
                    project.terminalBuffer.replace(with: restored, notify: false)
                }
            } catch {
                logService.warning("Failed to restore terminal output for \(project.name): \(error.localizedDescription)")
            }
            bindTerminalBuffer(for: project)
        }
    }

    @MainActor
    private func bindTerminalBuffers() {
        for project in projects {
            bindTerminalBuffer(for: project)
        }
    }

    @MainActor
    private func bindTerminalBuffer(for project: Project) {
        let projectID = project.id
        project.terminalBuffer.onDidChange = { [weak self] in
            self?.handleTerminalBufferDidChange(for: projectID)
        }
    }

    @MainActor
    private func handleTerminalBufferDidChange(for projectID: UUID) {
        guard let project = projects.first(where: { $0.id == projectID }) else { return }

        terminalBufferRevisions[projectID, default: 0] &+= 1

        if project.terminalBuffer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            terminalSaveTasks[projectID]?.cancel()
            terminalSaveTasks[projectID] = nil
            if removePersistedTerminalOutput(for: projectID) {
                dirtyTerminalProjectIDs.remove(projectID)
            } else {
                // Keep dirty so shutdown retries deleting the stale snapshot if permissions recover.
                dirtyTerminalProjectIDs.insert(projectID)
            }
            return
        }

        dirtyTerminalProjectIDs.insert(projectID)
        // Throttle rather than resetting on every line so continuous output still snapshots periodically.
        guard terminalSaveTasks[projectID] == nil else { return }
        let debounce = terminalSaveDebounceNanoseconds
        terminalSaveTasks[projectID] = Task { @MainActor [weak self] in
            do {
                if debounce > 0 {
                    try await Task.sleep(nanoseconds: debounce)
                }
                guard let self, !Task.isCancelled else { return }
                self.terminalSaveTasks[projectID] = nil
                let revision = self.terminalBufferRevisions[projectID] ?? 0
                self.persistTerminalOutputAsyncIfPresent(for: projectID, revision: revision)
            } catch {
                return
            }
        }
    }

    @MainActor
    private func persistTerminalOutputAsyncIfPresent(for projectID: UUID, revision: UInt64) {
        guard let project = projects.first(where: { $0.id == projectID }) else { return }
        let projectName = project.name
        let logService = logService
        terminalPersistenceStore.saveAsync(project.terminalBuffer.text, for: projectID) { [weak self] error in
            Task { @MainActor in
                if let error {
                    logService.warning("Failed to save terminal output for \(projectName): \(error.localizedDescription)")
                    return
                }
                if self?.terminalBufferRevisions[projectID] == revision {
                    self?.dirtyTerminalProjectIDs.remove(projectID)
                }
            }
        }
    }

    @MainActor
    private func persistTerminalOutputSyncIfPresent(for projectID: UUID) -> Bool {
        guard let project = projects.first(where: { $0.id == projectID }) else { return true }
        do {
            try terminalPersistenceStore.save(project.terminalBuffer.text, for: projectID)
            return true
        } catch {
            logService.warning("Failed to save terminal output for \(project.name): \(error.localizedDescription)")
            return false
        }
    }

    @MainActor
    @discardableResult
    private func removePersistedTerminalOutput(for projectID: UUID) -> Bool {
        do {
            try terminalPersistenceStore.remove(for: projectID)
            return true
        } catch {
            logService.warning("Failed to remove terminal output for \(projectID): \(error.localizedDescription)")
            return false
        }
    }
}
