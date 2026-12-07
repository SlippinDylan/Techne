import Foundation

extension ProjectStartupMode {
    nonisolated static let defaultScriptIDs: Set<String> = ["dev", "dev:weapp", "dev:mp-weixin", "dev:mp", "serve:wx", "serve"]

    var displayTitle: String {
        if displayName == "默认", id == "default" || (source == .autoDetected && Self.defaultScriptIDs.contains(id)) {
            return AppLocalized("startup_mode.default")
        }
        return displayName
    }
}

extension Project {
    nonisolated struct CanonicalStartupConfiguration {
        let startCommand: String
        let availableStartupModes: [ProjectStartupMode]
        let selectedStartupModeID: String?
    }

    nonisolated private static func defaultStartupMode(
        for startCommand: String,
        source: ProjectStartupModeSource = .importedLegacy
    ) -> ProjectStartupMode {
        ProjectStartupMode(
            id: "default",
            displayName: "默认",
            startCommand: startCommand,
            source: source
        )
    }

    nonisolated static func resolvedStartupModes(
        _ startupModes: [ProjectStartupMode],
        fallbackStartCommand: String,
        preferredSource: ProjectStartupModeSource
    ) -> [ProjectStartupMode] {
        startupModes.isEmpty ? [defaultStartupMode(for: fallbackStartCommand, source: preferredSource)] : startupModes
    }

    nonisolated static func preferredStartupModeSource(
        commandConfigId: UUID?
    ) -> ProjectStartupModeSource {
        return commandConfigId == nil ? .importedLegacy : .commandConfig
    }

    nonisolated static func canonicalStartupConfiguration(
        startCommand: String,
        availableStartupModes: [ProjectStartupMode],
        selectedStartupModeID: String?,
        preferredSource: ProjectStartupModeSource
    ) -> CanonicalStartupConfiguration {
        let resolvedStartCommand = normalizedStartCommand(
            startCommand,
            availableStartupModes: availableStartupModes,
            selectedStartupModeID: selectedStartupModeID
        )

        if let matchingMode = availableStartupModes.first(where: { $0.startCommand == resolvedStartCommand }) {
            return CanonicalStartupConfiguration(
                startCommand: matchingMode.startCommand,
                availableStartupModes: availableStartupModes,
                selectedStartupModeID: matchingMode.id
            )
        }

        let fallbackMode = defaultStartupMode(for: resolvedStartCommand, source: preferredSource)
        return CanonicalStartupConfiguration(
            startCommand: fallbackMode.startCommand,
            availableStartupModes: [fallbackMode],
            selectedStartupModeID: fallbackMode.id
        )
    }

    nonisolated private static func normalizedStartCommand(
        _ startCommand: String,
        availableStartupModes: [ProjectStartupMode],
        selectedStartupModeID: String?
    ) -> String {
        let trimmedStartCommand = startCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedStartCommand.isEmpty == false {
            return startCommand
        }

        if let selectedStartupModeID,
           let selectedMode = availableStartupModes.first(where: { $0.id == selectedStartupModeID }) {
            return selectedMode.startCommand
        }

        return availableStartupModes.first?.startCommand ?? startCommand
    }
}

extension Project {
    var selectedStartupMode: ProjectStartupMode? {
        availableStartupModes.first(where: { $0.id == selectedStartupModeID })
    }

    mutating func selectStartupMode(id: String) {
        guard let mode = availableStartupModes.first(where: { $0.id == id }) else {
            return
        }
        selectedStartupModeID = mode.id
        startCommand = mode.startCommand
    }

    init(
        name: String,
        path: String,
        type: ProjectType,
        commandConfigId: UUID?,
        commandConfig: CommandConfig?
    ) {
        self = ProjectCommandSnapshotResolver.makeProject(
            name: name,
            path: path,
            type: type,
            commandConfigId: commandConfigId,
            legacyConfig: commandConfig
        )
    }
}
