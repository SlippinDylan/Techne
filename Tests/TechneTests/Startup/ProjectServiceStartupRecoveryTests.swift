import Foundation
import Testing
import os
@testable import Techne

@Suite(.serialized)
struct ProjectServiceStartupRecoveryTests {
    @Test
    @MainActor
    func deletingProjectDuringReplaceDoesNotStartItsNeighbor() async {
        let session = PreviewPersistenceSession()
        let scanning = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let processService = ProcessService(runtime: .init(
            processSnapshots: {
                scanning.continuation.yield()
                for await _ in resume.stream { break }
                return []
            },
            processSnapshotForPID: { _ in nil }, processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
            sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
            isProcessRunning: { _ in false }, sleep: { _ in }
        ))
        let service = makeProjectService(persistenceRoot: session.persistenceRoot.directoryURL, processService: processService)
        let target = Project(name: "target", path: "/work/target", type: .devServer)
        let neighbor = Project(name: "neighbor", path: "/work/neighbor", type: .devServer)
        service.projects = [target, neighbor]
        let replacing = Task { await service.replaceAndStartServer(for: target) }
        for await _ in scanning.stream { break }
        service.removeProject(target)
        resume.continuation.yield()
        guard case .failure(.pathNotFound) = await replacing.value else { Issue.record("Expected deletion to abort the start"); return }
        #expect(service.projects.map(\.id) == [neighbor.id])
        #expect(service.projects[0].transitionState == .idle && service.projects[0].terminalOutput.isEmpty)
    }

    @Test
    @MainActor
    func rejectedDuplicateStartKeepsOriginalCompletionHandler() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let service = makeProjectService(persistenceRoot: root)
        let project = Project(name: "test", path: root.path, type: .devServer,
                              startCommand: "sleep 0.2 && exit 3", installStrategy: .never)
        service.projects = [project]
        try await service.startServer(for: project).get()
        guard case .failure = await service.startServer(for: project) else { Issue.record("Expected the duplicate to fail"); return }
        #expect(await waitUntil(timeout: .seconds(3)) { service.projects[0].transitionState == .idle })
        #expect(!service.projects[0].isRunning)
    }

    @Test
    @MainActor
    func stoppingDevServerPreservesManagedBrowsers() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let browserStore = BrowserInstanceStore(rootDirectoryURL: isolatedPersistenceRoot.appendingPathComponent("browser-store"))
        let browserRecord = try makeBrowserRecord(
            store: browserStore,
            instanceName: "dev-server-browser",
            projectPath: projectRoot.path,
            port: 5173
        )
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
            }
        }
        let processService = makeProjectScopedTestProcessService(
            snapshots: [
                ProjectProcessSnapshot(
                    pid: process.processIdentifier,
                    processGroupID: getpgid(process.processIdentifier),
                    commandLine: "pnpm dev",
                    currentWorkingDirectory: projectRoot.path
                )
            ]
        )

        let service = makeProjectService(
            persistenceRoot: isolatedPersistenceRoot,
            processService: processService
        )

        var project = Project(
            name: "stoppable-dev-server",
            path: projectRoot.path,
            type: .devServer,
            currentBranch: "main",
            startCommand: "pnpm dev"
        )
        project.isRunning = true
        project.runningProcessPID = process.processIdentifier
        service.projects = [project]

        let result = await service.stopServer(for: project)

        guard case .success = result else {
            Issue.record("expected stopServer to succeed")
            return
        }

        let updatedProject = service.projects[0]
        #expect(updatedProject.isRunning == false)
        #expect(updatedProject.runningProcessPID == nil)
        #expect(updatedProject.transitionState == ProjectTransitionState.idle)
        #expect(updatedProject.terminalOutput.contains(AppLocalized("terminal.project.stopping_development_service")))
        #expect(updatedProject.terminalOutput.contains(AppLocalized("terminal.project.development_service_stopped")))
        #expect(updatedProject.terminalOutput.contains("受管浏览器实例") == false)
        #expect(try browserStore.loadTrackedInstances().map(\.pid) == [browserRecord.pid])
    }

    @Test
    @MainActor
    func restartingProjectSkipsCleanupAndStartsCurrentCommand() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let oldProcess = Process()
        oldProcess.executableURL = URL(fileURLWithPath: "/bin/sleep")
        oldProcess.arguments = ["30"]
        try oldProcess.run()
        defer {
            if oldProcess.isRunning {
                oldProcess.terminate()
            }
        }

        let processService = makeProjectScopedTestProcessService(
            snapshots: [
                ProjectProcessSnapshot(
                    pid: oldProcess.processIdentifier,
                    processGroupID: getpgid(oldProcess.processIdentifier),
                    commandLine: "zsh -l -i -c 'touch restarted && sleep 0.2'",
                    currentWorkingDirectory: projectRoot.path
                )
            ]
        )
        let service = makeProjectService(
            persistenceRoot: isolatedPersistenceRoot,
            processService: processService
        )
        var project = Project(
            name: "restartable-project",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "touch restarted && sleep 0.2",
            cleanCommand: "touch cleaned",
            installStrategy: .never
        )
        project.isRunning = true
        project.runningProcessPID = oldProcess.processIdentifier
        service.projects = [project]

        let result = await service.restartServer(for: project)

        guard case .success = result else {
            Issue.record("expected restart to begin")
            return
        }
        let restarted = await waitUntil(timeout: .seconds(3)) {
            FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("restarted").path)
        }

        #expect(restarted)
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("cleaned").path) == false)
        #expect(service.projects[0].terminalOutput.contains(AppLocalized("terminal.project.restarting")))
    }

    @Test
    @MainActor
    func installFailureResetsProjectBackToIdle() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)

        let project = Project(
            name: "broken-install-app",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "touch start-ran",
            buildCommand: "",
            cleanCommand: "",
            installCommand: "touch install-ran && false",
            stopCommand: "",
            discardChangesCommand: "",
            commandProfileName: "Broken Install",
            installStrategy: .always
        )
        service.projects = [project]

        let result = await service.startServer(for: project)

        guard case .success = result else {
            Issue.record("expected async startup to begin")
            return
        }

        let recovered = await waitUntil(timeout: .seconds(3)) {
            let updatedProject = service.projects[0]
            return updatedProject.transitionState == .idle
                && updatedProject.isRunning == false
                && updatedProject.runningProcessPID == nil
        }

        #expect(recovered)
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("install-ran").path))
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("start-ran").path) == false)
        #expect(service.projects[0].preparedDependencyFingerprint == nil)
    }

    @Test
    @MainActor
    func successfulInstallPersistsPreparedDependencyFingerprint() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        try "{}".write(
            to: projectRoot.appendingPathComponent("package.json"),
            atomically: true,
            encoding: .utf8
        )
        try "lockfileVersion: '9.0'".write(
            to: projectRoot.appendingPathComponent("pnpm-lock.yaml"),
            atomically: true,
            encoding: .utf8
        )

        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)
        let project = Project(
            name: "fresh-project",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "sleep 0.2",
            installCommand: "mkdir -p node_modules",
            installStrategy: .ifMissing
        )
        service.projects = [project]

        _ = await service.startServer(for: project)

        let persisted = await waitUntil(timeout: .seconds(3)) {
            service.projects[0].preparedDependencyFingerprint != nil
        }
        let storedProjects = try PersistenceService<Project>(
            filename: "projects.json",
            root: .custom(isolatedPersistenceRoot)
        ).load()

        #expect(persisted)
        #expect(service.projects[0].preparedDependencyFingerprint == ProjectDependencyResolver.state(at: projectRoot.path).fingerprint)
        #expect(storedProjects.first?.preparedDependencyFingerprint == service.projects[0].preparedDependencyFingerprint)
    }

    @Test
    @MainActor
    func normalStartIgnoresCleanCommand() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)

        let project = Project(
            name: "broken-clean-app",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "touch start-ran",
            buildCommand: "",
            cleanCommand: "touch clean-ran && false",
            installCommand: "",
            stopCommand: "",
            discardChangesCommand: "",
            commandProfileName: "Broken Clean",
            installStrategy: .never
        )
        service.projects = [project]

        let result = await service.startServer(for: project)

        guard case .success = result else {
            Issue.record("expected async startup to begin")
            return
        }

        let recovered = await waitUntil(timeout: .seconds(3)) {
            let updatedProject = service.projects[0]
            return updatedProject.transitionState == .idle
                && updatedProject.isRunning == false
                && updatedProject.runningProcessPID == nil
        }

        #expect(recovered)
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("clean-ran").path) == false)
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("start-ran").path))
    }

    @Test
    @MainActor
    func devServerDetectionNotificationWaitsUntilStartPhase() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)
        let project = Project(
            name: "delayed-dev-server",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "sleep 0.2",
            buildCommand: "",
            cleanCommand: "",
            installCommand: "sleep 0.4",
            stopCommand: "",
            discardChangesCommand: "",
            commandProfileName: "Delayed Start",
            installStrategy: .always
        )
        service.projects = [project]

        let startedAt = ContinuousClock.now
        let recorder = NotificationRecorder(name: .devServerProcessStarted)
        defer { recorder.stop() }

        let result = await service.startServer(for: project)

        guard case .success = result else {
            Issue.record("expected async startup to begin")
            return
        }

        try? await Task.sleep(for: .milliseconds(150))
        #expect(recorder.eventCount() == 0)

        let receivedNotification = await waitUntil(timeout: .seconds(3)) {
            recorder.eventCount() == 1
        }

        #expect(receivedNotification)

        let elapsed = recorder.firstEventElapsed(since: startedAt)
        #expect(elapsed >= .milliseconds(350))
    }

    @Test(arguments: [ProjectTransitionState.installing, .starting]) @MainActor
    func delayedShellStartKeepsTheDetectedChildListenerPID(initialState: ProjectTransitionState) {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let service = makeProjectService(persistenceRoot: root)
        var project = Project(name: "app", path: root.path, type: .devServer)
        let shellPID: Int32 = 4101
        let listenerPID: Int32 = 4102
        project.recordShellProcess(pid: shellPID)
        project.transitionState = initialState
        service.projects = [project]
        service.reconcileDetectedDevServers([DevServer(pid: listenerPID, processName: "node", port: 3000,
                                                      projectPath: root.path, projectName: project.name,
                                                      serverType: .vite, commandLine: "node")])
        #expect(service.projects[0].transitionState == .idle)
        if initialState == .installing {
            service.handleProjectStartupEvent(.phaseStarted(.install), for: project, dependencyFingerprint: nil)
        }
        service.handleProjectStartupEvent(.phaseStarted(.start), for: project, dependencyFingerprint: nil)
        service.handleProjectStartupEvent(.startCommandStarted(pid: shellPID), for: project, dependencyFingerprint: nil)
        #expect(service.projects[0].runningProcessPID == listenerPID)
        #expect(service.projects[0].isRunning && service.projects[0].transitionState == .idle)
        #expect(service.devServerDetectionTriggeredProjectIDs.isEmpty)
    }

    @Test @MainActor
    func delayedStartMessageKeepsAlreadyDetectedListenerReady() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let service = makeProjectService(persistenceRoot: root)
        let command = "while [ ! -f emit ]; do sleep .02; done; echo '\(ProjectStartupCoordinator.startPhaseMessage(command: "ready"))'; exec /bin/sleep 10"
        let project = Project(name: "app", path: root.path, type: .devServer, startCommand: command, installStrategy: .never)
        service.projects = [project]
        try await service.startServer(for: project).get()
        try #require(await waitUntil(timeout: .seconds(3)) { !service.devServerDetectionTriggeredProjectIDs.isEmpty })
        let pid = try #require(service.projects[0].runningProcessPID)
        service.reconcileDetectedDevServers([DevServer(pid: pid, processName: "node", port: 3000, projectPath: root.path,
                                                      projectName: "app", serverType: .vite, commandLine: "node")])
        let previousLength = service.projects[0].terminalOutput.count
        try Data().write(to: root.appending(path: "emit"))
        try #require(await waitUntil(timeout: .seconds(3)) { service.projects[0].terminalOutput.count > previousLength })
        #expect(service.projects[0].transitionState == .idle)
        try await service.stopServer(for: project).get()
    }

    @Test(arguments: [0, 2])
    @MainActor
    func managedExitInvalidatesDetectedListenerAndSupersedesInFlightScan(exitCode: Int) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let center = NotificationCenter()
        let service = makeProjectService(persistenceRoot: root, notifications: center)
        let project = Project(name: "dev", path: root.path, type: .devServer,
                              startCommand: "touch serving; for i in {1..200}; do [ -e finish ] && break; sleep 0.05; done; exit \(exitCode)", installStrategy: .never)
        let nested = Project(name: "nested", path: root.appending(path: "child").path, type: .devServer)
        service.projects = [project, nested]
        let finish = root.appending(path: "finish")
        defer { FileManager.default.createFile(atPath: finish.path, contents: nil) }
        try await service.startServer(for: project).get()
        try #require(await waitUntil(timeout: .seconds(3)) { FileManager.default.fileExists(atPath: root.appending(path: "serving").path) })
        let pid = try #require(service.projects[0].runningProcessPID)
        let listener = DevServer(pid: pid, processName: "node", port: 3000, projectPath: root.path,
                                 projectName: "dev", serverType: .vite, commandLine: "node")
        let child = DevServer(pid: 12, processName: "node", port: 3001, projectPath: nested.path,
                              projectName: "nested", serverType: .vite, commandLine: "node")
        let gate = AsyncStream<Void>.makeStream()
        defer { gate.continuation.finish() }
        var scans = 0
        var published: [[DevServer]] = []
        let detection = DevServerDetectionService(notifications: center, logService: LogService(initialLogs: []), scan: {
            scans += 1
            if scans == 1 { return [listener, child] }
            if scans == 2 {
                for await _ in gate.stream { break }
                return [listener, child]
            }
            return [child]
        }, onScan: { servers in
            published.append(servers)
            service.reconcileDetectedDevServers(servers)
        })
        detection.refresh()
        try #require(await waitUntil(timeout: .seconds(3)) { !detection.isLoading && detection.servers == [listener, child] })
        #expect(service.projects[0].isRunning && service.projects[0].transitionState == .idle)
        detection.refresh()
        try #require(await waitUntil(timeout: .seconds(3)) { scans == 2 })
        try Data().write(to: finish)
        try #require(await waitUntil(timeout: .seconds(3)) { detection.servers == [child] })
        #expect(!service.projects[0].isRunning && service.projects[0].runningProcessPID == nil)
        gate.continuation.finish()
        try #require(await waitUntil(timeout: .seconds(3)) { !detection.isLoading })
        #expect(published == [[listener, child], [child]])
        let related = DevServerProjectMatcher.relatedServers(detection.servers, projects: service.projects)
        #expect(service.projects.filter { $0.isRunning || related[$0.id] != nil }.map(\.id) == [nested.id])
    }

    @Test
    @MainActor
    func concurrentRefreshesForOneProjectShareOneTrailingSample() async throws {
        let session = PreviewPersistenceSession()
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let count = OSAllocatedUnfairLock(initialState: 0)
        let service = makeProjectService(persistenceRoot: session.persistenceRoot.directoryURL, readStatus: { _, _ in
            let sample = count.withLock { value in value += 1; return value }
            if sample == 1 {
                started.continuation.yield()
                for await _ in release.stream { break }
            }
            return ("branch", sample, false)
        })
        let project = Project(name: "project", path: session.persistenceRoot.directoryURL.path, type: .devServer)
        service.projects = [project]
        let first = Task { await service.refreshStatus(for: project.id) }
        for await _ in started.stream { break }
        for _ in 0..<20 { await service.refreshStatus(for: project.id) }
        #expect(count.withLock { $0 } == 1)
        release.continuation.finish()
        await first.value
        #expect(count.withLock { $0 } == 2)
        #expect(service.projects.first?.uncommittedFileCount == 2)
    }

    @Test @MainActor
    func workspaceRefreshDuringProcessScanPreservesDiscoveredPID() async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let scanning = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let processes = ProcessService(runtime: .init(
            processSnapshots: {
                scanning.continuation.yield()
                for await _ in resume.stream { break }
                return [.init(pid: 7911, processGroupID: 7911, commandLine: "node /opt/pnpm dev",
                              currentWorkingDirectory: root.path)]
            }, processSnapshotForPID: { _ in nil }, processIDsInGroup: { _ in [] }, processGroupID: { _ in -1 },
            sendSignalToProcessGroup: { _, _ in }, sendSignalToProcess: { _, _ in },
            isProcessRunning: { _ in false }, sleep: { _ in }
        ))
        let service = makeProjectService(persistenceRoot: root, processService: processes,
                                         readStatus: { _, _ in ("workspace", 3, false) })
        let project = Project(name: "app", path: root.path, type: .devServer, startCommand: "pnpm dev")
        service.projects = [project]
        service.refreshAll()
        for await _ in scanning.stream { break }
        await service.refreshStatus(for: project.id)
        resume.continuation.finish()
        try #require(await waitUntil(timeout: .seconds(3)) { !service.isLoading })
        #expect(service.projects[0].runningProcessPID == 7911)
        #expect(service.projects[0].isRunning)
        #expect(service.projects[0].uncommittedFileCount == 3)
    }

    @Test(arguments: [false, true])
    @MainActor
    func managedExitSupersedesInFlightProjectStatusRefresh(refreshAll: Bool) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL
        let sampled = AsyncStream<Bool>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        defer { resume.continuation.finish() }
        let center = NotificationCenter()
        let started = NotificationRecorder(name: .devServerProcessStarted, center: center)
        defer { started.stop() }
        let service = makeProjectService(persistenceRoot: root, notifications: center, readStatus: { path, pid in
            let status = await BackgroundWorker.shared.getProjectStatus(path: path, pid: pid)
            sampled.continuation.yield(status.isRunning)
            sampled.continuation.finish()
            for await _ in resume.stream { break }
            return ("sampled-branch", 3, status.isRunning)
        })
        let finish = root.appending(path: "finish")
        defer { FileManager.default.createFile(atPath: finish.path, contents: nil) }
        let project = Project(name: "dev", path: root.path, type: .devServer,
                              startCommand: "for i in {1..200}; do [ -e finish ] && break; sleep 0.05; done", installStrategy: .never)
        service.projects = [project]
        try await service.startServer(for: project).get()
        try #require(await waitUntil(timeout: .seconds(3)) { started.eventCount() == 1 })

        if refreshAll {
            service.refreshAll()
        } else {
            service.refreshProjectStatusAsync(at: project.path)
        }
        var samples = sampled.stream.makeAsyncIterator()
        try #require(await samples.next() == true)
        try Data().write(to: finish)
        try #require(await waitUntil(timeout: .seconds(3)) { !service.projects[0].isRunning })
        resume.continuation.finish()
        try #require(await waitUntil(timeout: .seconds(3)) { service.projects[0].currentBranch == "sampled-branch" })
        #expect(service.projects[0].uncommittedFileCount == 3)
        #expect(!service.projects[0].isRunning)
        #expect(service.projects[0].runningProcessPID == nil)
    }

    @Test
    @MainActor
    func nestedDetectedServerClearsStartingStateForManagedRootProject() {
        let service = makeProjectService(
            persistenceRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        )

        var project = Project(
            name: "Portlens",
            path: "/Users/test/Portlens",
            type: .devServer,
            currentBranch: "main",
            startCommand: "pnpm dev:mock"
        )
        project.transitionState = .starting
        service.projects = [project]

        let nestedServer = DevServer(
            pid: 26834,
            processName: "node",
            port: 3000,
            projectPath: "/Users/test/Portlens/app",
            projectName: "app",
            serverType: .nextjs,
            commandLine: "node ./scripts/workspace-next.mjs dev mock"
        )

        service.reconcileDetectedDevServers([nestedServer])

        #expect(service.projects[0].runningProcessPID == 26834)
        #expect(service.projects[0].isRunning)
        #expect(service.projects[0].transitionState == .idle)
    }

    @Test
    @MainActor
    func stoppingDevServerUsesProjectRootScopeWhenStoredPIDIsStale() async {
        let persistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recorder = TestProcessRuntimeRecorder(
            aliveProcessIDs: [111, 99751, 99752, 99767],
            processGroupIDs: [
                111: 111,
                99751: 99365,
                99752: 99365,
                99767: 99365
            ]
        )
        let processService = ProcessService(
            runtime: .init(
                processSnapshots: {
                    [
                        ProjectProcessSnapshot(
                            pid: 111,
                            processGroupID: 111,
                            commandLine: "node /tmp/other-project/dev.mjs",
                            currentWorkingDirectory: "/tmp/other-project"
                        ),
                        ProjectProcessSnapshot(
                            pid: 99751,
                            processGroupID: 99365,
                            commandLine: "pnpm dev:mock",
                            currentWorkingDirectory: "/Users/test/Portlens"
                        ),
                        ProjectProcessSnapshot(
                            pid: 99752,
                            processGroupID: 99365,
                            commandLine: "node ./scripts/workspace-next.mjs dev mock",
                            currentWorkingDirectory: "/Users/test/Portlens"
                        ),
                        ProjectProcessSnapshot(
                            pid: 99767,
                            processGroupID: 99365,
                            commandLine: "next-server (v15.5.18)",
                            currentWorkingDirectory: "/Users/test/Portlens/app"
                        )
                    ]
                },
                processSnapshotForPID: {
                    let snapshotsByPID: [Int32: ProjectProcessSnapshot] = [
                        111: ProjectProcessSnapshot(
                            pid: 111,
                            processGroupID: 111,
                            commandLine: "node /tmp/other-project/dev.mjs",
                            currentWorkingDirectory: "/tmp/other-project"
                        ),
                        99751: ProjectProcessSnapshot(
                            pid: 99751,
                            processGroupID: 99365,
                            commandLine: "pnpm dev:mock",
                            currentWorkingDirectory: "/Users/test/Portlens"
                        ),
                        99752: ProjectProcessSnapshot(
                            pid: 99752,
                            processGroupID: 99365,
                            commandLine: "node ./scripts/workspace-next.mjs dev mock",
                            currentWorkingDirectory: "/Users/test/Portlens"
                        ),
                        99767: ProjectProcessSnapshot(
                            pid: 99767,
                            processGroupID: 99365,
                            commandLine: "next-server (v15.5.18)",
                            currentWorkingDirectory: "/Users/test/Portlens/app"
                        )
                    ]
                    return snapshotsByPID[$0]
                },
                processIDsInGroup: { processGroupID in
                    processGroupID == 99365 ? [99751, 99752, 99767] : [111]
                },
                processGroupID: recorder.processGroupID(for:),
                sendSignalToProcessGroup: recorder.sendGroupSignal(groupID:signal:),
                sendSignalToProcess: recorder.sendProcessSignal(pid:signal:),
                isProcessRunning: { pid in recorder.isRunning(pid: pid) },
                sleep: { _ in }
            )
        )
        let service = makeProjectService(
            persistenceRoot: persistenceRoot,
            processService: processService
        )

        var project = Project(
            name: "Portlens",
            path: "/Users/test/Portlens",
            type: .devServer,
            currentBranch: "main",
            startCommand: "pnpm dev:mock"
        )
        project.isRunning = true
        project.runningProcessPID = 111
        service.projects = [project]

        let result = await service.stopServer(for: project)

        guard case .success = result else {
            Issue.record("expected stopServer to succeed when a descendant process matches the managed project root")
            return
        }

        let updatedProject = service.projects[0]
        #expect(updatedProject.runningProcessPID == nil)
        #expect(updatedProject.isRunning == false)
        #expect(updatedProject.transitionState == .idle)
        #expect(recorder.groupSignals() == [ProcessSignalEvent(target: 99365, signal: SIGINT)])
        #expect(recorder.processSignals().isEmpty)
    }

    @Test
    @MainActor
    func switchingStartupModeWhileStoppedPersistsSelectionWithoutStartingProcess() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)
        let project = Project(
            name: "frontend-app",
            path: isolatedPersistenceRoot.appendingPathComponent("project").path,
            type: .devServer,
            currentBranch: "main",
            startCommand: "pnpm dev",
            availableStartupModes: [
                ProjectStartupMode(id: "dev", displayName: "默认", startCommand: "pnpm dev", source: .autoDetected),
                ProjectStartupMode(id: "dev:mock", displayName: "Mock", startCommand: "pnpm dev:mock", source: .autoDetected)
            ],
            selectedStartupModeID: "dev"
        )
        service.projects = [project]

        let result = await service.switchStartupMode(for: project, to: "dev:mock")

        guard case .success = result else {
            Issue.record("expected switchStartupMode to succeed")
            return
        }

        let updated = service.projects[0]
        #expect(updated.selectedStartupModeID == "dev:mock")
        #expect(updated.startCommand == "pnpm dev:mock")
        #expect(updated.isRunning == false)
    }

    @Test
    @MainActor
    func switchingStartupModeWhileRunningStopsOldProcessAndStartsNewCommand() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let oldProcess = Process()
        oldProcess.executableURL = URL(fileURLWithPath: "/bin/sleep")
        oldProcess.arguments = ["30"]
        try oldProcess.run()
        defer {
            if oldProcess.isRunning {
                oldProcess.terminate()
            }
        }
        let processService = makeProjectScopedTestProcessService(
            snapshots: [
                ProjectProcessSnapshot(
                    pid: oldProcess.processIdentifier,
                    processGroupID: getpgid(oldProcess.processIdentifier),
                    commandLine: "sleep 30",
                    currentWorkingDirectory: projectRoot.path
                )
            ]
        )

        let service = makeProjectService(
            persistenceRoot: isolatedPersistenceRoot,
            processService: processService
        )
        var project = Project(
            name: "portlens-workspace",
            path: projectRoot.path,
            type: .devServer,
            currentBranch: "main",
            startCommand: "sleep 30",
            buildCommand: "",
            cleanCommand: "",
            installCommand: "",
            stopCommand: ProjectCommandSnapshot.managedStopCommand,
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · Next.js + pnpm",
            installStrategy: .never,
            availableStartupModes: [
                ProjectStartupMode(id: "dev", displayName: "默认", startCommand: "sleep 30", source: .autoDetected),
                ProjectStartupMode(id: "dev:mock", displayName: "Mock", startCommand: "touch mode-switched && sleep 0.2", source: .autoDetected)
            ],
            selectedStartupModeID: "dev"
        )
        project.isRunning = true
        project.runningProcessPID = oldProcess.processIdentifier
        service.projects = [project]

        let result = await service.switchStartupMode(for: project, to: "dev:mock")

        guard case .success = result else {
            Issue.record("expected switchStartupMode to begin restart")
            return
        }

        let restarted = await waitUntil(timeout: .seconds(3)) {
            FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("mode-switched").path)
        }

        #expect(restarted)
        #expect(service.projects[0].selectedStartupModeID == "dev:mock")
        #expect(service.projects[0].startCommand == "touch mode-switched && sleep 0.2")
        #expect(service.projects[0].terminalOutput.contains(
            AppLocalizedFormat("terminal.project.startup_mode_changed", "Mock")
        ))
    }

    @Test
    @MainActor
    func refreshRecoversRunningShellProjectFromSingleProcessSnapshot() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("staff-miniapp")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        let processService = makeProjectScopedTestProcessService(
            snapshots: [
                ProjectProcessSnapshot(
                    pid: 7911,
                    processGroupID: 7911,
                    commandLine: "node /opt/pnpm dev:weapp",
                    currentWorkingDirectory: projectRoot.path
                )
            ]
        )
        let service = makeProjectService(
            persistenceRoot: isolatedPersistenceRoot,
            processService: processService
        )
        service.projects = [
            Project(
                name: "staff-miniapp",
                path: projectRoot.path,
                type: .miniApp,
                startCommand: "pnpm dev:weapp"
            )
        ]

        service.refreshAll()
        let recovered = await waitUntil(timeout: .seconds(3)) {
            service.isLoading == false && service.projects[0].isRunning
        }

        #expect(recovered)
        #expect(service.projects[0].runningProcessPID == 7911)
    }

    @Test
    @MainActor
    func replaceAndStartStopsEveryMatchingRuntimeGroupBeforeLaunching() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        let snapshots = [
            ProjectProcessSnapshot(
                pid: 1001,
                processGroupID: 1001,
                commandLine: "/usr/bin/touch restarted",
                currentWorkingDirectory: projectRoot.path
            ),
            ProjectProcessSnapshot(
                pid: 2001,
                processGroupID: 2001,
                commandLine: "sh -c 'touch restarted'",
                currentWorkingDirectory: projectRoot.path
            )
        ]
        let recorder = TestProcessRuntimeRecorder(
            aliveProcessIDs: [1001, 2001],
            processGroupIDs: [1001: 1001, 2001: 2001]
        )
        let processService = ProcessService(
            runtime: .init(
                processSnapshots: { snapshots },
                processSnapshotForPID: { pid in snapshots.first { $0.pid == pid } },
                processIDsInGroup: { groupID in [groupID] },
                processGroupID: recorder.processGroupID(for:),
                sendSignalToProcessGroup: recorder.sendGroupSignal(groupID:signal:),
                sendSignalToProcess: recorder.sendProcessSignal(pid:signal:),
                isProcessRunning: { pid in recorder.isRunning(pid: pid) },
                sleep: { _ in }
            )
        )
        let service = makeProjectService(
            persistenceRoot: isolatedPersistenceRoot,
            processService: processService
        )
        let project = Project(
            name: "staff-miniapp",
            path: projectRoot.path,
            type: .miniApp,
            startCommand: "touch restarted"
        )
        service.projects = [project]

        let result = await service.replaceAndStartServer(for: project)
        let restarted = await waitUntil(timeout: .seconds(3)) {
            FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("restarted").path)
        }

        guard case .success = result else {
            Issue.record("expected replace-and-start to succeed")
            return
        }
        #expect(restarted)
        #expect(Set(recorder.groupSignals().map(\.target)) == [1001, 2001])
    }

    @Test
    @MainActor
    func replaceAndStartRejectsAProjectAlreadyTransitioning() async {
        let persistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = makeProjectService(persistenceRoot: persistenceRoot)
        var project = Project(
            name: "busy-project",
            path: "/Users/test/busy-project",
            type: .devServer,
            startCommand: "pnpm dev"
        )
        project.transitionState = .starting
        service.projects = [project]

        let result = await service.replaceAndStartServer(for: project)

        guard case .failure = result else {
            Issue.record("expected a transitioning project to reject another start")
            return
        }
    }

    @Test
    @MainActor
    func successfulShutdownPreventsLaterProjectStarts() async throws {
        let isolatedPersistenceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: isolatedPersistenceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: isolatedPersistenceRoot) }

        let projectRoot = isolatedPersistenceRoot.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
        let service = makeProjectService(persistenceRoot: isolatedPersistenceRoot)
        let project = Project(
            name: "shutdown-project",
            path: projectRoot.path,
            type: .devServer,
            startCommand: "touch should-not-start"
        )
        service.projects = [project]

        let failures = await service.shutdownAllProjects()
        let result = await service.startServer(for: project)

        #expect(failures.isEmpty)
        #expect(service.isShuttingDown)
        guard case .failure = result else {
            Issue.record("expected startup to be blocked after shutdown begins")
            return
        }
        #expect(FileManager.default.fileExists(
            atPath: projectRoot.appendingPathComponent("should-not-start").path
        ) == false)
    }

    @MainActor
    private func waitUntil(
        timeout: Duration,
        pollInterval: Duration = .milliseconds(50),
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while clock.now < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(for: pollInterval)
        }

        return condition()
    }

    @MainActor
    private func makeProjectService(persistenceRoot: URL) -> ProjectService {
        makeProjectService(
            persistenceRoot: persistenceRoot,
            processService: makeDefaultTestProcessService()
        )
    }

    @MainActor
    private func makeProjectService(
        persistenceRoot: URL,
        processService: ProcessService? = nil,
        notifications: NotificationCenter = .default,
        readStatus: @escaping ProjectService.StatusReader = BackgroundWorker.shared.getProjectStatus(path:pid:)
    ) -> ProjectService {
        let configService = CommandConfigService(
            persistenceService: PersistenceService<CommandConfig>(
                filename: "commandconfigs.json",
                root: .custom(persistenceRoot)
            )
        )
        let resolvedProcessService = processService ?? makeDefaultTestProcessService()

        return ProjectService(
            commandConfigService: configService,
            processService: resolvedProcessService,
            persistenceService: PersistenceService<Project>(
                filename: "projects.json",
                root: .custom(persistenceRoot)
            ),
            notifications: notifications, logService: LogService(initialLogs: []), readStatus: readStatus,
            startupBehavior: .empty
        )
    }

    private func makeDefaultTestProcessService() -> ProcessService {
        ProcessService(
            runtime: .init(
                processSnapshots: { [] },
                processSnapshotForPID: { _ in nil },
                processIDsInGroup: { _ in [] },
                processGroupID: { pid in getpgid(pid) },
                sendSignalToProcessGroup: { processGroupID, signal in
                    kill(-processGroupID, signal)
                },
                sendSignalToProcess: { pid, signal in
                    kill(pid, signal)
                },
                isProcessRunning: { pid in
                    kill(pid, 0) == 0
                },
                sleep: { nanoseconds in
                    try? await Task.sleep(nanoseconds: nanoseconds)
                }
            )
        )
    }

    private func makeProjectScopedTestProcessService(
        snapshots: [ProjectProcessSnapshot]
    ) -> ProcessService {
        let snapshotsByPID = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.pid, $0) })
        let processGroupMemberPIDs = Dictionary(grouping: snapshots, by: \.processGroupID)
            .mapValues { groupSnapshots in
                groupSnapshots.map(\.pid)
            }
        return ProcessService(
            runtime: .init(
                processSnapshots: { snapshots },
                processSnapshotForPID: { pid in
                    snapshotsByPID[pid]
                },
                processIDsInGroup: { processGroupID in
                    processGroupMemberPIDs[processGroupID] ?? []
                },
                processGroupID: { pid in getpgid(pid) },
                sendSignalToProcessGroup: { processGroupID, signal in
                    kill(-processGroupID, signal)
                },
                sendSignalToProcess: { pid, signal in
                    kill(pid, signal)
                },
                isProcessRunning: { pid in
                    kill(pid, 0) == 0
                },
                sleep: { nanoseconds in
                    try? await Task.sleep(nanoseconds: nanoseconds)
                }
            )
        )
    }

    private func makeBrowserRecord(
        store: BrowserInstanceStore,
        instanceName: String,
        projectPath: String,
        port: Int
    ) throws -> BrowserInstanceRecord {
        let profileDirectory = store.profilesDirectoryURL.appendingPathComponent(instanceName, isDirectory: true)
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)

        let record = BrowserInstanceRecord(
            instanceName: instanceName,
            pid: getpid(),
            browserName: "Google Chrome",
            browserBundleID: BrowserType.chrome.bundleId,
            browserAppPath: "/Applications/Google Chrome.app",
            launchedURL: "http://localhost:\(port)",
            debugPort: 9222 + port,
            profileDirectoryPath: profileDirectory.path,
            startedAt: Date(timeIntervalSince1970: 1_716_100_000 + TimeInterval(port)),
            launchTarget: BrowserLaunchTarget(
                launchSource: "project-card",
                serverPort: port,
                projectPath: projectPath
            )
        )

        try store.save(record)
        return record
    }
}

private struct ProcessSignalEvent: Equatable {
    let target: Int32
    let signal: Int32
}

private final class TestProcessRuntimeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var aliveProcessIDs: Set<Int32>
    private let processGroupIDs: [Int32: Int32]
    nonisolated(unsafe) private var recordedGroupSignals: [ProcessSignalEvent] = []
    nonisolated(unsafe) private var recordedProcessSignals: [ProcessSignalEvent] = []

    init(aliveProcessIDs: Set<Int32>, processGroupIDs: [Int32: Int32]) {
        self.aliveProcessIDs = aliveProcessIDs
        self.processGroupIDs = processGroupIDs
    }

    nonisolated
    func processGroupID(for pid: Int32) -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return processGroupIDs[pid] ?? -1
    }

    nonisolated
    func sendGroupSignal(groupID: Int32, signal: Int32) {
        lock.lock()
        defer { lock.unlock() }
        recordedGroupSignals.append(ProcessSignalEvent(target: groupID, signal: signal))
        if signal == SIGINT || signal == SIGTERM || signal == SIGKILL {
            aliveProcessIDs = Set(aliveProcessIDs.filter { processGroupIDs[$0] != groupID })
        }
    }

    nonisolated
    func sendProcessSignal(pid: Int32, signal: Int32) {
        lock.lock()
        defer { lock.unlock() }
        recordedProcessSignals.append(ProcessSignalEvent(target: pid, signal: signal))
        if signal == SIGINT || signal == SIGTERM || signal == SIGKILL {
            aliveProcessIDs.remove(pid)
        }
    }

    nonisolated
    func isRunning(pid: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return aliveProcessIDs.contains(pid)
    }

    nonisolated
    func groupSignals() -> [ProcessSignalEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recordedGroupSignals
    }

    nonisolated
    func processSignals() -> [ProcessSignalEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recordedProcessSignals
    }
}

private final class NotificationRecorder: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = NSLock()
    nonisolated(unsafe) private var timestamps: [ContinuousClock.Instant] = []
    nonisolated(unsafe) private var token: NSObjectProtocol?

    nonisolated
    init(name: Notification.Name, center: NotificationCenter = .default) {
        self.center = center
        self.token = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            self?.record()
        }
    }

    nonisolated
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if let token {
            center.removeObserver(token)
            self.token = nil
        }
    }

    nonisolated
    func eventCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return timestamps.count
    }

    nonisolated
    func firstEventElapsed(since start: ContinuousClock.Instant) -> Duration {
        lock.lock()
        defer { lock.unlock() }
        guard let first = timestamps.first else { return .zero }
        return start.duration(to: first)
    }

    nonisolated
    private func record() {
        lock.lock()
        defer { lock.unlock() }
        timestamps.append(ContinuousClock.now)
    }
}
