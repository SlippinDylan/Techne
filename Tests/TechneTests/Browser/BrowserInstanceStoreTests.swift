import Darwin
import Foundation
import Testing
@testable import Techne

struct BrowserInstanceStoreTests {
    enum CloseScenario: CaseIterable {
        case matching, ignoresTermination, reusedPID, differentApplication
    }

    @Test(arguments: CloseScenario.allCases) @MainActor
    func browserNotificationUpdatesInstancesAndCloseReportsProcessOutcome(scenario: CloseScenario) async throws {
        let session = PreviewPersistenceSession()
        let root = session.persistenceRoot.directoryURL.appending(path: "browser profiles")
        let store = BrowserInstanceStore(rootDirectoryURL: root)
        let center = NotificationCenter()
        let profile = try store.makeUniqueProfileDirectory(named: "fixture")
        let process = Process()
        let service = ChromeDetectionService(instanceStore: store, notifications: center, logService: LogService(initialLogs: [])) { pid in
            pid == process.processIdentifier ? FixtureBrowserProcess(process: process) : nil
        }
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let trap = scenario == .ignoresTermination ? "trap '' TERM; " : ""
        let argument = "--user-data-dir=\(profile.path)"
        process.arguments = ["-c", trap + "touch ready; read -r line", "fixture",
                             scenario == .reusedPID ? argument + "-other" : argument]
        process.standardInput = Pipe()
        process.currentDirectoryURL = root
        try process.run()
        let pid = process.processIdentifier
        defer {
            if process.isRunning { kill(pid, SIGKILL) }
            process.waitUntilExit()
        }
        try store.save(.init(instanceName: profile.lastPathComponent, pid: pid, browserName: "Fixture",
                             browserBundleID: scenario == .differentApplication ? "other.bundle" : "fixture.bundle", browserAppPath: "/bin/sh", launchedURL: "", debugPort: nil,
                             profileDirectoryPath: profile.path, startedAt: Date(), launchTarget: nil))
        center.post(name: .browserDidOpen, object: nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while service.instances.isEmpty || !FileManager.default.fileExists(atPath: root.appending(path: "ready").path) {
            guard ContinuousClock.now < deadline else { Issue.record("The tracked process was not detected"); return }
            try await Task.sleep(for: .milliseconds(25))
        }
        let instance = try #require(service.instances.first)
        try #require(instance.id == pid)
        if scenario == .reusedPID || scenario == .differentApplication {
            do {
                try await service.killInstance(instance)
                Issue.record("A stale record must report a failure")
            } catch {
                #expect(error.localizedDescription.contains(AppLocalizedFormat("error.browser.stale_instance", instance.displayName)))
            }
            #expect(process.isRunning)
            #expect(try store.loadTrackedInstances().isEmpty)
            #expect(FileManager.default.fileExists(atPath: profile.path))
        } else if scenario == .ignoresTermination {
            await #expect(throws: ProjectServiceError.self) { try await service.killInstance(instance) }
            #expect(process.isRunning)
        } else {
            try await service.killInstance(instance)
            process.waitUntilExit()
        }
        let refreshDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while service.isLoading {
            guard ContinuousClock.now < refreshDeadline else { Issue.record("Instance refresh did not finish"); return }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(service.instances.contains { $0.id == pid } == (scenario == .ignoresTermination))
    }

    @Test
    func trackedInstanceRoundTripsThroughStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let profileDirectory = root.appendingPathComponent("profiles/browser-1")
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)

        let store = BrowserInstanceStore(rootDirectoryURL: root)
        let record = BrowserInstanceRecord(
            instanceName: "browser-1",
            pid: getpid(),
            browserName: "Google Chrome",
            browserBundleID: BrowserType.chrome.bundleId,
            browserAppPath: "/Applications/Google Chrome.app",
            launchedURL: "http://localhost:5173",
            debugPort: 9333,
            profileDirectoryPath: profileDirectory.path,
            startedAt: Date(timeIntervalSince1970: 1_716_000_000),
            launchTarget: BrowserLaunchTarget(
                launchSource: "project-card",
                serverPort: 5173,
                projectPath: "/Users/test/project"
            )
        )

        try store.save(record)
        let loaded = try store.loadTrackedInstances()

        #expect(loaded == [record])

        try store.removeTrackedInstance(named: record.instanceName, profileDirectoryPath: record.profileDirectoryPath)
        let reloaded = try store.loadTrackedInstances()

        #expect(reloaded.isEmpty)
    }

    @Test
    func noURLRecordStillMatchesServerViaLaunchTarget() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let profileDirectory = root.appendingPathComponent("profiles/browser-2")
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)

        let store = BrowserInstanceStore(rootDirectoryURL: root)
        let record = BrowserInstanceRecord(
            instanceName: "browser-2",
            pid: getpid(),
            browserName: "Google Chrome",
            browserBundleID: BrowserType.chrome.bundleId,
            browserAppPath: "/Applications/Google Chrome.app",
            launchedURL: "",
            debugPort: 9333,
            profileDirectoryPath: profileDirectory.path,
            startedAt: Date(timeIntervalSince1970: 1_716_000_001),
            launchTarget: BrowserLaunchTarget(
                launchSource: "server-card",
                serverPort: 5173,
                projectPath: "/Users/test/project"
            )
        )

        try store.save(record)
        let loaded = try store.loadTrackedInstances()
        let instance = try #require(loaded.first?.makeChromeInstance())
        let server = DevServer(
            pid: 111,
            processName: "node",
            port: 5173,
            projectPath: "/Users/test/project",
            projectName: "project",
            serverType: .vite,
            commandLine: "node"
        )

        #expect(instance.isRelated(to: server))
    }

    @Test
    func legacyURLOnlyRecordStillMatchesServer() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let profileDirectory = root.appendingPathComponent("profiles/browser-3")
        try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)

        let instanceName = "browser-3"
        try """
        INSTANCE_NAME="browser-3"
        INSTANCE_BROWSER_NAME="Google Chrome"
        INSTANCE_BROWSER_BUNDLE_ID="\(BrowserType.chrome.bundleId)"
        INSTANCE_BROWSER_APP_PATH="/Applications/Google Chrome.app"
        INSTANCE_URL="http://localhost:4173"
        INSTANCE_DEBUG_PORT="9333"
        INSTANCE_PROFILE_DIR="\(profileDirectory.path)"
        INSTANCE_STARTED_AT="2026-05-21T00:00:00Z"
        """.write(
            to: root.appendingPathComponent("\(instanceName).config"),
            atomically: true,
            encoding: .utf8
        )
        try "\(getpid())".write(
            to: root.appendingPathComponent("\(instanceName).pid"),
            atomically: true,
            encoding: .utf8
        )

        let store = BrowserInstanceStore(rootDirectoryURL: root)
        let loaded = try store.loadTrackedInstances()
        let instance = try #require(loaded.first?.makeChromeInstance())
        let server = DevServer(
            pid: 222,
            processName: "node",
            port: 4173,
            projectPath: "/Users/other/project",
            projectName: "legacy",
            serverType: .vite,
            commandLine: "node"
        )

        #expect(instance.isRelated(to: server))
    }

    @Test
    func loadTrackedInstancesSkipsCorruptedActiveRecordAndKeepsHealthyOnes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let healthyProfile = root.appendingPathComponent("profiles/healthy")
        try FileManager.default.createDirectory(at: healthyProfile, withIntermediateDirectories: true)

        let store = BrowserInstanceStore(rootDirectoryURL: root)
        let healthyRecord = BrowserInstanceRecord(
            instanceName: "healthy",
            pid: getpid(),
            browserName: "Google Chrome",
            browserBundleID: BrowserType.chrome.bundleId,
            browserAppPath: "/Applications/Google Chrome.app",
            launchedURL: "http://localhost:3000",
            debugPort: 9222,
            profileDirectoryPath: healthyProfile.path,
            startedAt: Date(timeIntervalSince1970: 1_716_000_002),
            launchTarget: BrowserLaunchTarget(
                launchSource: "project-card",
                serverPort: 3000,
                projectPath: "/Users/test/project"
            )
        )
        try store.save(healthyRecord)

        try "\(getpid())".write(
            to: root.appendingPathComponent("missing-config.pid"),
            atomically: true,
            encoding: .utf8
        )
        try """
        INSTANCE_NAME="broken"
        INSTANCE_URL="http://localhost:9999"
        """.write(
            to: root.appendingPathComponent("broken-config.config"),
            atomically: true,
            encoding: .utf8
        )
        try "\(getpid())".write(
            to: root.appendingPathComponent("broken-config.pid"),
            atomically: true,
            encoding: .utf8
        )

        let loaded = try store.loadTrackedInstances()

        #expect(loaded == [healthyRecord])
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("missing-config.pid").path) == false)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("broken-config.pid").path) == false)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("broken-config.config").path) == false)
    }

    @Test
    func defaultRootDirectoryUsesApplicationSupportBrowsersFolder() {
        let resolved = BrowserInstanceStore.defaultRootDirectoryURL(bundleIdentifier: "studio.slippindylan.Techne")
        let expected = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio.slippindylan.Techne", isDirectory: true)
            .appendingPathComponent("browsers", isDirectory: true)
        #expect(resolved.standardizedFileURL == expected.standardizedFileURL)
    }

    @Test
    func migratesIdleLegacyDirectoryToApplicationSupportAndSkipsWhenLiveProcessExists() throws {
        let session = PreviewPersistenceSession()
        let base = session.persistenceRoot.directoryURL

        let idleLegacy = base.appendingPathComponent("idle-legacy", isDirectory: true)
        let idleMarker = idleLegacy.appendingPathComponent("profiles/saved-profile", isDirectory: true)
        try FileManager.default.createDirectory(at: idleMarker, withIntermediateDirectories: true)
        try "marker".write(
            to: idleMarker.appendingPathComponent("Preferences"),
            atomically: true,
            encoding: .utf8
        )
        let idleTarget = base.appendingPathComponent("app-support/browsers", isDirectory: true)
        let idleStore = BrowserInstanceStore(rootDirectoryURL: idleTarget, legacyRootDirectoryURL: idleLegacy)
        _ = try idleStore.loadTrackedInstances()
        #expect(FileManager.default.fileExists(atPath: idleLegacy.path) == false)
        #expect(FileManager.default.fileExists(atPath: idleTarget.appendingPathComponent("profiles/saved-profile/Preferences").path))

        let activeLegacy = base.appendingPathComponent("active-legacy", isDirectory: true)
        try FileManager.default.createDirectory(at: activeLegacy, withIntermediateDirectories: true)
        try "\(getpid())".write(
            to: activeLegacy.appendingPathComponent("live-instance.pid"),
            atomically: true,
            encoding: .utf8
        )
        let activeTarget = base.appendingPathComponent("app-support-active/browsers", isDirectory: true)
        let activeStore = BrowserInstanceStore(rootDirectoryURL: activeTarget, legacyRootDirectoryURL: activeLegacy)
        _ = try activeStore.loadTrackedInstances(cleanupStale: false)
        #expect(FileManager.default.fileExists(atPath: activeLegacy.appendingPathComponent("live-instance.pid").path))
    }
}

private struct FixtureBrowserProcess: BrowserTerminationTarget {
    let process: Process
    let bundleIdentifier: String? = "fixture.bundle"
    var isTerminated: Bool { !process.isRunning }
    func terminate() -> Bool {
        process.terminate()
        return true
    }
}
