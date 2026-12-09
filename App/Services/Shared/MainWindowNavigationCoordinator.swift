import Observation

@Observable
@MainActor
final class MainWindowNavigationCoordinator {
    static let shared = MainWindowNavigationCoordinator()

    private let makeWindowCoordinator: (@escaping () -> Void) -> MainWindowCoordinator
    private var openMainWindowAction: (() -> Void)?

    private(set) var pendingSidebarItem: SidebarItem?
    private(set) var pendingSettingsPane: SettingsPane?
    private(set) var selectionRevision = 0
    private(set) var shouldSuppressInitialWindowPresentation = false

    init(
        makeWindowCoordinator: @escaping (@escaping () -> Void) -> MainWindowCoordinator = { openWindow in
            MainWindowCoordinator(openWindow: openWindow)
        }
    ) {
        self.makeWindowCoordinator = makeWindowCoordinator
    }

    func registerOpenMainWindowAction(_ action: @escaping () -> Void) {
        openMainWindowAction = action
    }

    func requestSettingsPane(_ pane: SettingsPane) {
        pendingSettingsPane = pane
        selectionRevision &+= 1
    }

    func showMainWindow(
        selecting sidebarItem: SidebarItem? = nil,
        settingsPane: SettingsPane? = nil
    ) {
        shouldSuppressInitialWindowPresentation = false
        if let settingsPane {
            pendingSettingsPane = settingsPane
        }
        if let sidebarItem {
            pendingSidebarItem = sidebarItem
            selectionRevision &+= 1
        }

        let openMainWindowAction = openMainWindowAction ?? { }
        makeWindowCoordinator(openMainWindowAction).showMainWindow()
    }

    func suppressInitialWindowPresentation() {
        shouldSuppressInitialWindowPresentation = true
    }

    func consumeInitialWindowSuppression() -> Bool {
        defer { shouldSuppressInitialWindowPresentation = false }
        return shouldSuppressInitialWindowPresentation
    }

    @discardableResult
    func closeMainWindow() -> Bool {
        makeWindowCoordinator(openMainWindowAction ?? { }).closeMainWindow()
    }

    func handleLoginItemLaunch() {
        if closeMainWindow() {
            shouldSuppressInitialWindowPresentation = false
        } else {
            shouldSuppressInitialWindowPresentation = true
        }
    }

    func consumePendingSidebarItem() -> SidebarItem? {
        defer { pendingSidebarItem = nil }
        return pendingSidebarItem
    }

    func consumePendingSettingsPane() -> SettingsPane? {
        defer { pendingSettingsPane = nil }
        return pendingSettingsPane
    }
}
