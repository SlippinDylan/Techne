import AppKit
import Testing
@testable import Relay

struct MainWindowCoordinatorTests {
    @Test
    @MainActor
    func reusesExistingMainWindowWithoutRequestingAnotherOpen() {
        let existingWindow = NSWindow()
        existingWindow.identifier = NSUserInterfaceItemIdentifier("main")

        let coordinator = MainWindowCoordinator(
            findWindow: { _ in existingWindow },
            activateApp: { },
            openWindow: { Issue.record("openWindow should not be called") },
            focusWindow: { window in
                #expect(window === existingWindow)
            }
        )

        coordinator.showMainWindow()
    }

    @Test
    @MainActor
    func opensMainWindowWhenNoExistingWindowIsAvailable() {
        var openCount = 0

        let coordinator = MainWindowCoordinator(
            findWindow: { _ in nil },
            activateApp: { },
            openWindow: { openCount += 1 },
            focusWindow: { _ in }
        )

        coordinator.showMainWindow()

        #expect(openCount == 1)
    }

    @Test
    @MainActor
    func focusesMainWindowCreatedByOpenAction() {
        var openedWindow: NSWindow?
        var focusedWindow: NSWindow?

        let coordinator = MainWindowCoordinator(
            findWindow: { _ in openedWindow },
            activateApp: { },
            openWindow: {
                openedWindow = NSWindow()
                openedWindow?.identifier = NSUserInterfaceItemIdentifier("main")
            },
            focusWindow: { focusedWindow = $0 }
        )

        coordinator.showMainWindow()

        #expect(focusedWindow === openedWindow)
    }

    @Test
    @MainActor
    func closesOnlyTheExistingMainWindow() {
        let existingWindow = NSWindow()
        existingWindow.identifier = NSUserInterfaceItemIdentifier("main")
        var closedWindow: NSWindow?

        let coordinator = MainWindowCoordinator(
            findWindow: { _ in existingWindow },
            activateApp: { Issue.record("close should not activate the application") },
            openWindow: { Issue.record("close should not open a window") },
            focusWindow: { _ in Issue.record("close should not focus a window") },
            closeWindow: { closedWindow = $0 }
        )

        coordinator.closeMainWindow()

        #expect(closedWindow === existingWindow)
    }

    @Test
    @MainActor
    func showMainWindowImmediatelyOpensMissingWindowWithoutDependingOnMenuBarLifecycle() {
        var openCount = 0
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: { },
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )
        navigation.registerOpenMainWindowAction {
            openCount += 1
        }

        navigation.showMainWindow()

        #expect(openCount == 1)
    }

    @Test
    @MainActor
    func lateOpenActionRegistrationDoesNotReplayEarlierReopenRequest() {
        var openCount = 0
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: { },
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )

        navigation.showMainWindow()

        navigation.registerOpenMainWindowAction {
            openCount += 1
        }

        #expect(openCount == 0)
    }

    @Test
    @MainActor
    func showMainWindowSelectingSidebarStoresAtomicNavigationIntentUntilConsumed() {
        var openCount = 0
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: { },
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )
        navigation.registerOpenMainWindowAction {
            openCount += 1
        }

        navigation.showMainWindow(selecting: .miniApp)

        #expect(openCount == 1)
        #expect(navigation.consumePendingSidebarItem() == .miniApp)
        #expect(navigation.consumePendingSidebarItem() == nil)
    }

    @Test
    @MainActor
    func requestSettingsPaneStoresTargetPaneUntilConsumed() {
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: { },
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )

        navigation.requestSettingsPane(.about)

        #expect(navigation.consumePendingSidebarItem() == nil)
        #expect(navigation.consumePendingSettingsPane() == .about)
        #expect(navigation.consumePendingSettingsPane() == nil)
    }

    @Test
    @MainActor
    func defaultFocusWindowPreservesFullScreenPrimaryCollectionBehavior() {
        let window = NSWindow()
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.collectionBehavior = [.fullScreenPrimary]

        let coordinator = MainWindowCoordinator(
            findWindow: { _ in window },
            activateApp: {},
            openWindow: {}
        )

        coordinator.showMainWindow()

        #expect(window.collectionBehavior.contains(.fullScreenPrimary))
        #expect(window.collectionBehavior.contains(.fullScreenAuxiliary) == false)
    }

    @Test
    @MainActor
    func loginItemInitialWindowSuppressionIsConsumedOnceAndClearedOnShowMainWindow() {
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: {},
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )

        navigation.suppressInitialWindowPresentation()
        #expect(navigation.consumeInitialWindowSuppression() == true)
        #expect(navigation.consumeInitialWindowSuppression() == false)

        navigation.suppressInitialWindowPresentation()
        navigation.showMainWindow()
        #expect(navigation.consumeInitialWindowSuppression() == false)
    }

    @Test
    @MainActor
    func handleLoginItemLaunchClearsSuppressionWhenWindowAlreadyExists() {
        let window = NSWindow()
        window.identifier = NSUserInterfaceItemIdentifier("main")
        var closeCount = 0
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in window },
                    activateApp: {},
                    openWindow: openWindow,
                    focusWindow: { _ in },
                    closeWindow: { _ in closeCount += 1 }
                )
            }
        )

        navigation.handleLoginItemLaunch()

        #expect(closeCount == 1)
        #expect(navigation.shouldSuppressInitialWindowPresentation == false)
        #expect(navigation.consumeInitialWindowSuppression() == false)
    }

    @Test
    @MainActor
    func handleLoginItemLaunchSuppressesUntilConsumedWhenWindowNotYetCreated() {
        let navigation = MainWindowNavigationCoordinator(
            makeWindowCoordinator: { openWindow in
                MainWindowCoordinator(
                    findWindow: { _ in nil },
                    activateApp: {},
                    openWindow: openWindow,
                    focusWindow: { _ in }
                )
            }
        )

        navigation.handleLoginItemLaunch()

        #expect(navigation.shouldSuppressInitialWindowPresentation == true)
        #expect(navigation.consumeInitialWindowSuppression() == true)
        #expect(navigation.consumeInitialWindowSuppression() == false)
    }
}
