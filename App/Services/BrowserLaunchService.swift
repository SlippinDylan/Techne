import AppKit
import Foundation

enum BrowserLaunchError: LocalizedError {
    case launchAlreadyInProgress
    case debugPortUnavailable
    case missingTrackingDirectory

    var errorDescription: String? {
        switch self {
        case .launchAlreadyInProgress:
            return AppLocalized("error.browser.launch_in_progress")
        case .debugPortUnavailable:
            return AppLocalized("error.browser.debug_port_unavailable")
        case .missingTrackingDirectory:
            return AppLocalized("error.browser.tracking_directory_creation_failed")
        }
    }
}

@MainActor
final class BrowserLaunchService {
    private static var activeLaunchKeys: Set<String> = []
    private static var launchingDebugPorts: Set<Int> = []

    private let listeningPortTask: @Sendable (Int) -> Process?
    private let instanceStore: BrowserInstanceStore
    private let openApplication: @MainActor (BrowserLaunchPlan) async throws -> Int32

    init(
        instanceStore: BrowserInstanceStore = BrowserInstanceStore(),
        workspace: NSWorkspace = .shared,
        openApplication: (@MainActor (BrowserLaunchPlan) async throws -> Int32)? = nil,
        listeningPortTask: @escaping @Sendable (Int) -> Process? = SystemProcessInspector.makeListeningPortTask(port:)
    ) {
        self.listeningPortTask = listeningPortTask
        self.instanceStore = instanceStore
        self.openApplication = openApplication ?? { try await Self.open(plan: $0, workspace: workspace).processIdentifier }
    }

    func launchBrowser(_ request: BrowserLaunchRequest) async -> Result<Int32, Error> {
        guard reserveLaunch(for: request.launchKey) else {
            return .failure(BrowserLaunchError.launchAlreadyInProgress)
        }
        var resolvedDebugPort: Int?
        defer {
            if let resolvedDebugPort { Self.launchingDebugPorts.remove(resolvedDebugPort) }
            releaseLaunch(for: request.launchKey)
        }

        var profileDirectoryURL: URL? = nil

        do {
            profileDirectoryURL = request.tracksInstance
                ? try instanceStore.makeUniqueProfileDirectory(named: request.profileDirectoryName)
                : nil
            resolvedDebugPort = try await reserveDebugPort(for: request)
            let plan = try BrowserLaunchPlan(
                request: request,
                profileDirectoryURL: profileDirectoryURL,
                resolvedDebugPort: resolvedDebugPort
            )
            let pid = try await openApplication(plan)

            if request.tracksInstance {
                guard let profileDirectoryURL else {
                    throw BrowserLaunchError.missingTrackingDirectory
                }

                let record = BrowserInstanceRecord(
                    instanceName: profileDirectoryURL.lastPathComponent,
                    pid: pid,
                    browserName: request.browser.type.rawValue,
                    browserBundleID: request.browser.type.bundleId,
                    browserAppPath: request.browser.appPath,
                    launchedURL: request.normalizedURL ?? "",
                    debugPort: resolvedDebugPort,
                    profileDirectoryPath: profileDirectoryURL.path,
                    startedAt: Date(),
                    launchTarget: request.launchTarget
                )
                try instanceStore.save(record)
            }

            NotificationCenter.default.post(name: .browserDidOpen, object: nil)
            return .success(pid)
        } catch {
            if let profileDirectoryURL {
                try? FileManager.default.removeItem(at: profileDirectoryURL)
            }
            return .failure(error)
        }
    }

    private func reserveLaunch(for launchKey: String) -> Bool {
        guard Self.activeLaunchKeys.contains(launchKey) == false else {
            return false
        }

        Self.activeLaunchKeys.insert(launchKey)
        return true
    }

    private func releaseLaunch(for launchKey: String) {
        Self.activeLaunchKeys.remove(launchKey)
    }

    private func reserveDebugPort(for request: BrowserLaunchRequest) async throws -> Int? {
        guard request.tracksInstance else {
            return nil
        }

        let start = max(0, request.requestedDebugPort ?? AppConfig.Browser.defaultDebugPort)
        guard start < AppConfig.Browser.maxPort else { throw BrowserLaunchError.debugPortUnavailable }
        for port in start..<AppConfig.Browser.maxPort {
            guard Self.launchingDebugPorts.insert(port).inserted else { continue }
            var reserved = false
            defer { if !reserved { Self.launchingDebugPorts.remove(port) } }
            guard let available = await isPortAvailable(port) else { throw BrowserLaunchError.debugPortUnavailable }
            // A freshly opened browser can be tracked before its debugging socket starts listening.
            if available, try !instanceStore.loadTrackedInstances(cleanupStale: false).contains(where: { $0.debugPort == port }) {
                reserved = true
                return port
            }
        }
        throw BrowserLaunchError.debugPortUnavailable
    }

    private static func open(plan: BrowserLaunchPlan, workspace: NSWorkspace) async throws -> NSRunningApplication {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = plan.activates
        configuration.createsNewApplicationInstance = plan.createsNewApplicationInstance
        configuration.arguments = plan.arguments

        if plan.urlsToOpen.isEmpty {
            return try await workspace.openApplication(
                at: plan.applicationURL,
                configuration: configuration
            )
        }

        return try await workspace.open(
            plan.urlsToOpen,
            withApplicationAt: plan.applicationURL,
            configuration: configuration
        )
    }

    /// 检查端口是否可用
    /// - Parameter port: 要检查的端口号
    /// - Returns: true 表示端口可用，false 表示端口被占用，nil 表示无法确定
    /// - Note: 这是一个 nonisolated 方法，可以在后台线程安全调用
    nonisolated func isPortAvailable(_ port: Int) async -> Bool? {
        guard let task = listeningPortTask(port) else {
            return nil
        }

        do {
            let result = try await ProcessUtils.runAndCapture(task)
            if result.terminationStatus == 1 && result.standardError.isEmpty { return true }
            guard result.terminationStatus == 0 else { return nil }
            return result.standardOutput.isEmpty
        } catch {
            return nil
        }
    }

    /// 查找可用端口
    /// - Parameter startingFrom: 起始端口号
    /// - Returns: 可用的端口号，如果没有找到返回 nil
    /// - Note: 这是一个 nonisolated 方法，可以在后台线程安全调用
    nonisolated func findAvailablePort(startingFrom: Int = 9222) async -> Int? {
        var port = max(0, startingFrom)

        while port < AppConfig.Browser.maxPort {
            guard let available = await isPortAvailable(port) else { return nil }
            if available {
                return port
            }
            port += 1
        }

        return nil
    }
}
