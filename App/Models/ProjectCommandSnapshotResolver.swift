import Foundation

nonisolated struct ProjectCommandSnapshotResolver {
    @MainActor static func makeProject(
        name: String,
        path: String,
        type: ProjectType,
        commandConfigId: UUID? = nil,
        legacyConfig: CommandConfig? = nil,
        fileManager: FileManager = .default
    ) -> Project {
        let snapshot = resolvedSnapshot(
            for: type,
            path: path,
            legacyConfig: legacyConfig,
            fileManager: fileManager
        )

        return makeProject(
            name: name,
            path: path,
            type: type,
            commandConfigId: commandConfigId,
            snapshot: snapshot
        )
    }

    @MainActor static func makeProject(
        name: String,
        path: String,
        type: ProjectType,
        commandConfigId: UUID? = nil,
        snapshot: ProjectCommandSnapshot
    ) -> Project {
        Project(
            name: name,
            path: path,
            type: type,
            startCommand: snapshot.startCommand,
            buildCommand: snapshot.buildCommand,
            cleanCommand: snapshot.cleanCommand,
            installCommand: snapshot.installCommand,
            stopCommand: snapshot.stopCommand,
            discardChangesCommand: snapshot.discardChangesCommand,
            commandProfileName: snapshot.commandProfileName,
            installStrategy: snapshot.installStrategy,
            runtimeKind: snapshot.runtimeKind,
            commandConfigId: commandConfigId,
            availableStartupModes: snapshot.startupModes,
            selectedStartupModeID: snapshot.selectedStartupModeID
        )
    }

    static func analyzedSnapshot(
        for type: ProjectType,
        path: String,
        fileManager: FileManager = .default
    ) -> Result<ProjectCommandSnapshot, ProjectAnalysisError> {
        PackageManifestAnalyzer.analyzedSnapshot(for: type, path: path, fileManager: fileManager)
    }

    static func resolvedSnapshot(
        for type: ProjectType,
        path: String,
        legacyConfig: CommandConfig? = nil,
        fileManager: FileManager = .default
    ) -> ProjectCommandSnapshot {
        let builtin = PackageManifestAnalyzer.builtinSnapshot(for: type, path: path, fileManager: fileManager)
        guard let legacyConfig else {
            return builtin
        }

        let legacy = snapshot(from: legacyConfig)
        let startupSnapshot = preferredStartupSnapshot(primary: legacy, fallback: builtin)
        return ProjectCommandSnapshot(
            startCommand: startupSnapshot.startCommand,
            startupModes: startupSnapshot.startupModes,
            selectedStartupModeID: startupSnapshot.selectedStartupModeID,
            buildCommand: preferredCommand(primary: legacy.buildCommand, fallback: builtin.buildCommand),
            cleanCommand: preferredCommand(primary: legacy.cleanCommand, fallback: builtin.cleanCommand),
            installCommand: preferredCommand(primary: legacy.installCommand, fallback: builtin.installCommand),
            stopCommand: preferredCommand(primary: legacy.stopCommand, fallback: builtin.stopCommand),
            discardChangesCommand: preferredCommand(primary: legacy.discardChangesCommand, fallback: builtin.discardChangesCommand),
            commandProfileName: preferredCommand(primary: legacy.commandProfileName, fallback: builtin.commandProfileName),
            installStrategy: builtin.installStrategy
        )
    }

    @MainActor static func backfillingMissingSnapshot(
        for project: Project,
        legacyConfig: CommandConfig? = nil,
        fileManager: FileManager = .default
    ) -> Project {
        guard !project.missingSnapshotFields.isEmpty || (project.hasLegacyConfigModes && legacyConfig != nil) else { return project }
        let snapshot = resolvedSnapshot(
            for: project.type,
            path: project.path,
            legacyConfig: legacyConfig,
            fileManager: fileManager
        )
        return project.backfillingMissingCommandSnapshot(from: snapshot)
    }

    private static func snapshot(from config: CommandConfig) -> ProjectCommandSnapshot {
        let startupMode = ProjectStartupMode(
            id: "default",
            displayName: "默认",
            startCommand: config.startCommand,
            source: .commandConfig
        )
        return ProjectCommandSnapshot(
            startCommand: config.startCommand,
            startupModes: [startupMode],
            selectedStartupModeID: startupMode.id,
            buildCommand: config.buildCommand,
            cleanCommand: config.cleanCommand,
            installCommand: config.installCommand,
            stopCommand: config.stopCommand,
            discardChangesCommand: config.discardChangesCommand,
            commandProfileName: config.name,
            installStrategy: .ifMissing
        )
    }

    private static func preferredCommand(primary: String, fallback: String) -> String {
        let trimmedPrimary = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedPrimary.isEmpty ? fallback : trimmedPrimary
    }

    private static func preferredStartupSnapshot(
        primary: ProjectCommandSnapshot,
        fallback: ProjectCommandSnapshot
    ) -> ProjectCommandSnapshot {
        let trimmedPrimaryStartCommand = primary.startCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedPrimaryStartCommand.isEmpty ? fallback : primary
    }
}
