import Foundation
import Testing
@testable import Relay

@MainActor
struct ProjectTerminalPersistenceTests {
    @Test
    func restoresSavedTerminalOutputWithSessionDividerWithoutDuplicatingAcrossCleanRestarts() throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let firstService = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let project = try #require(try? firstService.addProject(path: projectURL.path, type: .devServer).get())
        firstService.appendTerminalOutput("VITE ready in 320 ms\nLocal: http://localhost:5173/\n", for: project.id)
        firstService.flushTerminalOutputs()

        let divider = AppLocalized("terminal.previous_session_divider")
        let expectedDisplay = "VITE ready in 320 ms\nLocal: http://localhost:5173/\n\(divider)"

        let secondService = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let secondProject = try #require(secondService.projects.first(where: { $0.id == project.id }))
        #expect(secondProject.terminalOutput == expectedDisplay)

        // Closing again with no new output must not persist the divider back into the snapshot.
        secondService.flushTerminalOutputs()

        let thirdService = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let thirdProject = try #require(thirdService.projects.first(where: { $0.id == project.id }))
        #expect(thirdProject.terminalOutput == expectedDisplay)
    }

    @Test
    func clearingTerminalOutputDeletesPersistedSnapshot() throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        service.appendTerminalOutput("dev server started\n", for: project.id)
        service.flushTerminalOutputs()

        let snapshotURL = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot)).fileURL(for: project.id)
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))

        project.terminalBuffer.replace(with: "")

        #expect(FileManager.default.fileExists(atPath: snapshotURL.path) == false)

        let reloadedService = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let reloadedProject = try #require(reloadedService.projects.first(where: { $0.id == project.id }))
        #expect(reloadedProject.terminalOutput == "")
    }

    @Test
    func removingProjectDeletesPersistedSnapshot() throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        service.appendTerminalOutput("log line\n", for: project.id)
        service.flushTerminalOutputs()

        let snapshotURL = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot)).fileURL(for: project.id)
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))

        let removeResult = service.removeProject(project)
        if case .failure(let error) = removeResult {
            Issue.record("Unexpected removeProject failure: \(error.localizedDescription)")
        }

        #expect(FileManager.default.fileExists(atPath: snapshotURL.path) == false)
    }

    @Test
    func shutdownAllProjectsFlushesPendingTerminalOutputImmediately() async throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(
            persistenceRoot: persistenceRoot,
            startupBehavior: .restoreWithoutRefresh,
            debounceNanoseconds: 60_000_000_000
        )
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        service.appendTerminalOutput("unflushed output before quit\n", for: project.id)

        let failures = await service.shutdownAllProjects()
        #expect(failures.isEmpty)

        let snapshotURL = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot)).fileURL(for: project.id)
        let saved = try String(contentsOf: snapshotURL, encoding: .utf8)
        #expect(saved == "unflushed output before quit\n")
    }

    @Test
    func debouncedSavePersistsTerminalOutputAutomatically() async throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(
            persistenceRoot: persistenceRoot,
            startupBehavior: .restoreWithoutRefresh,
            debounceNanoseconds: 20_000_000
        )
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        service.appendTerminalOutput("streamed line\n", for: project.id)

        let snapshotURL = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot)).fileURL(for: project.id)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: snapshotURL.path) == false {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        let saved = try String(contentsOf: snapshotURL, encoding: .utf8)
        #expect(saved == "streamed line\n")
    }

    @Test
    func importMergePreservesExistingLiveTerminalOutputWithoutInjectingSessionDivider() throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let existingURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web-a", isDirectory: true))
        let importedURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web-b", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let existingProject = try #require(try? service.addProject(path: existingURL.path, type: .devServer).get())
        service.appendTerminalOutput("old saved line\n", for: existingProject.id)
        service.flushTerminalOutputs()
        service.appendTerminalOutput("live session line\n", for: existingProject.id)

        let importedProject = Project(
            name: "web-b",
            path: importedURL.path,
            type: .devServer,
            startCommand: "npm run dev"
        )
        try service.mergeImportedProjects([importedProject], configs: [])

        #expect(existingProject.terminalOutput == "old saved line\nlive session line\n")
        #expect(existingProject.terminalOutput.contains(AppLocalized("terminal.previous_session_divider")) == false)
    }

    @Test
    func continuousOutputStillPersistsPeriodicallyWithoutWaitingForSilence() async throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(
            persistenceRoot: persistenceRoot,
            startupBehavior: .restoreWithoutRefresh,
            debounceNanoseconds: 40_000_000
        )
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        let store = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot))
        let snapshotURL = store.fileURL(for: project.id)

        for index in 0..<10 {
            service.appendTerminalOutput("line-\(index)\n", for: project.id)
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        store.flush()

        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))
        let saved = try String(contentsOf: snapshotURL, encoding: .utf8)
        #expect(saved.contains("line-0\n"))
    }

    @Test
    func failedAsyncSaveIsRetriedOnFlushWithoutNewOutput() async throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)
        try FileManager.default.createDirectory(at: persistenceRoot, withIntermediateDirectories: true)

        let service = makeProjectService(
            persistenceRoot: persistenceRoot,
            startupBehavior: .restoreWithoutRefresh,
            debounceNanoseconds: 20_000_000
        )
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())

        let store = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot))
        let terminalsBlockerURL = store.directoryURL
        try Data("blocker".utf8).write(to: terminalsBlockerURL)

        service.appendTerminalOutput("important line\n", for: project.id)
        try await Task.sleep(nanoseconds: 80_000_000)
        store.flush()
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: project.id).path) == false)

        try FileManager.default.removeItem(at: terminalsBlockerURL)
        service.flushTerminalOutputs()

        let saved = try String(contentsOf: store.fileURL(for: project.id), encoding: .utf8)
        #expect(saved == "important line\n")
    }

    @Test
    func failedClearRemoveIsRetriedOnFlushWithoutNewOutput() throws {
        let fixtureRoot = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixtureRoot) }
        let projectURL = try makeViteProjectDirectory(at: fixtureRoot.appendingPathComponent("web", isDirectory: true))
        let persistenceRoot = fixtureRoot.appendingPathComponent("persistence", isDirectory: true)

        let service = makeProjectService(persistenceRoot: persistenceRoot, startupBehavior: .restoreWithoutRefresh)
        let project = try #require(try? service.addProject(path: projectURL.path, type: .devServer).get())
        service.appendTerminalOutput("line to clear\n", for: project.id)
        service.flushTerminalOutputs()

        let store = ProjectTerminalPersistenceStore(persistenceRoot: .custom(persistenceRoot))
        let snapshotURL = store.fileURL(for: project.id)
        let terminalsDirURL = store.directoryURL
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: terminalsDirURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: terminalsDirURL.path) }

        project.terminalBuffer.replace(with: "")
        #expect(FileManager.default.fileExists(atPath: snapshotURL.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: terminalsDirURL.path)
        service.flushTerminalOutputs()

        #expect(FileManager.default.fileExists(atPath: snapshotURL.path) == false)
    }

    private func makeFixtureRoot() throws -> URL {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio.slippindylan.Relay.terminal-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeViteProjectDirectory(at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try """
        {
          "scripts": {
            "dev": "vite"
          },
          "devDependencies": {
            "vite": "7.2.4"
          }
        }
        """.write(
            to: url.appendingPathComponent("package.json"),
            atomically: true,
            encoding: .utf8
        )
        return url
    }

    private func makeProjectService(
        persistenceRoot: URL,
        startupBehavior: ProjectServiceStartupBehavior,
        debounceNanoseconds: UInt64 = 1_500_000_000
    ) -> ProjectService {
        let commandConfigService = CommandConfigService(
            persistenceService: PersistenceService<CommandConfig>(
                filename: "commandconfigs.json",
                root: .custom(persistenceRoot)
            )
        )
        return ProjectService(
            commandConfigService: commandConfigService,
            persistenceService: PersistenceService<Project>(
                filename: "projects.json",
                root: .custom(persistenceRoot)
            ),
            startupBehavior: startupBehavior,
            terminalSaveDebounceNanoseconds: debounceNanoseconds
        )
    }
}
