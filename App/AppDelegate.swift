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
    private let workspaceNotificationCenter: NotificationCenter
    private let isSystemShutdownTermination: @MainActor () -> Bool
    private let flushLogs: () -> Void
    private let reopenApplication: () -> Void
    private let replyToTermination: @MainActor (Bool) -> Void
    private var isSystemPoweringOff = false
    private var powerOffObserver: NSObjectProtocol?

    override init() {
        flushLogs = { LogService.shared.flush() }
        relaunchController = .shared
        quitCoordinator = .shared
        workspaceNotificationCenter = NSWorkspace.shared.notificationCenter
        isSystemShutdownTermination = {
            Self.isSystemShutdownAppleEvent(NSAppleEventManager.shared().currentAppleEvent)
        }
        reopenApplication = Self.reopenCurrentApplication
        replyToTermination = { NSApp.reply(toApplicationShouldTerminate: $0) }
        super.init()
    }

    init(
        relaunchController: ApplicationRelaunchController,
        quitCoordinator: ApplicationQuitCoordinator = .shared,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        isSystemShutdownTermination: @escaping @MainActor () -> Bool = {
            AppDelegate.isSystemShutdownAppleEvent(NSAppleEventManager.shared().currentAppleEvent)
        },
        flushLogs: @escaping () -> Void = { LogService.shared.flush() },
        reopenApplication: @escaping () -> Void,
        replyToTermination: @escaping @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    ) {
        self.flushLogs = flushLogs
        self.relaunchController = relaunchController
        self.quitCoordinator = quitCoordinator
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.isSystemShutdownTermination = isSystemShutdownTermination
        self.reopenApplication = reopenApplication
        self.replyToTermination = replyToTermination
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        powerOffObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSystemPoweringOff = true
            }
        }

        // 检测启动方式，开机自启动时不显示窗口
        if wasLaunchedAsLoginItem() {
            MainWindowNavigationCoordinator.shared.suppressInitialWindowPresentation()
            MainWindowNavigationCoordinator.shared.closeMainWindow()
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
        let requiresConfirmation = !isSystemPoweringOff && !isSystemShutdownTermination()
        return quitCoordinator.handleApplicationShouldTerminate(
            requiresConfirmation: requiresConfirmation,
            reply: replyToTermination
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let powerOffObserver {
            workspaceNotificationCenter.removeObserver(powerOffObserver)
            self.powerOffObserver = nil
        }
        flushLogs()
        guard relaunchController.consumeRelaunchRequest() else {
            return
        }

        reopenApplication()
    }

    static func isSystemShutdownAppleEvent(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let reason = event?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue else {
            return false
        }
        switch reason {
        case kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown:
            return true
        default:
            return false
        }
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
