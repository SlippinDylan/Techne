import Foundation
import Testing
@testable import Techne

struct ContentViewPreviewTests {
    @Test
    func sidebarGroupsKeepUtilityNavigationAtTheBottomInRequiredOrder() {
        #expect(SidebarItem.primaryItems == [.devEnvironment, .miniApp, .adbDeploy])
        #expect(SidebarItem.utilityItems == [.settings, .logs])
        #expect(SettingsPane.allCases == [.general, .about])
    }

    @MainActor
    @Test
    func previewEnvironmentRetainsInjectedNavigationCoordinator() {
        let navigationCoordinator = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { _ in
                MainWindowCoordinator(
                    activateApp: {},
                    openWindow: {}
                )
            }
        )
        let environment = ContentViewPreviewEnvironment.make(
            navigationCoordinator: navigationCoordinator
        )
        #expect(environment.navigationCoordinator === navigationCoordinator)
    }

    @MainActor
    @Test
    func previewEnvironmentUsesTemporaryPersistenceAndSkipsStartupRefresh() {
        let environment = ContentViewPreviewEnvironment.make()

        #expect(environment.persistenceRoot.directoryURL.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        #expect(environment.projectService.projects.isEmpty)
        #expect(environment.projectService.isLoading == false)
    }

    @MainActor
    @Test
    func previewBrowserRefreshCreatesItsStoreInsideThePreviewSession() async throws {
        let environment = ContentViewPreviewEnvironment.make()
        let profiles = BrowserInstanceStore(
            rootDirectoryURL: environment.persistenceRoot.directoryURL.appending(path: "browsers")
        ).profilesDirectoryURL
        environment.browserDetection.refresh()
        let deadline = ContinuousClock.now + .seconds(5)
        while environment.browserDetection.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: profiles.path))
        #expect(environment.browserDetection.instances.isEmpty)
    }

    @MainActor
    @Test
    func previewEnvironmentReleasesItsTemporaryPersistenceDirectory() {
        var environment: ContentViewPreviewEnvironment? = ContentViewPreviewEnvironment.make()
        let persistenceDirectory = try! #require(environment?.persistenceRoot.directoryURL)

        #expect(FileManager.default.fileExists(atPath: persistenceDirectory.path))

        environment = nil

        #expect(FileManager.default.fileExists(atPath: persistenceDirectory.path) == false)
    }

    @Test
    func projectAndMenuDestinationsRoundTripThroughStorage() {
        let destinations = SidebarItem.allCases.map(WorkspaceDestination.page)
            + ProjectType.allCases.map { WorkspaceDestination.project(UUID(), $0) }
        for destination in destinations {
            #expect(WorkspaceDestination(rawValue: destination.rawValue) == destination)
        }
        #expect(WorkspaceDestination(rawValue: "obsolete") == nil)
    }
}
