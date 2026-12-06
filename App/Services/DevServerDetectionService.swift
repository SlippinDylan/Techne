//
//  DevServerDetectionService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/14.
//

import Combine
import Foundation
import Observation

@MainActor
@Observable
final class DevServerDetectionService {
    var servers: [DevServer] = []
    var isLoading: Bool = false

    private let logService: LogService
    private let scan: () async throws -> [DevServer]
    private var pendingDetectionTasks: [Int32: Task<Void, Never>] = [:]

    private var refreshPending = false
    private var subscriptions = Set<AnyCancellable>()
    private let onScan: ([DevServer]) -> Void

    init(notifications: NotificationCenter = .default, logService: LogService = .shared,
         scan: @escaping () async throws -> [DevServer] = { try await detectServers(using: SystemProcessInspector.makeListeningTCPTask()) },
         onScan: @escaping ([DevServer]) -> Void = { _ in }) {
        self.logService = logService
        self.scan = scan
        self.onScan = onScan
        notifications.publisher(for: .devServerProcessStarted)
            .receive(on: DispatchQueue.main)
            .compactMap { $0.userInfo?["pid"] as? Int32 }
            .sink { [weak self] pid in self?.refreshUntilServerDetected(pid: pid) }
            .store(in: &subscriptions)
        notifications.publisher(for: .devServerStopped)
            .sink { [weak self] notification in
                guard let self, let path = notification.userInfo?["path"] as? String,
                      let paths = notification.userInfo?["managedPaths"] as? [String] else { return }
                let stoppedPath = ProjectPath.canonical(path)
                servers.removeAll { DevServerProjectMatcher.bestMatchingProjectPath(for: $0, managedProjectPaths: paths) == stoppedPath }
                refresh()
            }
            .store(in: &subscriptions)
    }

    // MARK: - Public Methods

    /// 扫描所有开发服务器
    func refresh() {
        guard !isLoading else { refreshPending = true; return }

        logService.info(AppLocalized("log.dev_server.scan_started"), category: AppLocalized("log.category.server_detection"))
        isLoading = true

        Task {
            repeat {
                refreshPending = false
                do {
                    let foundServers = try await scan()
                    // A stop or refresh during this scan makes its snapshot obsolete.
                    guard !refreshPending else { continue }
                    servers = foundServers
                    onScan(foundServers)
                    if foundServers.isEmpty {
                        logService.warning(AppLocalized("log.dev_server.none_found"), category: AppLocalized("log.category.server_detection"))
                    } else {
                        logService.success(AppLocalizedFormat("log.dev_server.scan_completed", Int64(foundServers.count)), category: AppLocalized("log.category.server_detection"))
                        for server in foundServers {
                            logService.info(AppLocalizedFormat("log.dev_server.found", server.projectName, Int64(server.port)), category: AppLocalized("log.category.server_detection"))
                        }
                    }
                } catch {
                    logService.error(error.localizedDescription, category: AppLocalized("log.category.server_detection"))
                }
            } while refreshPending
            isLoading = false
        }
    }

    func refreshUntilServerDetected(pid: Int32) {
        guard !servers.contains(where: { $0.pid == pid }) else { return }
        guard pendingDetectionTasks[pid] == nil else { return }

        pendingDetectionTasks[pid] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                pendingDetectionTasks[pid] = nil
            }

            let retryDelays: [UInt64] = [500_000_000, 1_000_000_000, 2_000_000_000]

            for delay in retryDelays {
                guard !Task.isCancelled else { return }
                guard !servers.contains(where: { $0.pid == pid }) else { return }

                try? await Task.sleep(nanoseconds: delay)

                guard !Task.isCancelled else { return }
                guard !servers.contains(where: { $0.pid == pid }) else { return }

                if !isLoading {
                    refresh()
                }

                try? await Task.sleep(nanoseconds: 350_000_000)

                guard !Task.isCancelled else { return }
                guard !servers.contains(where: { $0.pid == pid }) else { return }
            }
        }
    }

    // MARK: - Private Methods

    @concurrent
    static func detectServers(using task: Process?) async throws -> [DevServer] {
        guard let task else { throw CocoaError(.executableNotLoadable) }
        let result = try await ProcessUtils.runAndCapture(task)
        if result.terminationStatus == 1 && result.standardError.isEmpty { return [] }
        guard result.terminationStatus == 0 else {
            let detail = AppLocalizedFormat("error.process.command_exit", "lsof", result.terminationStatus)
            throw NSError(domain: "DevServerDetection", code: Int(result.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: detail + "\n" + String(decoding: result.standardError, as: UTF8.self)])
        }
        return await DevServerParser().parseDevServers(from: String(decoding: result.standardOutput, as: UTF8.self))
    }
}
