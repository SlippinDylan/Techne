//
//  ApplicationRelaunchController.swift
//  Relay
//

import AppKit

@MainActor
final class ApplicationRelaunchController {
    static let shared = ApplicationRelaunchController()

    private let prepareForTermination: () async -> Bool
    private let terminateApplication: () -> Void
    private var isRelaunchRequested = false

    var isRelaunchPending: Bool {
        isRelaunchRequested
    }

    init(
        prepareForTermination: @escaping () async -> Bool = ApplicationQuitCoordinator.shared.prepareForTermination,
        terminateApplication: @escaping () -> Void = { NSApp.terminate(nil) }
    ) {
        self.prepareForTermination = prepareForTermination
        self.terminateApplication = terminateApplication
    }

    /// Requests one controlled termination. The app delegate launches the replacement instance.
    @discardableResult
    func requestRelaunch() async -> Bool {
        guard !isRelaunchRequested else {
            return false
        }

        guard await prepareForTermination(), !isRelaunchRequested else { return false }
        isRelaunchRequested = true
        terminateApplication()
        return true
    }

    func consumeRelaunchRequest() -> Bool {
        defer { isRelaunchRequested = false }
        return isRelaunchRequested
    }
}
