import SwiftUI

extension ContentView {
    @MainActor
    static func preview() -> some View {
        ContentViewPreviewEnvironment.make().makeView()
    }
}

struct ContentViewPreviewEnvironment {
    private let previewPersistenceSession: PreviewPersistenceSession
    let commandConfigService: CommandConfigService
    let projectService: ProjectService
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

        return ContentViewPreviewEnvironment(
            previewPersistenceSession: previewPersistenceSession,
            commandConfigService: commandConfigService,
            projectService: projectService,
            navigationCoordinator: navigationCoordinator
        )
    }

    @MainActor
    func makeView() -> some View {
        ContentView(
            commandConfigService: commandConfigService,
            projectService: projectService,
            updateController: ApplicationUpdateController(updaterEnabled: false),
            browserLaunchService: BrowserLaunchService()
        )
        .environment(LaunchSettings.shared)
        .environment(navigationCoordinator)
        .environment(DevServerDetectionService())
        .environment(ChromeDetectionService())
    }
}
#Preview {
    ContentView.preview()
}
