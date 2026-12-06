//
//  ChromeDetectionService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/13.
//

import Combine
import Foundation
import AppKit
import Observation

@MainActor
protocol BrowserTerminationTarget {
    var bundleIdentifier: String? { get }
    var isTerminated: Bool { get }
    func terminate() -> Bool
}

extension NSRunningApplication: BrowserTerminationTarget {}

@MainActor
@Observable
final class ChromeDetectionService {
    var instances: [ChromeInstance] = []
    var isLoading: Bool = false

    private let logService: LogService
    private let instanceStore: BrowserInstanceStore

    private let terminationTarget: (Int32) -> BrowserTerminationTarget?
    private var refreshPending = false
    private var launchSubscription: AnyCancellable?

    init(instanceStore: BrowserInstanceStore = BrowserInstanceStore(), notifications: NotificationCenter = .default,
         logService: LogService = .shared,
         terminationTarget: @escaping (Int32) -> BrowserTerminationTarget? = NSRunningApplication.init(processIdentifier:)) {
        self.terminationTarget = terminationTarget
        self.logService = logService
        self.instanceStore = instanceStore
        launchSubscription = notifications.publisher(for: .browserDidOpen)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    // MARK: - Public Methods

    /// 刷新所有浏览器实例
    func refresh() {
        guard !isLoading else { refreshPending = true; return }

        logService.info(AppLocalized("log.browser.scan_started"), category: AppLocalized("log.category.browser_detection"))
        isLoading = true

        let instanceStore = self.instanceStore
        Task.detached { [weak self] in
            do {
                let foundInstances = try instanceStore.loadTrackedInstances().map { $0.makeChromeInstance() }

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.instances = foundInstances
                    self.finishRefresh()
                    self.logService.success(AppLocalizedFormat("log.browser.scan_completed", Int64(foundInstances.count)), category: AppLocalized("log.category.browser_detection"))
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.finishRefresh()
                    self.logService.error(AppLocalizedFormat("log.browser.scan_failed", error.localizedDescription), category: AppLocalized("log.category.browser_detection"))
                }
            }
        }
    }

    private func finishRefresh() {
        isLoading = false
        if refreshPending {
            refreshPending = false
            refresh()
        }
    }

    // MARK: - Instance Control

    /// 关闭单个实例
    func killInstance(_ instance: ChromeInstance) async throws {
        let closeFailure = ProjectServiceError.processStopFailed(AppLocalizedFormat("log.browser.close_failed", instance.displayName))
        guard instance.id > 1, instances.contains(instance) else { throw closeFailure }
        defer { refresh() }
        do {
            // Bind to this application lifetime before checking its live arguments.
            let target = terminationTarget(instance.id)
            let bundleID = instance.record.browserBundleID
            let usesProfile = try BrowserProcessIdentity.usesProfile(instance.record.profileDirectoryPath, pid: instance.id)
            let differentBrowser = target?.bundleIdentifier.map { !bundleID.isEmpty && $0 != bundleID } ?? false
            guard usesProfile && !differentBrowser else {
                try instanceStore.discardStaleRecord(instance.record)
                instances.removeAll { $0 == instance }
                throw ProjectServiceError.processStopFailed(AppLocalizedFormat("error.browser.stale_instance", instance.displayName))
            }
            guard let target, bundleID.isEmpty || target.bundleIdentifier == bundleID,
                  !target.isTerminated, target.terminate() else { throw closeFailure }
            for _ in 0..<6 {
                if target.isTerminated { break }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard target.isTerminated else { throw closeFailure }
            logService.success(AppLocalizedFormat("log.browser.closed", instance.displayName), category: AppLocalized("log.category.browser"))
        } catch {
            logService.error(error.localizedDescription, category: AppLocalized("log.category.browser"))
            throw error
        }
    }
}
