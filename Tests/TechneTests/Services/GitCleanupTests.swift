import Foundation
import Testing
import os
@testable import Techne

struct GitCleanupTests {
    // The source branch declares scripts.clean; the target branch only declares dev.
    private func cloneFixture(in root: URL) async throws -> URL {
        let bundle = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/branch-cleanup.bundle")
        let directory = root.appending(path: "repo")
        try await runGit(["clone", "--quiet", "--branch", "source", bundle.path, directory.path])
        try await runGit(["-C", directory.path, "branch", "target", "origin/target"])
        return directory
    }

    private func runGit(_ arguments: [String]) async throws {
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

    @Test
    func repositoryDetailsDiscoverNestedProjectsAndDistinguishMissingOrigin() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let git = GitService.shared
        #expect(try await git.repositoryInfo(at: root.path) == nil)
        let repo = try await cloneFixture(in: root)
        let package = repo.appending(path: "packages/site")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let info = try await git.repositoryInfo(at: package.path)
        #expect(info?.origin?.hasSuffix("branch-cleanup.bundle") == true)

        try await runGit(["-C", repo.path, "remote", "remove", "origin"])
        let local = try #require(try await git.repositoryInfo(at: package.path))
        #expect(local.origin == nil)
    }

    @Test @MainActor
    func nestedProjectListsAndSwitchesBranchesUsingItsWorktree() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        let package = repo.appending(path: "packages/site")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let location = GitWorkspaceMonitor.Location(for: package.path)
        #expect(location == GitWorkspaceMonitor.Location(for: repo.path))
        #expect(location.root == ProjectPath.canonical(repo.path))
        #expect(location.externalGitDirectory == nil)
        let info = try #require(try await GitService.shared.repositoryInfo(at: package.path))
        #expect(info.worktreeRoot == ProjectPath.canonical(repo.path))
        let picker = BranchPickerViewModel(projectPath: info.worktreeRoot, currentBranch: "source")
        await picker.refresh()
        #expect(picker.branches.contains("target"))

        let service = ProjectService(commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
                                     persistenceService: .init(filename: "projects.json", root: root), startupBehavior: .empty)
        let project = Project(name: "site", path: package.path, type: .devServer)
        service.projects = [project]
        try await service.switchBranch(at: package.path, to: "target", autoStart: false).get()
        #expect(GitService.shared.getCurrentBranch(at: repo.path) == "target")
        #expect(service.projects.first?.path == package.path)
        #expect(service.projects.first?.currentBranch == "target")
    }

    @Test @MainActor
    func siblingEditsRefreshEveryMemberOfOneWorktreeMonitor() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        let projects = try ["site", "api"].map { name in
            let directory = repo.appending(path: name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return Project(name: name, path: directory.path, type: .devServer)
        }
        let service = ProjectService(commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
                                     persistenceService: .init(filename: "projects.json", root: root),
                                     readStatus: { _, _ in ("source", 1, false) }, startupBehavior: .empty)
        service.projects = projects
        service.synchronizeMonitorsWithProjects()
        let location = GitWorkspaceMonitor.Location(for: projects[0].path)
        let monitor = service.gitMonitors[location]
        #expect(service.monitoredProjects.count == 1)
        #expect(Set(service.monitoredProjects[location] ?? []) == Set(projects.map(\.id)))
        #expect(GitWorkspaceMonitor.shouldNotify(path: repo.appending(path: "other/readme").path, root: location.root))
        await service.refreshMonitoredProjects(at: location)
        #expect(service.projects.allSatisfy { $0.gitStatusRevision > 0 && $0.uncommittedFileCount == 1 })
        try service.removeProject(projects[0]).get()
        if let monitor { #expect(service.gitMonitors[location] === monitor) }
        #expect(service.monitoredProjects[location] == [projects[1].id])
        try service.removeProject(projects[1]).get()
        #expect(service.gitMonitors.isEmpty)
    }

    @Test
    func remoteDisplayStripsOnlyHTTPAuthorityCredentials() {
        for (raw, display) in [
            ("https://token@example.com:8443/org/a@b.git", "https://example.com:8443/org/a@b.git"),
            ("HTTP://user:p%40ss@example.com/repo", "HTTP://example.com/repo"),
            ("https://[::1]:8443/org/repo", "https://[::1]:8443/org/repo"),
            ("git@example.com:org/repo.git", "git@example.com:org/repo.git"),
            ("ssh://git@example.com/org/repo.git", "ssh://git@example.com/org/repo.git")
        ] {
            #expect(ProjectRepositoryInfo.displayOrigin(raw) == display)
        }
    }

    @Test
    func discardTargetsOnlyUnstagedAndUntrackedFilesInsideProject() async throws {
        let session = PreviewPersistenceSession()
        let repo = try await cloneFixture(in: session.persistenceRoot.directoryURL)
        let package = repo.appending(path: "packages/site")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let sibling = repo.appending(path: "sibling.txt")
        try Data("keep".utf8).write(to: sibling)
        let git = GitService.shared
        #expect(try await git.discardableChanges(at: package.path).isEmpty)

        let untracked = package.appending(path: "new\nfile.txt")
        try Data().write(to: untracked)
        let onlyUntracked = try await git.discardableChanges(at: package.path)
        #expect(!onlyUntracked.tracked && onlyUntracked.untracked)
        try await git.discardChanges(at: package.path).get()
        #expect(!FileManager.default.fileExists(atPath: untracked.path))

        let tracked = package.appending(path: "tracked.txt")
        try Data("staged".utf8).write(to: tracked)
        try await runGit(["-C", package.path, "add", "--", "tracked.txt"])
        #expect(try await git.discardableChanges(at: package.path).isEmpty)
        try Data("unstaged".utf8).write(to: tracked)
        #expect(try await git.discardableChanges(at: package.path).tracked)
        try await git.discardChanges(at: package.path).get()
        #expect(try Data(contentsOf: tracked) == Data("staged".utf8))
        #expect(try Data(contentsOf: sibling) == Data("keep".utf8))
        #expect(try await git.discardableChanges(at: package.path).isEmpty)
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

    @Test
    func discardChangesDoesNotRecurseIntoSubmodulesWhenSubmoduleRecurseIsEnabled() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let repo = try await cloneFixture(in: root)
        let subOrigin = try await cloneFixture(in: root.appending(path: "sub-origin"))
        try FileManager.default.createDirectory(at: root.appending(path: "sub-origin"), withIntermediateDirectories: true)
        _ = subOrigin
        try await runGit(["-C", repo.path, "config", "user.email", "test@example.com"])
        try await runGit(["-C", repo.path, "config", "user.name", "Techne Test"])
        try await runGit(["-C", repo.path, "-c", "protocol.file.allow=always", "submodule", "add", subOrigin.path, "deps/sub"])
        try await runGit(["-C", repo.path, "commit", "-m", "add submodule"])
        try await runGit(["-C", repo.path, "config", "submodule.recurse", "true"])

        let parentFile = repo.appending(path: "package.json")
        let originalParent = try Data(contentsOf: parentFile)
        try Data("dirty-parent\n".utf8).write(to: parentFile)
        let subFile = repo.appending(path: "deps/sub/package.json")
        try Data("dirty-submodule\n".utf8).write(to: subFile)

        try await GitService.shared.discardChanges(at: repo.path).get()
        #expect(try Data(contentsOf: parentFile) == originalParent)
        #expect(try String(contentsOf: subFile, encoding: .utf8) == "dirty-submodule\n")
    }

    @Test @MainActor
    func switchBranchRejectsBranchCheckedOutInAnotherWorktreeWithoutAlteringFiles() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        let linked = root.directoryURL.appending(path: "linked-target")
        try await runGit(["-C", repo.path, "worktree", "add", linked.path, "target"])

        let service = ProjectService(
            commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
            processService: ProcessService(runtime: .init(
                processSnapshots: { [] }, processSnapshotForPID: { _ in nil },
                processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
                sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
                isProcessRunning: { _ in false }, sleep: { _ in }
            )),
            persistenceService: .init(filename: "projects.json", root: root),
            startupBehavior: .empty
        )
        let project = Project(name: "fixture", path: repo.path, type: .devServer)
        service.projects = [project]

        let result = await service.switchBranch(at: repo.path, to: "target", autoStart: false)
        guard case .failure = result else {
            Issue.record("Expected branch switch to reject a branch checked out in another worktree")
            return
        }
        #expect(GitService.shared.getCurrentBranch(at: repo.path) == "source")
    }

    @Test @MainActor
    func switchBranchRejectsBranchCurrentlyRebasingInAnotherWorktree() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        let linked = root.directoryURL.appending(path: "linked-rebase")
        try await runGit(["-C", repo.path, "worktree", "add", linked.path, "target"])
        try await runGit(["-C", linked.path, "config", "user.email", "test@example.com"])
        try await runGit(["-C", linked.path, "config", "user.name", "Techne Test"])
        try Data("rebase-a\n".utf8).write(to: linked.appending(path: "rebase.txt"))
        try await runGit(["-C", linked.path, "add", "rebase.txt"])
        try await runGit(["-C", linked.path, "commit", "-m", "rebase commit"])

        let editor = Process()
        editor.executableURL = URL(fileURLWithPath: "/bin/sh")
        editor.arguments = ["-c", "GIT_SEQUENCE_EDITOR='sed -i \"\" \"1s/^pick /edit /\"' /usr/bin/git -C \"$1\" rebase -i HEAD~1", "sh", linked.path]
        let rebaseStart = try await ProcessUtils.runAndCapture(editor)
        #expect(rebaseStart.terminationStatus == 0)

        let service = ProjectService(
            commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
            processService: ProcessService(runtime: .init(
                processSnapshots: { [] }, processSnapshotForPID: { _ in nil },
                processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
                sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
                isProcessRunning: { _ in false }, sleep: { _ in }
            )),
            persistenceService: .init(filename: "projects.json", root: root),
            startupBehavior: .empty
        )
        let project = Project(name: "fixture", path: repo.path, type: .devServer)
        service.projects = [project]

        let result = await service.switchBranch(at: repo.path, to: "target", autoStart: false)
        guard case .failure = result else {
            Issue.record("Expected branch switch to reject a branch actively rebasing in another worktree")
            return
        }
        #expect(GitService.shared.getCurrentBranch(at: repo.path) == "source")
    }

    @Test @MainActor
    func switchBranchRefusesToOverwriteIgnoredLocalFileTrackedOnTargetBranch() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        try await runGit(["-C", repo.path, "config", "user.email", "test@example.com"])
        try await runGit(["-C", repo.path, "config", "user.name", "Techne Test"])
        try await runGit(["-C", repo.path, "switch", "target"])
        let envFile = repo.appending(path: ".env.local")
        try Data("TARGET_TRACKED=1\n".utf8).write(to: envFile)
        try await runGit(["-C", repo.path, "add", ".env.local"])
        try await runGit(["-C", repo.path, "commit", "-m", "track env on target"])
        try await runGit(["-C", repo.path, "switch", "source"])
        try Data(".env.local\n".utf8).write(to: repo.appending(path: ".gitignore"))
        try await runGit(["-C", repo.path, "add", ".gitignore"])
        try await runGit(["-C", repo.path, "commit", "-m", "ignore env on source"])
        try Data("LOCAL_SECRET=keep\n".utf8).write(to: envFile)

        let service = ProjectService(
            commandConfigService: .init(persistenceService: .init(filename: "configs.json", root: root)),
            processService: ProcessService(runtime: .init(
                processSnapshots: { [] }, processSnapshotForPID: { _ in nil },
                processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
                sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
                isProcessRunning: { _ in false }, sleep: { _ in }
            )),
            persistenceService: .init(filename: "projects.json", root: root),
            startupBehavior: .empty
        )
        let project = Project(name: "fixture", path: repo.path, type: .devServer)
        service.projects = [project]

        let result = await service.switchBranch(at: repo.path, to: "target", autoStart: false)
        guard case .failure = result else {
            Issue.record("Expected branch switch to refuse overwriting ignored file")
            return
        }
        #expect(GitService.shared.getCurrentBranch(at: repo.path) == "source")
        #expect(try String(contentsOf: envFile, encoding: .utf8) == "LOCAL_SECRET=keep\n")
    }

    @Test @MainActor
    func switchBranchSyncsBranchAndSkipsRestartWhenPostCheckoutHookFails() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot
        let repo = try await cloneFixture(in: root.directoryURL)
        let hooksDirectory = repo.appending(path: ".git/hooks")
        try FileManager.default.createDirectory(at: hooksDirectory, withIntermediateDirectories: true)
        let hookURL = hooksDirectory.appending(path: "post-checkout")
        try "#!/bin/sh\nexit 1\n".write(to: hookURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hookURL.path)

        let startedRecovery = OSAllocatedUnfairLock(initialState: false)
        let syncedBranch = OSAllocatedUnfairLock(initialState: false)
        let opResult = await ProjectOperationsManager().switchBranch(
            at: repo.path,
            to: "target",
            projectName: "fixture",
            category: "Test",
            cleanCommand: "",
            isCurrent: { true },
            stopProcess: { .success(true) },
            startProcess: {
                startedRecovery.withLock { $0 = true }
                return .success(())
            },
            autoStart: true,
            onBranchChanged: {
                syncedBranch.withLock { $0 = true }
                return .success(())
            },
            onStatusUpdate: { _ in }
        )

        guard case .failure = opResult else {
            Issue.record("Expected failing post-checkout hook to return failure")
            return
        }
        #expect(GitService.shared.getCurrentBranch(at: repo.path) == "target")
        #expect(syncedBranch.withLock { $0 })
        #expect(!startedRecovery.withLock { $0 })
    }
}
