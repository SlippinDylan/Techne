import AppKit

@MainActor
final class ApplicationQuitCoordinator {
    typealias ShutdownHandler = @MainActor () async -> [ProjectShutdownFailure]
    typealias RunningProjectCountHandler = @MainActor () -> Int
    typealias QuitConfirmation = @MainActor (Int) -> Bool
    typealias FailurePresenter = @MainActor ([ProjectShutdownFailure]) -> Void

    static let shared = ApplicationQuitCoordinator()

    private var shutdownHandler: ShutdownHandler?
    private var runningProjectCountHandler: RunningProjectCountHandler?
    private let terminateApplication: () -> Void
    private let confirmQuit: QuitConfirmation
    private let presentFailures: FailurePresenter
    private(set) var isQuitting = false
    private(set) var isPreparedForTermination = false
    private(set) var isExternalRelaunchPending = false

    init(
        terminateApplication: @escaping () -> Void = { NSApp.terminate(nil) },
        confirmQuit: @escaping QuitConfirmation = { runningCount in
            ApplicationQuitCoordinator.confirmDefaultQuit(runningProjectCount: runningCount)
        },
        presentFailures: @escaping FailurePresenter = { failures in
            ApplicationQuitCoordinator.present(failures)
        }
    ) {
        self.terminateApplication = terminateApplication
        self.confirmQuit = confirmQuit
        self.presentFailures = presentFailures
    }

    func register(projectService: ProjectService) {
        shutdownHandler = { [weak projectService] in
            guard let projectService else {
                return []
            }
            return await projectService.shutdownAllProjects()
        }
        runningProjectCountHandler = { [weak projectService] in
            guard let projectService else {
                return 0
            }
            return projectService.projects.filter { $0.isRunning && $0.runtimeKind == .shell }.count
        }
    }

    func registerShutdownHandler(_ handler: @escaping ShutdownHandler) {
        shutdownHandler = handler
    }

    func registerRunningProjectCountHandler(_ handler: @escaping RunningProjectCountHandler) {
        runningProjectCountHandler = handler
    }

    func markExternalRelaunchPending() {
        isExternalRelaunchPending = true
    }

    func clearExternalRelaunchPending() {
        isExternalRelaunchPending = false
    }

    func requestQuit() {
        Task {
            if await prepareForTermination() { terminateApplication() }
        }
    }

    func handleApplicationShouldTerminate(
        requiresConfirmation: Bool = true,
        reply: @escaping @MainActor (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        if isPreparedForTermination {
            return .terminateNow
        }
        guard !isQuitting else {
            return .terminateCancel
        }

        if requiresConfirmation && !isExternalRelaunchPending {
            let runningCount = runningProjectCountHandler?() ?? 0
            guard confirmQuit(runningCount) else {
                return .terminateCancel
            }
        }

        Task {
            let shouldTerminate = await prepareForTermination()
            if shouldTerminate {
                isExternalRelaunchPending = false
            }
            reply(shouldTerminate)
        }
        return .terminateLater
    }

    func prepareForTermination() async -> Bool {
        guard !isQuitting else { return false }
        isQuitting = true
        let failures = await shutdownHandler?() ?? []
        guard failures.isEmpty else {
            isQuitting = false
            isPreparedForTermination = false
            presentFailures(failures)
            return false
        }
        isPreparedForTermination = true
        return true
    }

    private static func confirmDefaultQuit(runningProjectCount: Int) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLocalized("确定要退出 Relay 吗？")
        alert.informativeText = runningProjectCount > 0
            ? AppLocalizedFormat("当前有 %lld 个正在运行的开发服务，退出后将停止这些受管理服务。", Int64(max(0, runningProjectCount)))
            : AppLocalized("退出后将停止仍在运行的受管理开发服务并关闭 Relay。")
        let cancelButton = alert.addButton(withTitle: AppLocalized("取消"))
        cancelButton.keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: AppLocalized("退出"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func present(_ failures: [ProjectShutdownFailure]) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLocalized("退出 Relay")
        alert.informativeText = failures
            .map { "\($0.projectName): \($0.message)" }
            .joined(separator: "\n")
        alert.addButton(withTitle: AppLocalized("确定"))
        alert.runModal()
    }
}
