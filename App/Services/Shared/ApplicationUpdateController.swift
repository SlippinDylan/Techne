import Foundation
import Observation
import Sparkle

@Observable
@MainActor
final class ApplicationUpdateController: NSObject, SPUUpdaterDelegate {
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private let allowedUpdateChannels: Set<String>
    @ObservationIgnored private let onUpdaterWillRelaunch: @MainActor () -> Void
    @ObservationIgnored private let onUpdaterDidAbortOrFinishCycle: @MainActor () -> Void
    @ObservationIgnored private var updaterController: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckForUpdatesObservation: NSKeyValueObservation?

    init(
        updaterEnabled: Bool = (Bundle.main.object(
            forInfoDictionaryKey: "RelayUpdaterEnabled"
        ) as? String)?.localizedCaseInsensitiveCompare("YES") == .orderedSame,
        updateChannel: String = Bundle.main.object(
            forInfoDictionaryKey: "RelayUpdateChannel"
        ) as? String ?? "stable",
        onUpdaterWillRelaunch: @escaping @MainActor () -> Void = {
            ApplicationQuitCoordinator.shared.markExternalRelaunchPending()
        },
        onUpdaterDidAbortOrFinishCycle: @escaping @MainActor () -> Void = {
            ApplicationQuitCoordinator.shared.clearExternalRelaunchPending()
        }
    ) {
        allowedUpdateChannels = Self.allowedChannels(for: updateChannel)
        self.onUpdaterWillRelaunch = onUpdaterWillRelaunch
        self.onUpdaterDidAbortOrFinishCycle = onUpdaterDidAbortOrFinishCycle
        super.init()

        if updaterEnabled {
            let controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: self,
                userDriverDelegate: nil
            )
            updaterController = controller
            canCheckForUpdates = controller.updater.canCheckForUpdates
            canCheckForUpdatesObservation = controller.updater.observe(
                \.canCheckForUpdates,
                options: [.initial, .new]
            ) { [weak self] updater, _ in
                let isReady = updater.canCheckForUpdates
                Task { @MainActor [weak self] in
                    self?.canCheckForUpdates = isReady
                }
            }
        }
    }

    func checkForUpdates() {
        updaterController?.checkForUpdates(nil)
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        allowedUpdateChannels
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        onUpdaterWillRelaunch()
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        onUpdaterDidAbortOrFinishCycle()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        onUpdaterDidAbortOrFinishCycle()
    }

    static func allowedChannels(for updateChannel: String) -> Set<String> {
        switch updateChannel {
        case "stable": []
        case "beta": ["beta"]
        case "alpha": ["alpha", "beta"]
        default: preconditionFailure("Unsupported Relay update channel: \(updateChannel)")
        }
    }
}
