import Foundation
import Testing
@testable import Techne

struct BackupServiceMergeTests {
    @Test @MainActor
    func failedConfigLoadPreventsReencodingLegacyProjects() throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let projectStore = PersistenceService<Project>(filename: "projects.json", root: root)
        let configStore = PersistenceService<CommandConfig>(filename: "configs.json", root: root)
        let records: [[String: Any]] = ["legacy", "other"].map { name in
            ["id": UUID().uuidString, "name": name, "path": "/Projects/" + name,
             "type": ProjectType.devServer.rawValue, "startCommand": "npm run dev", "currentBranch": "", "addedDate": 0]
        }
        let original = try JSONSerialization.data(withJSONObject: records, options: .prettyPrinted)
        try original.write(to: projectStore.storageURL)
        try Data("invalid JSON".utf8).write(to: configStore.storageURL)
        let service = ProjectService(commandConfigService: .init(persistenceService: configStore),
                                     persistenceService: projectStore, startupBehavior: .restoreWithoutRefresh)
        let other = try #require(service.projects.last)
        #expect(service.loadOrMigrationError != nil)
        #expect(throws: ProjectServiceError.self) { try service.removeProject(other).get() }
        #expect(try Data(contentsOf: projectStore.storageURL) == original)
        #expect(service.projects.count == 2)
        let encoded = try JSONEncoder().encode(service.projects)
        let exported = try #require(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        #expect(exported.allSatisfy { $0["buildCommand"] == nil && $0["cleanCommand"] == nil })
    }

    @Test @MainActor
    func ordinaryConfigWriteFailureAllowsProjectWrites() throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let configStore = PersistenceService<CommandConfig>(filename: "configs.json", root: root)
        let configs = CommandConfigService(persistenceService: configStore)
        let projectStore = PersistenceService<Project>(filename: "projects.json", root: root)
        let project = Project(name: "existing", path: root.directoryURL.path, type: .devServer)
        try projectStore.save([project]).get()
        try FileManager.default.createDirectory(at: configStore.storageURL, withIntermediateDirectories: false)
        let config = CommandConfig(name: "new", projectType: .devServer, startCommand: "npm run dev")
        #expect(throws: ProjectServiceError.self) { try configs.addConfig(config).get() }
        let service = ProjectService(commandConfigService: configs, persistenceService: projectStore,
                                     startupBehavior: .restoreWithoutRefresh)
        try service.removeProject(project).get()
        #expect(try projectStore.load().isEmpty)
        #expect(configs.persistenceError != nil)
    }

    @Test @MainActor
    func failedCompensationRetainsPreviousConfigsAndRecoveryCopy() throws {
        let session = PreviewPersistenceSession()
        let store = PersistenceService<CommandConfig>(filename: "configs.json", root: session.persistenceRoot)
        let service = CommandConfigService(persistenceService: store)
        let original = try service.addConfig(.init(name: "old", projectType: .devServer, startCommand: "npm run dev")).get()
        let proposed = CommandConfig(name: "new", projectType: .devServer, startCommand: "npm run dev")
        let failure = #expect(throws: ProjectServiceError.self) {
            try service.applyImportedConfigs([proposed], projectsChanged: true) { () throws(ProjectServiceError) in
                do {
                    try FileManager.default.removeItem(at: store.storageURL)
                    try FileManager.default.createDirectory(at: store.storageURL, withIntermediateDirectories: false)
                } catch { throw .persistenceFailed(error.localizedDescription) }
                throw .persistenceFailed("project write failed")
            }
        }
        let error = try #require(failure)
        #expect(error.localizedDescription.contains("project write failed"))
        #expect(error.localizedDescription.contains(store.storageURL.path))
        #expect(service.configs.map(\.id) == [original.id])
        #expect(throws: ProjectServiceError.self) { try service.removeConfig(original).get() }
        let files = try FileManager.default.contentsOfDirectory(at: session.persistenceRoot.directoryURL, includingPropertiesForKeys: nil)
        let backup = try #require(files.first { $0.lastPathComponent.contains(".before-import.") })
        #expect(error.localizedDescription.contains(store.storageURL.deletingLastPathComponent().appendingPathComponent(backup.lastPathComponent).path))
        #expect(try JSONDecoder().decode([CommandConfig].self, from: Data(contentsOf: backup)).map(\.id) == [original.id])

        // The half-imported file is valid JSON again when the services restart.
        try FileManager.default.removeItem(at: store.storageURL)
        let importedBytes = try JSONEncoder().encode([proposed])
        try importedBytes.write(to: store.storageURL)
        let restarted = CommandConfigService(persistenceService: .init(filename: "configs.json", root: session.persistenceRoot))
        let projectStore = PersistenceService<Project>(filename: "projects.json", root: session.persistenceRoot)
        let project = Project(name: "existing", path: session.persistenceRoot.directoryURL.path, type: .devServer)
        try projectStore.save([project]).get()
        let projects = ProjectService(commandConfigService: restarted, persistenceService: projectStore,
                                      startupBehavior: .restoreWithoutRefresh)
        #expect(restarted.recoveryError != nil)
        #expect(throws: ProjectServiceError.self) { try restarted.removeConfig(proposed).get() }
        #expect(throws: ProjectServiceError.self) { try projects.removeProject(project).get() }
        #expect(try Data(contentsOf: store.storageURL) == importedBytes)
        #expect(try projectStore.load().map(\.id) == [project.id])

        try FileManager.default.removeItem(at: store.storageURL)
        try FileManager.default.moveItem(at: backup, to: store.storageURL)
        let recovered = CommandConfigService(persistenceService: .init(filename: "configs.json", root: session.persistenceRoot))
        #expect(recovered.recoveryError == nil)
        #expect(recovered.configs.map(\.id) == [original.id])
    }

    @Test
    @MainActor
    func importPersistsBothStoresAcrossRelaunch() throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        func services() -> (ProjectService, CommandConfigService) {
            let configs = CommandConfigService(persistenceService: .init(filename: "commandconfigs.json", root: root))
            let projects = ProjectService(commandConfigService: configs,
                                          persistenceService: .init(filename: "projects.json", root: root),
                                          startupBehavior: .restoreWithoutRefresh)
            return (projects, configs)
        }
        let (projects, _) = services()
        let project = Project(name: "frontend", path: "/Users/test/frontend", type: .devServer)
        let config = CommandConfig(name: "Custom", projectType: .devServer, startCommand: "npm run dev")
        let document = BackupService.makeDocument(projects: [project], commandConfigs: [config], appVersion: "1")
        let file = root.directoryURL.appendingPathComponent("backup.json")
        try document.serializedData().write(to: file)
        try BackupService.mergeImport(from: file, projectService: projects)
        let (restoredProjects, restoredConfigs) = services()
        #expect(restoredProjects.projects.map(\.id) == [project.id])
        #expect(restoredConfigs.configs.map(\.id) == [config.id])
    }

    @Test
    @MainActor
    func projectWriteFailureRollsBackImportedConfigs() throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let store = PersistenceService<Project>(filename: "projects.json", root: root)
        let configStore = PersistenceService<CommandConfig>(filename: "configs.json", root: root)
        let configs = CommandConfigService(persistenceService: configStore)
        let service = ProjectService(commandConfigService: configs, persistenceService: store, startupBehavior: .restoreWithoutRefresh)
        let existing = try configs.addConfig(CommandConfig(name: "old", projectType: .devServer, startCommand: "npm run dev")).get()
        try FileManager.default.createDirectory(at: store.storageURL, withIntermediateDirectories: false)
        let project = Project(name: "frontend", path: "/Users/test/frontend", type: .devServer)
        let newConfig = CommandConfig(name: "new", projectType: .devServer, startCommand: "npm run dev")
        #expect(throws: ProjectServiceError.self) { try service.mergeImportedProjects([project], configs: [newConfig]) }
        #expect(service.projects.isEmpty)
        #expect(service.persistenceError != nil)
        #expect(configs.configs.map(\.id) == [existing.id])
        #expect(try configStore.load().map(\.id) == [existing.id])
    }

    @Test
    func unsupportedVersionIsRejectedBeforeReadingProjects() throws {
        for invalid in [#"{}"#, #"{"schemaVersion":"1"}"#, #"{"schemaVersion":1.5}"#] {
            #expect(throws: ProjectServiceError.self) { try BackupService.payload(from: Data(invalid.utf8)) }
        }
        for version in [0, -1, 2] {
            let data = Data("{\"schemaVersion\":\(version)}".utf8)
            #expect(throws: ProjectServiceError.self) { try BackupService.payload(from: data) }
        }
    }

    @Test
    @MainActor
    func corruptStorePreservesOriginalAndBlocksSubsequentWrites() throws {
        let session = PreviewPersistenceSession()
        let store = PersistenceService<Project>(filename: "projects.json", root: session.persistenceRoot)
        let bytes = Data("damaged".utf8)
        try bytes.write(to: store.storageURL)
        #expect(throws: ProjectServiceError.self) { try store.load() }
        #expect(throws: ProjectServiceError.self) { try store.save([]).get() }
        let files = try FileManager.default.contentsOfDirectory(at: session.persistenceRoot.directoryURL,
                                                                 includingPropertiesForKeys: nil)
        let copy = try #require(files.first { $0.lastPathComponent.hasPrefix("projects.json.corrupt.") })
        #expect(try Data(contentsOf: copy) == bytes)
        #expect(try Data(contentsOf: store.storageURL) == bytes)
    }

    @Test
    func mergeImportSkipsDuplicateProjectPaths() {
        let existing = [
            Project(
                name: "frontend-app",
                path: "/tmp/frontend-app",
                type: .devServer,
                currentBranch: "main",
                startCommand: "pnpm dev",
                buildCommand: "",
                cleanCommand: "",
                installCommand: "pnpm install",
                stopCommand: "",
                discardChangesCommand: "",
                commandProfileName: nil,
                installStrategy: .ifMissing
            )
        ]

        let incoming = existing + [
            Project(
                name: "mini-program",
                path: "/tmp/mini-program",
                type: .miniApp,
                currentBranch: "main",
                startCommand: "pnpm dev:mp-weixin",
                buildCommand: "",
                cleanCommand: "",
                installCommand: "pnpm install",
                stopCommand: "",
                discardChangesCommand: "",
                commandProfileName: nil,
                installStrategy: .ifMissing
            )
        ]

        let merged = BackupService.mergeProjects(existing: existing, incoming: incoming)
        #expect(merged.count == 2)
    }

    @Test
    func mergeImportSkipsDuplicateConfigNames() {
        let existing = [
            CommandConfig(
                name: "Vite + pnpm",
                projectType: .devServer,
                startCommand: "pnpm dev",
                buildCommand: "pnpm build",
                cleanCommand: "rm -rf dist",
                discardChangesCommand: "git restore . && git clean -fd",
                installCommand: "pnpm install",
                stopCommand: ""
            )
        ]

        let incoming = existing + [
            CommandConfig(
                name: "Mini App + pnpm",
                projectType: .miniApp,
                startCommand: "pnpm dev:mp-weixin",
                buildCommand: "pnpm build:mp-weixin",
                cleanCommand: "rm -rf dist",
                discardChangesCommand: "git restore . && git clean -fd",
                installCommand: "pnpm install",
                stopCommand: ""
            )
        ]

        let merged = BackupService.mergeConfigs(existing: existing, incoming: incoming)
        #expect(merged.count == 2)
    }

    @Test
    func backupPayloadDecodesFromSerializedDocumentData() throws {
        let payload = TechneBackupPayload(
            schemaVersion: 1,
            exportedAt: Date(timeIntervalSince1970: 1_715_768_000),
            appVersion: "1.0.0",
            projects: [
                Project(
                    name: "frontend-app",
                    path: "/tmp/frontend-app",
                    type: .devServer,
                    currentBranch: "main",
                    startCommand: "pnpm dev",
                    buildCommand: "pnpm build",
                    cleanCommand: "rm -rf dist",
                    installCommand: "pnpm install",
                    stopCommand: "",
                    discardChangesCommand: "git restore . && git clean -fd",
                    commandProfileName: "Vite + pnpm",
                    installStrategy: .ifMissing
                )
            ],
            commandConfigs: [
                CommandConfig(
                    name: "Vite + pnpm",
                    projectType: .devServer,
                    startCommand: "pnpm dev",
                    buildCommand: "pnpm build",
                    cleanCommand: "rm -rf dist",
                    discardChangesCommand: "git restore . && git clean -fd",
                    installCommand: "pnpm install",
                    stopCommand: ""
                )
            ]
        )

        let data = try TechneBackupDocument(payload: payload).serializedData()
        let decoded = try BackupService.payload(from: data)

        #expect(decoded.projects.count == 1)
        #expect(decoded.commandConfigs.count == 1)
        #expect(decoded.appVersion == "1.0.0")
    }
}
