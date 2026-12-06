import Foundation

struct ProjectPersistenceMigrationResult: Sendable {
    let projects: [Project]
    let commandConfigs: [CommandConfig]
    let didChange: Bool
}

struct ProjectPersistenceMigration {
    static func migrate(
        projects: [Project],
        commandConfigs: [CommandConfig],
        fileManager: FileManager = .default
    ) -> ProjectPersistenceMigrationResult {
        let persistedProjects = projects.filter { !isTemporaryProjectPath($0.path) }
        let retainedConfigIDs = Set(persistedProjects.compactMap(\.commandConfigId))
        let retainedConfigs = commandConfigs.filter { !isGarbageSnapshotConfig($0, retainedConfigIDs: retainedConfigIDs) }
        let configsByID = Dictionary(uniqueKeysWithValues: retainedConfigs.map { ($0.id, $0) })
        let normalizedProjects = persistedProjects.map { project in
            ProjectCommandSnapshotResolver.backfillingMissingSnapshot(
                for: project,
                legacyConfig: project.commandConfigId.flatMap { configsByID[$0] },
                fileManager: fileManager
            )
        }

        let didChange = projectsChanged(from: projects, to: normalizedProjects) ||
            configsChanged(from: commandConfigs, to: retainedConfigs)
        return ProjectPersistenceMigrationResult(
            projects: normalizedProjects,
            commandConfigs: retainedConfigs,
            didChange: didChange
        )
    }

    static func isTemporaryProjectPath(_ path: String, fileManager: FileManager = .default) -> Bool {
        let normalizedPath = normalize(path)
        let temporaryRoot = fileManager.temporaryDirectory.standardizedFileURL.path

        return normalizedPath == temporaryRoot ||
            normalizedPath.hasPrefix(temporaryRoot + "/") ||
            normalizedPath.contains("/var/folders/") && normalizedPath.contains("/T/")
    }

    private static func isGarbageSnapshotConfig(_ config: CommandConfig, retainedConfigIDs: Set<UUID>) -> Bool {
        guard config.name.hasPrefix("Snapshot Config ") else {
            return false
        }

        return retainedConfigIDs.contains(config.id) == false
    }

    private static func normalize(_ path: String) -> String {
        ProjectPath.canonical(path)
    }

    static func projectsChanged(from original: [Project], to normalized: [Project]) -> Bool {
        guard original.count == normalized.count else {
            return true
        }

        return zip(original, normalized).contains { lhs, rhs in
            lhs.id != rhs.id ||
            lhs.name != rhs.name ||
            lhs.missingSnapshotFields != rhs.missingSnapshotFields ||
            lhs.currentBranch != rhs.currentBranch ||
            lhs.type != rhs.type ||
            lhs.addedDate != rhs.addedDate ||
            lhs.installStrategy != rhs.installStrategy ||
            lhs.path != rhs.path ||
            lhs.startCommand != rhs.startCommand ||
            lhs.buildCommand != rhs.buildCommand ||
            lhs.cleanCommand != rhs.cleanCommand ||
            lhs.installCommand != rhs.installCommand ||
            lhs.stopCommand != rhs.stopCommand ||
            lhs.discardChangesCommand != rhs.discardChangesCommand ||
            lhs.commandProfileName != rhs.commandProfileName ||
            lhs.preparedDependencyFingerprint != rhs.preparedDependencyFingerprint ||
            lhs.runtimeKind != rhs.runtimeKind ||
            lhs.commandConfigId != rhs.commandConfigId ||
            lhs.availableStartupModes != rhs.availableStartupModes ||
            lhs.selectedStartupModeID != rhs.selectedStartupModeID
        }
    }

    static func configsChanged(from original: [CommandConfig], to normalized: [CommandConfig]) -> Bool {
        guard original.count == normalized.count else {
            return true
        }

        return zip(original, normalized).contains { lhs, rhs in
            lhs.id != rhs.id ||
            lhs.name != rhs.name ||
            lhs.projectType != rhs.projectType ||
            lhs.startCommand != rhs.startCommand ||
            lhs.buildCommand != rhs.buildCommand ||
            lhs.cleanCommand != rhs.cleanCommand ||
            lhs.installCommand != rhs.installCommand ||
            lhs.stopCommand != rhs.stopCommand ||
            lhs.discardChangesCommand != rhs.discardChangesCommand
        }
    }
}
