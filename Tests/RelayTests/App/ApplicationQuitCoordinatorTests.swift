import AppKit
import Testing
@testable import Relay

@MainActor
struct ApplicationQuitCoordinatorTests {
    @Test
    func successfulShutdownTerminatesOnce() async {
        var shutdownCount = 0
        var terminationCount = 0
        let coordinator = ApplicationQuitCoordinator(
            terminateApplication: { terminationCount += 1 },
            confirmQuit: { _ in true },
            presentFailures: { _ in }
        )
        coordinator.registerShutdownHandler {
            shutdownCount += 1
            return []
        }

        coordinator.requestQuit()
        coordinator.requestQuit()
        await waitUntil { terminationCount == 1 }

        #expect(shutdownCount == 1)
        #expect(terminationCount == 1)
    }

    @Test
    func shutdownFailureKeepsApplicationRunningAndAllowsRetry() async {
        let failure = ProjectShutdownFailure(projectName: "frontend", message: "stop failed")
        var presentedFailures: [[ProjectShutdownFailure]] = []
        var terminationCount = 0
        let coordinator = ApplicationQuitCoordinator(
            terminateApplication: { terminationCount += 1 },
            confirmQuit: { _ in true },
            presentFailures: { presentedFailures.append($0) }
        )
        coordinator.registerShutdownHandler { [failure] in [failure] }

        coordinator.requestQuit()
        await waitUntil { presentedFailures.isEmpty == false }

        #expect(terminationCount == 0)
        #expect(presentedFailures == [[failure]])
        #expect(coordinator.isQuitting == false)
    }

    @Test
    func cancelledTerminationConfirmationDoesNotShutDownProjects() {
        var confirmedRunningCount: Int?
        var shutdownCount = 0
        var replyResult: Bool?
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { runningCount in
                confirmedRunningCount = runningCount
                return false
            },
            presentFailures: { _ in }
        )
        coordinator.registerRunningProjectCountHandler { 2 }
        coordinator.registerShutdownHandler {
            shutdownCount += 1
            return []
        }

        let reply = coordinator.handleApplicationShouldTerminate { replyResult = $0 }

        #expect(reply == .terminateCancel)
        #expect(confirmedRunningCount == 2)
        #expect(shutdownCount == 0)
        #expect(replyResult == nil)
    }

    @Test
    func confirmedTerminationShutsDownProjectsBeforeReplyingTrue() async {
        var shutdownCount = 0
        var replyResult: Bool?
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in true },
            presentFailures: { _ in }
        )
        coordinator.registerShutdownHandler {
            shutdownCount += 1
            return []
        }

        let reply = coordinator.handleApplicationShouldTerminate { replyResult = $0 }
        #expect(reply == .terminateLater)
        await waitUntil { replyResult != nil }

        #expect(shutdownCount == 1)
        #expect(replyResult == true)
        #expect(coordinator.handleApplicationShouldTerminate { _ in } == .terminateNow)
    }

    @Test
    func shutdownFailureAfterConfirmationRepliesFalseAndAllowsRetry() async {
        let failure = ProjectShutdownFailure(projectName: "api", message: "busy")
        var presentedFailures: [[ProjectShutdownFailure]] = []
        var shouldFail = true
        var replies: [Bool] = []
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in true },
            presentFailures: { presentedFailures.append($0) }
        )
        coordinator.registerShutdownHandler {
            shouldFail ? [failure] : []
        }

        let firstReply = coordinator.handleApplicationShouldTerminate { replies.append($0) }
        #expect(firstReply == .terminateLater)
        await waitUntil { replies.count == 1 }

        #expect(replies == [false])
        #expect(presentedFailures == [[failure]])
        #expect(coordinator.isQuitting == false)

        shouldFail = false
        let secondReply = coordinator.handleApplicationShouldTerminate { replies.append($0) }
        #expect(secondReply == .terminateLater)
        await waitUntil { replies.count == 2 }

        #expect(replies == [false, true])
    }

    @Test
    func systemShutdownSkipsConfirmationButStillShutsDownProjects() async {
        var confirmationCount = 0
        var shutdownCount = 0
        var replyResult: Bool?
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        coordinator.registerShutdownHandler {
            shutdownCount += 1
            return []
        }

        let reply = coordinator.handleApplicationShouldTerminate(requiresConfirmation: false) {
            replyResult = $0
        }
        #expect(reply == .terminateLater)
        await waitUntil { replyResult != nil }

        #expect(confirmationCount == 0)
        #expect(shutdownCount == 1)
        #expect(replyResult == true)
    }

    @Test
    func externalRelaunchSkipsConfirmationOnceAndShutsDownProjects() async {
        var confirmationCount = 0
        var shutdownCount = 0
        var replies: [Bool] = []
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        coordinator.registerShutdownHandler {
            shutdownCount += 1
            return []
        }

        coordinator.markExternalRelaunchPending()
        let firstReply = coordinator.handleApplicationShouldTerminate { replies.append($0) }
        #expect(firstReply == .terminateLater)
        await waitUntil { replies.count == 1 }

        #expect(confirmationCount == 0)
        #expect(shutdownCount == 1)
        #expect(replies == [true])
        #expect(coordinator.isExternalRelaunchPending == false)
    }

    @Test
    func externalRelaunchRetryStillSkipsConfirmationAfterShutdownFailure() async {
        let failure = ProjectShutdownFailure(projectName: "api", message: "busy")
        var confirmationCount = 0
        var shouldFail = true
        var replies: [Bool] = []
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )
        coordinator.registerShutdownHandler {
            shouldFail ? [failure] : []
        }

        coordinator.markExternalRelaunchPending()
        let firstReply = coordinator.handleApplicationShouldTerminate { replies.append($0) }
        #expect(firstReply == .terminateLater)
        await waitUntil { replies.count == 1 }
        #expect(replies == [false])
        #expect(confirmationCount == 0)
        #expect(coordinator.isExternalRelaunchPending)

        shouldFail = false
        let secondReply = coordinator.handleApplicationShouldTerminate { replies.append($0) }
        #expect(secondReply == .terminateLater)
        await waitUntil { replies.count == 2 }
        #expect(replies == [false, true])
        #expect(confirmationCount == 0)
        #expect(coordinator.isExternalRelaunchPending == false)
    }

    @Test
    func clearingExternalRelaunchRestoresQuitConfirmation() {
        var confirmationCount = 0
        let coordinator = ApplicationQuitCoordinator(
            confirmQuit: { _ in
                confirmationCount += 1
                return false
            },
            presentFailures: { _ in }
        )

        coordinator.markExternalRelaunchPending()
        coordinator.clearExternalRelaunchPending()

        let reply = coordinator.handleApplicationShouldTerminate { _ in }
        #expect(reply == .terminateCancel)
        #expect(confirmationCount == 1)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 {
            if condition() {
                return
            }
            await Task.yield()
        }
    }
}
