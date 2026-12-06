import Foundation
import Synchronization
import Testing
@testable import Techne

struct ProcessManagerManagedExecutionTests {
    @Test @MainActor
    func cancellationDeliversPendingTerminalTailBeforeCompletion() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let manager = ProcessManager(logService: LogService(initialLogs: [])) { [root.path] }
        let project = Project(name: "app", path: root.path, type: .devServer)
        let plan = ProjectStartupPlan(phases: [], messages: [],
                                      shellScript: "printf 'last output__TECH'; touch ready; exec /bin/sleep 10",
                                      installDirectory: nil, shouldInstallDependencies: false, dependencyFingerprint: nil)
        let delivered = Mutex<[String]>([])
        try manager.startProject(for: project, category: "test", plan: plan, onStart: { _ in }, onEvent: { _ in },
                                 onCompletion: { _ in delivered.withLock { $0.append("<completed>") } },
                                 onOutputUpdate: { _, text in delivered.withLock { $0.append(text) } }).get()
        try #require(await waitUntil { FileManager.default.fileExists(atPath: root.appending(path: "ready").path) })
        manager.cancelManagedExecution(for: project.id)
        try #require(await waitUntil { delivered.withLock { $0.contains("<completed>") } })
        let updates = delivered.withLock { $0 }
        #expect(updates.last == "<completed>")
        #expect(updates.joined().components(separatedBy: "last output__TECH").count == 2)
    }

    @Test(arguments: [false, true]) @MainActor
    func stoppingParentPreservesManagedChildInSameProcessGroup(leaderInChild: Bool) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let child = root.appending(path: "child", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let pidFile = child.appending(path: "service.pid")
        let parentFile = root.appending(path: "parent.pid")
        let command = leaderInChild
            ? #"/bin/sh -c 'echo $$ > parent.pid && exec /bin/sleep 30' & cd child && echo $$ > service.pid && exec /bin/sleep 30"#
            : #"echo $$ > parent.pid; /bin/sh -c 'cd child && echo $$ > service.pid && exec /bin/sleep 30' & wait"#
        let project = Project(name: "parent", path: root.path, type: .devServer,
                              startCommand: command, installStrategy: .never)
        let recorder = ManagedExecutionRecorder()
        let managedPaths = Mutex([root.path])
        let manager = ProcessManager { managedPaths.withLock { $0 } }
        try manager.startProject(for: project, category: "test",
                                 plan: ProjectStartupCoordinator.makePlan(for: project, fallbackCleanCommand: ""),
                                 onStart: recorder.recordStart, onEvent: { _ in }, onCompletion: recorder.recordCompletion,
                                 onOutputUpdate: { _, _ in }).get()
        let ready = await waitUntil { readPID(pidFile) != nil && readPID(parentFile) != nil }
        try #require(ready)
        let childPID = try #require(readPID(pidFile))
        let parentPID = try #require(readPID(parentFile))
        let groupID = try #require(recorder.startedPID())
        try #require(getpgid(childPID) == groupID && getpgid(parentPID) == groupID)
        #expect(groupID == (leaderInChild ? childPID : parentPID))
        defer { if getpgid(childPID) == groupID { kill(childPID, SIGKILL) } }
        managedPaths.withLock { $0.append(child.path) }
        let result = try await manager.stopAllExistingProjectProcesses(for: project).get()
        #expect(result == .stopped)
        // An exited worker may remain a zombie until the surviving leader reaps it.
        #expect(getpgid(parentPID) == -1 && errno == ESRCH)
        #expect(getpgid(childPID) == groupID)
    }

    @Test(arguments: [".", "node_modules/pkg", "sibling"]) @MainActor
    func stoppingChildDuringWorkspaceInstallPreservesParentService(installCWD: String) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let child = root.appending(path: "child", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let sibling = root.appending(path: "sibling", directoryHint: .isDirectory)
        let installLocation = root.appending(path: installCWD, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: installLocation, withIntermediateDirectories: true)
        try Data(#"{"workspaces":["child","sibling"]}"#.utf8).write(to: root.appending(path: "package.json"))

        let manager = ProcessManager { [root.path, child.path, sibling.path] }
        func start(_ project: Project) throws -> ManagedExecutionRecorder {
            let recorder = ManagedExecutionRecorder()
            try manager.startProject(for: project, category: "test",
                                     plan: ProjectStartupCoordinator.makePlan(for: project, fallbackCleanCommand: ""),
                                     onStart: recorder.recordStart, onEvent: { _ in }, onCompletion: recorder.recordCompletion,
                                     onOutputUpdate: { _, _ in }).get()
            return recorder
        }
        let parent = Project(name: "workspace", path: root.path, type: .devServer,
                             startCommand: "echo $$ > service.pid; exec /bin/sleep 30", installStrategy: .never)
        let parentRun = try start(parent)
        let parentFile = root.appending(path: "service.pid")
        try #require(await waitUntil { readPID(parentFile) != nil })
        let parentPID = try #require(readPID(parentFile))
        try #require(parentRun.startedPID() == parentPID && getpgid(parentPID) == parentPID)
        defer { if getpgid(parentPID) == parentPID { kill(parentPID, SIGKILL) } }

        let project = Project(name: "child", path: child.path, type: .devServer, startCommand: "touch start-ran",
                              installCommand: #"/bin/sh -c 'trap "" INT TERM; cd "\#(installCWD)" && echo $$ > install.pid && exec /bin/sleep 30'"#,
                              installStrategy: .always)
        let childRun = try start(project)
        let installFile = installLocation.appending(path: "install.pid")
        try #require(await waitUntil { readPID(installFile) != nil })
        let installPID = try #require(readPID(installFile))
        let childGroup = try #require(childRun.startedPID())
        try #require(childGroup != parentPID && getpgid(installPID) == childGroup)
        defer { if getpgid(installPID) == childGroup { kill(installPID, SIGKILL) } }

        let outcome = try await manager.stopAllExistingProjectProcesses(for: project).get()
        #expect(outcome == .stopped)
        if installCWD == "sibling" {
            #expect(getpgid(installPID) == childGroup)
        } else {
            #expect(getpgid(installPID) == -1 && errno == ESRCH)
        }
        #expect(getpgid(parentPID) == parentPID)
        #expect(!FileManager.default.fileExists(atPath: child.appending(path: "start-ran").path))
        _ = try await manager.stopAllExistingProjectProcesses(for: parent).get()
    }

    @Test(arguments: [false, true])
    @MainActor
    func stopsInstallDescendantEvenAfterShellExits(leaderExits: Bool) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let manager = ProcessManager { [root.path] }
        let childFile = root.appending(path: "installed-child.pid")
        // The child deliberately holds the output pipes and ignores graceful signals.
        let install = #"/bin/sh -c 'trap "" INT TERM; echo $$ > installed-child.pid; exec /bin/sleep 12' &"#
        let project = Project(name: "installing", path: root.path, type: .devServer,
                              startCommand: "touch start-ran", installCommand: install + (leaderExits ? " exit 0" : " wait"),
                              installStrategy: .always)
        let recorder = ManagedExecutionRecorder()
        try manager.startProject(for: project, category: "test",
                                 plan: ProjectStartupCoordinator.makePlan(for: project, fallbackCleanCommand: ""),
                                 onStart: recorder.recordStart, onEvent: { _ in }, onCompletion: recorder.recordCompletion,
                                 onOutputUpdate: { _, _ in }).get()
        let ready = await waitUntil {
            guard let shellPID = recorder.startedPID(), FileManager.default.fileExists(atPath: childFile.path) else { return false }
            return !leaderExits || (kill(shellPID, 0) != 0 && errno == ESRCH)
        }
        #expect(ready)
        let pid = try #require(Int32(try String(contentsOf: childFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(getpgid(pid) == recorder.startedPID())
        let start = ContinuousClock.now
        let outcome = try await manager.stopAllExistingProjectProcesses(for: project, using: []).get()
        #expect(outcome == .stopped)
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(kill(pid, 0) != 0 && errno == ESRCH)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "start-ran").path))
    }

    @Test
    @MainActor
    func stopCancelsManagedExecutionAndScansOnceForResidualProcesses() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fallbackRecorder = FallbackLookupRecorder()
        let executionRecorder = ManagedExecutionRecorder()
        let processService = ProcessService(
            runtime: .init(
                processSnapshots: {
                    #expect(executionRecorder.completionCount() == 1)
                    fallbackRecorder.recordLookup()
                    return []
                },
                processSnapshotForPID: { _ in
                    fallbackRecorder.recordLookup()
                    return nil
                },
                processIDsInGroup: { _ in [] },
                processGroupID: { _ in -1 },
                sendSignalToProcessGroup: { _, _ in },
                sendSignalToProcess: { _, _ in },
                isProcessRunning: { _ in false },
                sleep: { _ in }
            )
        )
        let manager = ProcessManager(processService: processService) { [root.path] }
        let project = Project(
            name: "managed-project",
            path: root.path,
            type: .devServer,
            startCommand: "sleep 30",
            installStrategy: .never
        )
        let plan = ProjectStartupCoordinator.makePlan(for: project, fallbackCleanCommand: "")

        let startResult = manager.startProject(
            for: project,
            category: "test",
            plan: plan,
            onStart: executionRecorder.recordStart(pid:),
            onEvent: { _ in },
            onCompletion: executionRecorder.recordCompletion(_:),
            onOutputUpdate: { _, _ in }
        )
        guard case .success = startResult else {
            Issue.record("expected managed execution to start")
            return
        }
        let started = await waitUntil { executionRecorder.startedPID() != nil }
        #expect(started)

        let stopResult = await manager.stopDevServer(
            for: project,
            category: "test",
            onOutputUpdate: { _, _ in }
        )

        guard case .success = stopResult else {
            Issue.record("expected managed execution to stop")
            return
        }
        #expect(fallbackRecorder.lookupCount() == 1)
        #expect(executionRecorder.completionCount() == 1)
    }

    private func readPID(_ url: URL) -> Int32? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(3),
        condition: () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return condition()
    }
}

private final class FallbackLookupRecorder: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var count = 0

    nonisolated func recordLookup() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    nonisolated func lookupCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private final class ManagedExecutionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var pid: Int32?
    nonisolated(unsafe) private var completions: [ProjectStartupCompletion] = []

    nonisolated func recordStart(pid: Int32) {
        lock.lock()
        self.pid = pid
        lock.unlock()
    }

    nonisolated func recordCompletion(_ completion: ProjectStartupCompletion) {
        lock.lock()
        completions.append(completion)
        lock.unlock()
    }

    nonisolated func startedPID() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        return pid
    }

    nonisolated func completionCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return completions.count
    }
}
