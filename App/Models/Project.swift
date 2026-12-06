//
//  Project.swift
//  Techne
//
//  统一的项目模型 (Phase 4 适配版)
//

import Foundation

enum ProjectTransitionState: String, Sendable {
    case idle
    case installing
    case starting
    case stopping
}

enum InstallStrategy: String, Codable, Sendable {
    case never
    case ifMissing
    case always
}

enum ProjectRuntimeKind: String, Codable, Sendable {
    case shell
    case weChatNative
}

enum ProjectStartupModeSource: String, Codable, Sendable {
    case autoDetected
    case importedLegacy
    case commandConfig
}

struct ProjectStartupMode: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let startCommand: String
    let source: ProjectStartupModeSource
}

// MARK: - ProjectType Extension

extension ProjectType {
    /// 默认启动命令
    var defaultStartCommand: String {
        switch self {
        case .devServer:
            return "pnpm dev"
        case .miniApp:
            return "pnpm dev:mp"
        }
    }
}

/// 统一的项目模型
/// 显式标记为 Sendable 并自定义 Codable 实现以解除隐式 MainActor 隔离
struct Project: Identifiable, Codable, Equatable, Sendable {
    // MARK: - 持久化属性

    let id: UUID
    var name: String
    var path: String
    var type: ProjectType
    var currentBranch: String
    var startCommand: String
    var buildCommand: String
    var cleanCommand: String
    var installCommand: String
    var stopCommand: String
    var discardChangesCommand: String
    var commandProfileName: String?
    var installStrategy: InstallStrategy
    var preparedDependencyFingerprint: String?
    var runtimeKind: ProjectRuntimeKind
    var commandConfigId: UUID?
    var availableStartupModes: [ProjectStartupMode]
    var selectedStartupModeID: String?
    private(set) var missingSnapshotFields: Set<CodingKeys> = []
    let addedDate: Date

    // MARK: - 运行时状态（不持久化）

    // A lifecycle event supersedes runtime observations already in flight.
    private var runtimeGeneration = UUID()
    var isRunning: Bool = false
    var runningProcessPID: Int32? = nil
    var uncommittedFileCount: Int = 0
    var terminalOutput: String = ""
    var transitionState: ProjectTransitionState = .idle

    mutating func recordShellProcess(pid: Int32?) {
        runtimeGeneration = UUID()
        runningProcessPID = pid
        isRunning = pid != nil
    }

    func acceptsRuntimeSample(from snapshot: Project) -> Bool {
        runtimeKind == .shell && transitionState == .idle && runtimeGeneration == snapshot.runtimeGeneration
    }

    // MARK: - 初始化

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        type: ProjectType,
        currentBranch: String = "",
        startCommand: String? = nil,
        buildCommand: String = "",
        cleanCommand: String = "",
        installCommand: String = "",
        stopCommand: String = "",
        discardChangesCommand: String = "",
        commandProfileName: String? = nil,
        installStrategy: InstallStrategy = .ifMissing,
        preparedDependencyFingerprint: String? = nil,
        runtimeKind: ProjectRuntimeKind = .shell,
        commandConfigId: UUID? = nil,
        availableStartupModes: [ProjectStartupMode] = [],
        selectedStartupModeID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.type = type
        self.currentBranch = currentBranch
        let resolvedStartCommand = startCommand ?? type.defaultStartCommand
        let preferredStartupModeSource = Self.preferredStartupModeSource(commandConfigId: commandConfigId)
        let canonicalStartupConfiguration = Self.canonicalStartupConfiguration(
            startCommand: resolvedStartCommand,
            availableStartupModes: Self.resolvedStartupModes(
                availableStartupModes,
                fallbackStartCommand: resolvedStartCommand,
                preferredSource: preferredStartupModeSource
            ),
            selectedStartupModeID: selectedStartupModeID,
            preferredSource: preferredStartupModeSource
        )

        self.startCommand = canonicalStartupConfiguration.startCommand
        self.buildCommand = buildCommand
        self.cleanCommand = cleanCommand
        self.installCommand = installCommand
        self.stopCommand = stopCommand
        self.discardChangesCommand = discardChangesCommand
        self.commandProfileName = commandProfileName
        self.installStrategy = installStrategy
        self.preparedDependencyFingerprint = preparedDependencyFingerprint
        self.runtimeKind = runtimeKind
        self.commandConfigId = commandConfigId
        self.availableStartupModes = canonicalStartupConfiguration.availableStartupModes
        self.selectedStartupModeID = canonicalStartupConfiguration.selectedStartupModeID
        if runtimeKind == .weChatNative {
            self.startCommand = ""
            self.availableStartupModes = []
            self.selectedStartupModeID = nil
        }
        self.addedDate = Date()

        // 运行时状态初始化
        self.isRunning = false
        self.runningProcessPID = nil
        self.uncommittedFileCount = 0
        self.terminalOutput = ""
        self.transitionState = .idle
    }

    // MARK: - 计算属性

    var displayPath: String {
        guard !path.isEmpty else { return path }
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(homeDirectory) {
            if path == homeDirectory {
                return "~"
            } else if path.hasPrefix(homeDirectory + "/") {
                return "~" + path.dropFirst(homeDirectory.count)
            }
        }
        return path
    }

    // MARK: - Equatable

    static func == (lhs: Project, rhs: Project) -> Bool {
        lhs.id == rhs.id
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case type
        case currentBranch
        case startCommand
        case buildCommand
        case cleanCommand
        case installCommand
        case stopCommand
        case discardChangesCommand
        case commandProfileName
        case installStrategy
        case preparedDependencyFingerprint
        case runtimeKind
        case commandConfigId
        case availableStartupModes
        case selectedStartupModeID
        case addedDate
    }

    /// 显式非隔离初始化，解除 MainActor 隐式推断
    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let snapshotKeys: [CodingKeys] = [.buildCommand, .cleanCommand, .installCommand, .stopCommand,
                                          .discardChangesCommand, .commandProfileName, .availableStartupModes]
        missingSnapshotFields = Set(snapshotKeys.filter { !container.contains($0) })
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.path = try container.decode(String.self, forKey: .path)
        self.type = try container.decode(ProjectType.self, forKey: .type)
        self.currentBranch = try container.decode(String.self, forKey: .currentBranch)
        self.startCommand = try container.decode(String.self, forKey: .startCommand)
        self.buildCommand = try container.decodeIfPresent(String.self, forKey: .buildCommand) ?? ""
        self.cleanCommand = try container.decodeIfPresent(String.self, forKey: .cleanCommand) ?? ""
        self.installCommand = try container.decodeIfPresent(String.self, forKey: .installCommand) ?? ""
        self.stopCommand = try container.decodeIfPresent(String.self, forKey: .stopCommand) ?? ""
        self.discardChangesCommand = try container.decodeIfPresent(String.self, forKey: .discardChangesCommand) ?? ""
        self.commandProfileName = try container.decodeIfPresent(String.self, forKey: .commandProfileName)
        self.installStrategy = try container.decodeIfPresent(InstallStrategy.self, forKey: .installStrategy) ?? .ifMissing
        self.preparedDependencyFingerprint = try container.decodeIfPresent(String.self, forKey: .preparedDependencyFingerprint)
        self.runtimeKind = try container.decodeIfPresent(ProjectRuntimeKind.self, forKey: .runtimeKind) ?? .shell
        self.commandConfigId = try container.decodeIfPresent(UUID.self, forKey: .commandConfigId)
        let preferredStartupModeSource = Project.preferredStartupModeSource(commandConfigId: self.commandConfigId)
        let decodedStartupModes = try container.decodeIfPresent([ProjectStartupMode].self, forKey: .availableStartupModes) ?? []
        let decodedSelectedStartupModeID = try container.decodeIfPresent(String.self, forKey: .selectedStartupModeID)
        let canonicalStartupConfiguration = Project.canonicalStartupConfiguration(
            startCommand: self.startCommand,
            availableStartupModes: Project.resolvedStartupModes(
                decodedStartupModes,
                fallbackStartCommand: self.startCommand,
                preferredSource: preferredStartupModeSource
            ),
            selectedStartupModeID: decodedSelectedStartupModeID,
            preferredSource: preferredStartupModeSource
        )
        self.availableStartupModes = canonicalStartupConfiguration.availableStartupModes
        self.selectedStartupModeID = canonicalStartupConfiguration.selectedStartupModeID
        self.addedDate = try container.decode(Date.self, forKey: .addedDate)
        self.startCommand = canonicalStartupConfiguration.startCommand
        if self.runtimeKind == .weChatNative {
            self.startCommand = ""
            self.availableStartupModes = []
            self.selectedStartupModeID = nil
        }
        
        // 初始化运行时状态
        self.isRunning = false
        self.runningProcessPID = nil
        self.uncommittedFileCount = 0
        self.terminalOutput = ""
        self.transitionState = .idle
    }

    /// 显式非隔离编码
    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(path, forKey: .path)
        try container.encode(type, forKey: .type)
        try container.encode(currentBranch, forKey: .currentBranch)
        try container.encode(startCommand, forKey: .startCommand)
        // A backup may be exported while migration is blocked by another store.
        func encodeSnapshot<Value: Encodable>(_ value: Value, forKey key: CodingKeys) throws {
            if !missingSnapshotFields.contains(key) { try container.encode(value, forKey: key) }
        }
        try encodeSnapshot(buildCommand, forKey: .buildCommand)
        try encodeSnapshot(cleanCommand, forKey: .cleanCommand)
        try encodeSnapshot(installCommand, forKey: .installCommand)
        try encodeSnapshot(stopCommand, forKey: .stopCommand)
        try encodeSnapshot(discardChangesCommand, forKey: .discardChangesCommand)
        try encodeSnapshot(commandProfileName, forKey: .commandProfileName)
        try container.encode(installStrategy, forKey: .installStrategy)
        try container.encodeIfPresent(preparedDependencyFingerprint, forKey: .preparedDependencyFingerprint)
        try container.encode(runtimeKind, forKey: .runtimeKind)
        try container.encodeIfPresent(commandConfigId, forKey: .commandConfigId)
        try encodeSnapshot(availableStartupModes, forKey: .availableStartupModes)
        try container.encodeIfPresent(selectedStartupModeID, forKey: .selectedStartupModeID)
        try container.encode(addedDate, forKey: .addedDate)
    }

    nonisolated private struct CanonicalStartupConfiguration {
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

    nonisolated private static func resolvedStartupModes(
        _ startupModes: [ProjectStartupMode],
        fallbackStartCommand: String,
        preferredSource: ProjectStartupModeSource
    ) -> [ProjectStartupMode] {
        startupModes.isEmpty ? [defaultStartupMode(for: fallbackStartCommand, source: preferredSource)] : startupModes
    }

    nonisolated private static func preferredStartupModeSource(
        commandConfigId: UUID?
    ) -> ProjectStartupModeSource {
        return commandConfigId == nil ? .importedLegacy : .commandConfig
    }

    nonisolated private static func canonicalStartupConfiguration(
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

    var hasLegacyConfigModes: Bool {
        commandConfigId != nil && availableStartupModes.contains { $0.source == .autoDetected }
    }

    func backfillingMissingCommandSnapshot(from snapshot: ProjectCommandSnapshot?) -> Project {
        guard runtimeKind == .shell, let snapshot else { return self }
        var updated = self
        let snapshotPrefersStartupModes = snapshot.startupModes.contains(where: { $0.source == .commandConfig })

        if missingSnapshotFields.contains(.buildCommand) {
            updated.buildCommand = snapshot.buildCommand
        }
        if missingSnapshotFields.contains(.cleanCommand) {
            updated.cleanCommand = snapshot.cleanCommand
        }
        if missingSnapshotFields.contains(.installCommand) {
            updated.installCommand = snapshot.installCommand
        }
        if missingSnapshotFields.contains(.stopCommand) {
            updated.stopCommand = snapshot.stopCommand
        }
        if missingSnapshotFields.contains(.discardChangesCommand) {
            updated.discardChangesCommand = snapshot.discardChangesCommand
        }
        if missingSnapshotFields.contains(.commandProfileName) {
            updated.commandProfileName = snapshot.commandProfileName
        }

        if snapshotPrefersStartupModes && (missingSnapshotFields.contains(.availableStartupModes) || hasLegacyConfigModes) {
            updated.startCommand = snapshot.startCommand
            updated.availableStartupModes = snapshot.startupModes
            updated.selectedStartupModeID = snapshot.selectedStartupModeID
        } else {
            if updated.availableStartupModes.isEmpty {
                updated.availableStartupModes = snapshot.startupModes
            }
            let canonicalStartupConfiguration = Project.canonicalStartupConfiguration(
                startCommand: updated.startCommand,
                availableStartupModes: updated.availableStartupModes,
                selectedStartupModeID: updated.selectedStartupModeID ?? snapshot.selectedStartupModeID,
                preferredSource: Project.preferredStartupModeSource(commandConfigId: updated.commandConfigId)
            )
            updated.startCommand = canonicalStartupConfiguration.startCommand
            updated.availableStartupModes = canonicalStartupConfiguration.availableStartupModes
            updated.selectedStartupModeID = canonicalStartupConfiguration.selectedStartupModeID
        }

        updated.missingSnapshotFields.removeAll()
        return updated
    }
}
