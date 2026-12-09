//
//  AppDelegate.swift
//  Relay
//  应用生命周期管理
//

import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let relaunchController: ApplicationRelaunchController
    private let quitCoordinator: ApplicationQuitCoordinator
    private let flushLogs: () -> Void
    private let reopenApplication: () -> Void
    private let replyToTermination: @MainActor (Bool) -> Void

    override init() {
        flushLogs = { LogService.shared.flush() }
        relaunchController = .shared
        quitCoordinator = .shared
        reopenApplication = Self.reopenCurrentApplication
        replyToTermination = { NSApp.reply(toApplicationShouldTerminate: $0) }
        super.init()
    }

    init(
        relaunchController: ApplicationRelaunchController,
        quitCoordinator: ApplicationQuitCoordinator = .shared,
        flushLogs: @escaping () -> Void = { LogService.shared.flush() },
        reopenApplication: @escaping () -> Void,
        replyToTermination: @escaping @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    ) {
        self.flushLogs = flushLogs
        self.relaunchController = relaunchController
        self.quitCoordinator = quitCoordinator
        self.reopenApplication = reopenApplication
        self.replyToTermination = replyToTermination
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if relaunchController.isRelaunchPending {
            return .terminateNow
        }
        return quitCoordinator.handleApplicationShouldTerminate(reply: replyToTermination)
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
