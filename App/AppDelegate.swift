//
//  AppDelegate.swift
//  Techne
//  应用生命周期管理
//

import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let relaunchController: ApplicationRelaunchController
    private let flushLogs: () -> Void
    private let reopenApplication: () -> Void
    private var statusItemController: StatusItemController?

    override init() {
        flushLogs = { LogService.shared.flush() }
        relaunchController = .shared
        reopenApplication = Self.reopenCurrentApplication
        super.init()
    }

    init(
        relaunchController: ApplicationRelaunchController,
        flushLogs: @escaping () -> Void = { LogService.shared.flush() },
        reopenApplication: @escaping () -> Void
    ) {
        self.flushLogs = flushLogs
        self.relaunchController = relaunchController
        self.reopenApplication = reopenApplication
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let statusItemController = StatusItemController()
        statusItemController.start()
        self.statusItemController = statusItemController

        // 检测启动方式，开机自启动时不显示窗口
        if wasLaunchedAsLoginItem() {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                MainWindowNavigationCoordinator.shared.closeMainWindow()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowNavigationCoordinator.shared.showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        flushLogs()
        guard relaunchController.consumeRelaunchRequest() else {
            return
        }

        reopenApplication()
    }

    private static func reopenCurrentApplication() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
    }

    private func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }
        return event.eventID == kAEOpenApplication &&
               event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
