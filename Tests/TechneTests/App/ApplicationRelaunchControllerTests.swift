import AppKit
import Foundation
import Testing
@testable import Techne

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
}
