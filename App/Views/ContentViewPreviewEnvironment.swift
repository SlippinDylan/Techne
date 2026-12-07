import SwiftUI

extension ContentView {
    @MainActor
    static func preview() -> some View {
        ContentViewPreviewEnvironment.make()
    }
}

struct ContentViewPreviewEnvironment: View {
    private let previewPersistenceSession: PreviewPersistenceSession
    let commandConfigService: CommandConfigService
    let projectService: ProjectService
    let browserDetection: ChromeDetectionService
    let browserLauncher: BrowserLaunchService
    let navigationCoordinator: MainWindowNavigationCoordinator

    var persistenceRoot: PersistenceRoot {
        previewPersistenceSession.persistenceRoot
    }

    @MainActor
    static func make(
        fileManager: FileManager = .default,
        navigationCoordinator: MainWindowNavigationCoordinator = MainWindowNavigationCoordinator()
    ) -> ContentViewPreviewEnvironment {
        let previewPersistenceSession = PreviewPersistenceSession(fileManager: fileManager)
        let persistenceRoot = previewPersistenceSession.persistenceRoot
        let commandConfigService = CommandConfigService(
            persistenceService: PersistenceService<CommandConfig>(
                filename: "commandconfigs.json",
                root: persistenceRoot
            )
        )
        let projectService = ProjectService(
            commandConfigService: commandConfigService,
            persistenceService: PersistenceService<Project>(
                filename: "projects.json",
                root: persistenceRoot
            ),
            startupBehavior: .empty
        )

        let store = BrowserInstanceStore(rootDirectoryURL: persistenceRoot.directoryURL.appending(path: "browsers"))
        return ContentViewPreviewEnvironment(
            previewPersistenceSession: previewPersistenceSession,
            commandConfigService: commandConfigService,
            projectService: projectService,
            browserDetection: ChromeDetectionService(instanceStore: store, logService: LogService(initialLogs: [])),
            browserLauncher: BrowserLaunchService(instanceStore: store),
            navigationCoordinator: navigationCoordinator
        )
    }

    @MainActor
    var body: some View {
        ContentView(
            commandConfigService: commandConfigService,
            projectService: projectService,
            updateController: ApplicationUpdateController(updaterEnabled: false),
            browserLaunchService: browserLauncher
        )
        .environment(LaunchSettings.shared)
        .environment(navigationCoordinator)
        .environment(DevServerDetectionService(logService: LogService(initialLogs: []), scan: { [] }))
        .environment(browserDetection)
    }
}
#Preview {
    ContentView.preview()
}
