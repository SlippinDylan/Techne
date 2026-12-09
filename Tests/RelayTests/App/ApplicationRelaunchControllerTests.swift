import AppKit
import Foundation
import Testing
@testable import Relay

@MainActor
struct ApplicationRelaunchControllerTests {
    @Test
    func shutdownFailureCancelsRelaunchAndAllowsRetry() async {
        var failuresPresented = 0
        var terminations = 0
        let quit = ApplicationQuitCoordinator(presentFailures: { failuresPresented += $0.count })
        quit.registerShutdownHandler { [.init(projectName: "web", message: "busy")] }
        let controller = ApplicationRelaunchController(prepareForTermination: quit.prepareForTermination,
                                                      terminateApplication: { terminations += 1 })
        #expect(await controller.requestRelaunch() == false)
        #expect(!controller.consumeRelaunchRequest())
        #expect(failuresPresented == 1 && terminations == 0)
        quit.registerShutdownHandler { [] }
        #expect(await controller.requestRelaunch())
        #expect(terminations == 1)
    }

    @Test
    func requestsOneTerminationAndConsumesTheRequestOnce() async {
        var terminationCount = 0
        let controller = ApplicationRelaunchController(prepareForTermination: { true }, terminateApplication: {
            terminationCount += 1
        })

        #expect(await controller.requestRelaunch())
        #expect(await controller.requestRelaunch() == false)
        #expect(terminationCount == 1)
        #expect(controller.consumeRelaunchRequest())
        #expect(controller.consumeRelaunchRequest() == false)
    }

    @Test
    func ordinaryTerminationDoesNotOpenAnotherApplicationInstance() {
        var reopenCount = 0
        let controller = ApplicationRelaunchController(prepareForTermination: { true }, terminateApplication: { })
        let delegate = AppDelegate(
            relaunchController: controller,
            flushLogs: {},
            reopenApplication: { reopenCount += 1 }
        )

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

        #expect(reopenCount == 0)
    }

    @Test
    func requestedRelaunchOpensOneReplacementApplicationInstance() async {
        var reopenCount = 0
        let controller = ApplicationRelaunchController(prepareForTermination: { true }, terminateApplication: { })
        let delegate = AppDelegate(
            relaunchController: controller,
            flushLogs: {},
            reopenApplication: { reopenCount += 1 }
        )

        #expect(await controller.requestRelaunch())
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))

        #expect(reopenCount == 1)
    }

    @Test
    func pendingRelaunchTerminatesImmediatelyWithoutConfirmation() async {
        var confirmationCount = 0
        let quit = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        let controller = ApplicationRelaunchController(
            prepareForTermination: quit.prepareForTermination,
            terminateApplication: {}
        )
        let delegate = AppDelegate(
            relaunchController: controller,
            quitCoordinator: quit,
            flushLogs: {},
            reopenApplication: {},
            replyToTermination: { _ in }
        )

        #expect(await controller.requestRelaunch())
        let reply = delegate.applicationShouldTerminate(NSApplication.shared)

        #expect(reply == .terminateNow)
        #expect(confirmationCount == 0)
    }

    @Test
    func systemShutdownAppleEventSkipsConfirmationAndStillShutsDownProjects() async {
        var confirmationCount = 0
        var shutdownCount = 0
        var replyResult: Bool?
        let quit = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        quit.registerShutdownHandler {
            shutdownCount += 1
            return []
        }
        let controller = ApplicationRelaunchController(
            prepareForTermination: quit.prepareForTermination,
            terminateApplication: {}
        )
        let delegate = AppDelegate(
            relaunchController: controller,
            quitCoordinator: quit,
            isSystemShutdownTermination: { true },
            flushLogs: {},
            reopenApplication: {},
            replyToTermination: { replyResult = $0 }
        )

        let reply = delegate.applicationShouldTerminate(NSApplication.shared)
        #expect(reply == .terminateLater)
        for _ in 0..<100 where replyResult == nil {
            await Task.yield()
        }

        #expect(confirmationCount == 0)
        #expect(shutdownCount == 1)
        #expect(replyResult == true)
    }

    @Test
    func workspacePowerOffNotificationSkipsConfirmationAndStillShutsDownProjects() async {
        let notificationCenter = NotificationCenter()
        var confirmationCount = 0
        var shutdownCount = 0
        var replyResult: Bool?
        let quit = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        quit.registerShutdownHandler {
            shutdownCount += 1
            return []
        }
        let controller = ApplicationRelaunchController(
            prepareForTermination: quit.prepareForTermination,
            terminateApplication: {}
        )
        let delegate = AppDelegate(
            relaunchController: controller,
            quitCoordinator: quit,
            workspaceNotificationCenter: notificationCenter,
            isSystemShutdownTermination: { false },
            flushLogs: {},
            reopenApplication: {},
            replyToTermination: { replyResult = $0 }
        )

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        notificationCenter.post(name: NSWorkspace.willPowerOffNotification, object: nil)
        let reply = delegate.applicationShouldTerminate(NSApplication.shared)
        #expect(reply == .terminateLater)
        for _ in 0..<100 where replyResult == nil {
            await Task.yield()
        }

        #expect(confirmationCount == 0)
        #expect(shutdownCount == 1)
        #expect(replyResult == true)
    }

    @Test
    func parsesSystemShutdownReasonFromAppleEventParameterAndAttribute() {
        let quitEventWithParameter = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        quitEventWithParameter.setParam(
            NSAppleEventDescriptor(enumCode: OSType(kAERestart)),
            forKeyword: AEKeyword(kAEQuitReason)
        )

        let quitEventWithAttribute = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        quitEventWithAttribute.setAttribute(
            NSAppleEventDescriptor(enumCode: OSType(kAEShutDown)),
            forKeyword: AEKeyword(kAEQuitReason)
        )

        let ordinaryQuitEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )

        #expect(AppDelegate.isSystemShutdownAppleEvent(quitEventWithParameter))
        #expect(AppDelegate.isSystemShutdownAppleEvent(quitEventWithAttribute))
        #expect(AppDelegate.isSystemShutdownAppleEvent(ordinaryQuitEvent) == false)
        #expect(AppDelegate.isSystemShutdownAppleEvent(nil) == false)
    }

    @Test
    func cancelledPowerOffRestoresQuitConfirmationOnSubsequentManualQuit() async {
        let notificationCenter = NotificationCenter()
        let failure = ProjectShutdownFailure(projectName: "api", message: "busy")
        var confirmationCount = 0
        var replies: [Bool] = []
        let quit = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        quit.registerShutdownHandler { [failure] in [failure] }
        let controller = ApplicationRelaunchController(
            prepareForTermination: quit.prepareForTermination,
            terminateApplication: {}
        )
        let delegate = AppDelegate(
            relaunchController: controller,
            quitCoordinator: quit,
            workspaceNotificationCenter: notificationCenter,
            isSystemShutdownTermination: { false },
            flushLogs: {},
            reopenApplication: {},
            replyToTermination: { replies.append($0) }
        )

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        notificationCenter.post(name: NSWorkspace.willPowerOffNotification, object: nil)
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        for _ in 0..<100 where replies.isEmpty {
            await Task.yield()
        }
        #expect(replies == [false])
        #expect(confirmationCount == 0)

        let subsequentReply = delegate.applicationShouldTerminate(NSApplication.shared)
        #expect(subsequentReply == .terminateCancel)
        #expect(confirmationCount == 1)
    }

    @Test
    func expiredPowerOffNotificationDoesNotSkipSubsequentQuitConfirmation() {
        let notificationCenter = NotificationCenter()
        var currentTime = Date(timeIntervalSince1970: 1_000)
        var confirmationCount = 0
        let quit = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        let controller = ApplicationRelaunchController(
            prepareForTermination: quit.prepareForTermination,
            terminateApplication: {}
        )
        let delegate = AppDelegate(
            relaunchController: controller,
            quitCoordinator: quit,
            workspaceNotificationCenter: notificationCenter,
            isSystemShutdownTermination: { false },
            now: { currentTime },
            flushLogs: {},
            reopenApplication: {},
            replyToTermination: { _ in }
        )

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        notificationCenter.post(name: NSWorkspace.willPowerOffNotification, object: nil)
        currentTime = currentTime.addingTimeInterval(15)

        let reply = delegate.applicationShouldTerminate(NSApplication.shared)
        #expect(reply == .terminateCancel)
        #expect(confirmationCount == 1)
    }
}
