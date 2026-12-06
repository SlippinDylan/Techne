//
//  ProjectService.swift
//  Techne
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
    private let logService: LogService
    let operationsManager: ProjectOperationsManager
    @ObservationIgnored lazy var processManager = ProcessManager(processService: processService, logService: logService) { [weak self] in
        self?.projects.map(\.path) ?? []
    }
    private let commandConfigService: CommandConfigService
    let weChatDevToolsService: WeChatDevToolsService

    var gitMonitors: [String: GitWorkspaceMonitor] = [:]
    var devServerDetectionTriggeredProjectIDs: Set<UUID> = []
    @MainActor var projectsWithPendingOperations: Set<UUID> = []
    @MainActor var activeRunIDs: [UUID: UUID] = [:]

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
        startupBehavior: ProjectServiceStartupBehavior = .restoreAndRefresh
    ) {
        self.readStatus = readStatus
        self.logService = logService
        self.notifications = notifications
        self.commandConfigService = commandConfigService
        self.processService = processService
        self.operationsManager = operationsManager
        self.weChatDevToolsService = weChatDevToolsService
        self.persistenceService = persistenceService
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

        setupMonitor(for: project)
        refreshProjectStatusAsync(at: canonicalPath)
        return .success(project)
    }

    @MainActor
    @discardableResult
    func removeProject(_ project: Project) -> Result<Void, ProjectServiceError> {
        let result = persistProjects(projects.filter { $0.id != project.id })
        guard case .success = result else { return result }
        let path = project.path
        processManager.cancelManagedExecution(for: project.id)
        activeRunIDs[project.id] = nil
        statusRequests[project.id] = nil
        pendingProjectRefreshes.remove(project.id)
        if let monitor = gitMonitors[path] {
            monitor.stop()
        }
        gitMonitors.removeValue(forKey: path)
        return .success(())
    }

    @MainActor
    func updateProject(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            let oldPath = projects[index].path
            var proposed = projects
            proposed[index] = project
            guard case .success = persistProjects(proposed) else { return }
            if oldPath != project.path {
                if let monitor = gitMonitors[oldPath] {
                    monitor.stop()
                }
                gitMonitors.removeValue(forKey: oldPath)
                setupMonitor(for: project)
            }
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
}
