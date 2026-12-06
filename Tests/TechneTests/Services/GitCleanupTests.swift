import Foundation
import Testing
@testable import Techne

struct GitCleanupTests {
    // The source branch declares scripts.clean; the target branch only declares dev.
    private func cloneFixture(in root: URL) async throws -> URL {
        let bundle = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/branch-cleanup.bundle")
        let directory = root.appending(path: "repo")
        for arguments in [["clone", "--quiet", "--branch", "source", bundle.path, directory.path],
                          ["-C", directory.path, "branch", "target", "origin/target"]] {
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            git.arguments = arguments
            let result = try await ProcessUtils.runAndCapture(git)
            if result.terminationStatus != 0 {
                throw NSError(domain: "GitFixture", code: Int(result.terminationStatus), userInfo: [
                    NSLocalizedDescriptionKey: String(decoding: result.standardError, as: UTF8.self)
                ])
            }
        }
        return directory
    }

    @Test
    func switchingWithoutCleanupPreservesExistingCaches() async throws {
        try await switchAndCheck(cleanCommand: "")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").contains {
        FileManager.default.isExecutableFile(atPath: String($0) + "/npm")
    } == true))
    func switchingBranchUsesEachBranchDeclaration() async throws {
        try await switchAndCheck(cleanCommand: "npm run clean")
    }

    @MainActor
    private func switchAndCheck(cleanCommand: String) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let directory = try await cloneFixture(in: root.directoryURL)
        let cache = directory.appending(path: "dist")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
        let service = ProjectService(commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
                                     persistenceService: .init(filename: "projects.json", root: root), startupBehavior: .empty)
        let project = Project(name: "fixture", path: directory.path, type: .devServer, cleanCommand: cleanCommand)
        service.projects = [project]
        try await service.switchBranch(at: directory.path, to: "target").get()
        #expect(service.projects.first?.currentBranch == "target")
        #expect(GitService.shared.getCurrentBranch(at: directory.path) == "target")
        #expect(FileManager.default.fileExists(atPath: cache.path))
        let log = directory.appending(path: "cleanup.log")
        if cleanCommand.isEmpty {
            #expect(!FileManager.default.fileExists(atPath: log.path))
        } else {
            #expect(try String(contentsOf: log, encoding: .utf8) == "clean\n")
        }
    }

    @Test @MainActor
    func discardHoldsExclusiveAccessUntilCleanupFinishes() async throws {
        final class SuspendedDiscard: ProjectOperationsManager {
            let entered = AsyncStream<Void>.makeStream()
            let resume = AsyncStream<Void>.makeStream()

            nonisolated override init() { super.init() }

            override func discardChanges(at path: String, projectName: String, category: String) async -> Result<Void, ProjectServiceError> {
                entered.continuation.yield()
                for await _ in resume.stream { break }
                return .success(())
            }
        }
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let operations = SuspendedDiscard()
        let service = ProjectService(commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
                                     operationsManager: operations, persistenceService: .init(filename: "projects.json", root: root),
                                     logService: LogService(initialLogs: []), startupBehavior: .empty)
        let project = Project(name: "fixture", path: root.directoryURL.path, type: .devServer)
        service.projects = [project]
        let discard = Task { await service.discardChanges(at: project.path) }
        for await _ in operations.entered.stream { break }
        #expect(service.projectsWithPendingOperations.contains(project.id))
        for result in [await service.restartServer(for: project), await service.switchBranch(at: project.path, to: "target")] {
            guard case .failure(.invalidConfiguration(let reason)) = result else {
                Issue.record("Expected an operation conflict while discarding changes")
                continue
            }
            #expect(reason == AppLocalized("error.project.operation_in_progress"))
        }
        #expect(await service.shutdownAllProjects().map(\.projectName) == [project.name])
        operations.resume.continuation.finish()
        try await discard.value.get()
        #expect(service.projectsWithPendingOperations.isEmpty)
    }

    @Test @MainActor
    func branchSwitchRejectsConcurrentBranchAndRuntimeOperations() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let directory = try await cloneFixture(in: root.directoryURL)
        let scanning = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let processes = ProcessService(runtime: .init(
            processSnapshots: {
                scanning.continuation.yield()
                for await _ in resume.stream { break }
                return []
            }, processSnapshotForPID: { _ in nil }, processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
            sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
            isProcessRunning: { _ in false }, sleep: { _ in }
        ))
        let service = ProjectService(commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
                                     processService: processes, persistenceService: .init(filename: "projects.json", root: root),
                                     startupBehavior: .empty)
        let project = Project(name: "fixture", path: directory.path, type: .devServer)
        service.projects = [project]
        let switching = Task {
            defer { scanning.continuation.finish() }
            return await service.switchBranch(at: directory.path, to: "target")
        }
        for await _ in scanning.stream { break }
        let generated = directory.appending(path: "generated.txt")
        try Data("working".utf8).write(to: generated)
        for result in [await service.discardChanges(at: directory.path), await service.switchBranch(at: directory.path, to: "source"), await service.startServer(for: project),
                       await service.stopServer(for: project), await service.restartServer(for: project)] {
            guard case .failure(.invalidConfiguration(let reason)) = result else {
                Issue.record("Expected an operation conflict")
                continue
            }
            #expect(reason == AppLocalized("error.project.operation_in_progress"))
        }
        #expect(FileManager.default.fileExists(atPath: generated.path))
        try FileManager.default.removeItem(at: generated)
        resume.continuation.finish()
        try await switching.value.get()
        #expect(service.projectsWithPendingOperations.isEmpty)
    }

    @Test
    func cacheCleanupRejectsTargetsOutsideTheProjectBeforeDeletion() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let project = try await cloneFixture(in: root)
        let external = root.appending(path: "workspace/.cache")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: project.appending(path: "node_modules"),
                                                   withDestinationURL: external.deletingLastPathComponent())
        await #expect(throws: ProjectServiceError.self) {
            try await GitService.shared.branchCleanup(at: project.path, branch: "target", command: "rm -rf node_modules/.cache")
        }
        #expect(FileManager.default.fileExists(atPath: external.path))
    }

    @Test
    func skipsPackageCleanupWhenNeitherBranchDeclaresTheScript() async throws {
        let session = PreviewPersistenceSession()
        let directory = try await cloneFixture(in: session.persistenceRoot.directoryURL)
        try #"{"scripts":{"dev":"vite"}}"#.write(to: directory.appending(path: "package.json"), atomically: true, encoding: .utf8)
        let plan = try await GitService.shared.branchCleanup(at: directory.path, branch: "target", command: "npm run clean")
        #expect(plan.before == nil && plan.after == nil)
    }
}
