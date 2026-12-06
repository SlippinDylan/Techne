import AppKit

@MainActor
final class ApplicationQuitCoordinator {
    typealias ShutdownHandler = @MainActor () async -> [ProjectShutdownFailure]
    typealias FailurePresenter = @MainActor ([ProjectShutdownFailure]) -> Void

    static let shared = ApplicationQuitCoordinator()

    private var shutdownHandler: ShutdownHandler?
    private let terminateApplication: () -> Void
    private let presentFailures: FailurePresenter
    private(set) var isQuitting = false

    init(
        terminateApplication: @escaping () -> Void = { NSApp.terminate(nil) },
        presentFailures: @escaping FailurePresenter = { failures in
            ApplicationQuitCoordinator.present(failures)
        }
    ) {
        self.terminateApplication = terminateApplication
        self.presentFailures = presentFailures
    }

    func register(projectService: ProjectService) {
        shutdownHandler = { [weak projectService] in
            guard let projectService else {
                return []
            }
            return await projectService.shutdownAllProjects()
        }
    }

    func registerShutdownHandler(_ handler: @escaping ShutdownHandler) {
        shutdownHandler = handler
    }

    func requestQuit() {
        Task {
            if await prepareForTermination() { terminateApplication() }
        }
    }

    func prepareForTermination() async -> Bool {
        guard !isQuitting else { return false }
        isQuitting = true
        let failures = await shutdownHandler?() ?? []
        guard failures.isEmpty else {
            isQuitting = false
            presentFailures(failures)
            return false
        }
        return true
    }

    private static func present(_ failures: [ProjectShutdownFailure]) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppLocalized("退出 Techne")
        alert.informativeText = failures
            .map { "\($0.projectName): \($0.message)" }
            .joined(separator: "\n")
        alert.addButton(withTitle: AppLocalized("确定"))
        alert.runModal()
    }
}
