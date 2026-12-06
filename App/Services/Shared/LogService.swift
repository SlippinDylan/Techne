//
//  LogService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation
import Observation
import OSLog

/// 日志级别
enum LogLevel: String, Codable, Sendable {
    case info = "INFO"
    case success = "SUCCESS"
    case warning = "WARNING"
    case error = "ERROR"

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    var displayName: String {
        switch self {
        case .info: return AppLocalized("log_level.info")
        case .success: return AppLocalized("log_level.success")
        case .warning: return AppLocalized("log_level.warning")
        case .error: return AppLocalized("log_level.error")
        }
    }
}

/// 日志条目
struct LogEntry: Identifiable, Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let level: LogLevel
    let message: String
    let category: String

    init(level: LogLevel, message: String, category: String = "General") {
        self.id = UUID()
        self.timestamp = Date()
        self.level = level
        self.message = message
        self.category = category
    }

    var formattedTimestamp: String {
        timestamp.formatted(date: .omitted, time: .standard)
    }

    var formattedLine: String {
        "[\(formattedTimestamp)] [\(level.displayName)] [\(category)] \(message)"
    }

    enum CodingKeys: String, CodingKey {
        case id, timestamp, level, message, category
    }

    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.timestamp = try container.decode(Date.self, forKey: .timestamp)
        self.level = try container.decode(LogLevel.self, forKey: .level)
        self.message = try container.decode(String.self, forKey: .message)
        self.category = try container.decode(String.self, forKey: .category)
    }

    nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(level, forKey: .level)
        try container.encode(message, forKey: .message)
        try container.encode(category, forKey: .category)
    }
}

// MARK: - 全局日志入口 (解决 Swift 6 静态属性隔离冲突)

/// 全局日志辅助函数
func AppLogInfo(_ message: String, category: String = "General") { 
    Task { @MainActor in LogService.shared.addLog(level: .info, message: message, category: category) }
}
func AppLogSuccess(_ message: String, category: String = "General") { 
    Task { @MainActor in LogService.shared.addLog(level: .success, message: message, category: category) }
}
func AppLogWarning(_ message: String, category: String = "General") { 
    Task { @MainActor in LogService.shared.addLog(level: .warning, message: message, category: category) }
}
func AppLogError(_ message: String, category: String = "General") { 
    Task { @MainActor in LogService.shared.addLog(level: .error, message: message, category: category) }
}

/// 日志服务
@MainActor
@Observable
final class LogService {
    // 使用 MainActor 隔离单例，这是最安全的
    static let shared = LogService()

    var logs: [LogEntry] = []
    private let maxLogCount = 500
    private let persistenceService: PersistenceService<LogEntry>?

    typealias WriteLogs = @Sendable ([LogEntry], URL) -> Result<Void, ProjectServiceError>
    private let writeLogs: WriteLogs
    private let writer = DispatchQueue(label: "Techne.LogPersistence", qos: .utility)
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var savedRevision = 0

    private(set) var persistenceError: ProjectServiceError?

    init(persistenceService: PersistenceService<LogEntry> = PersistenceService(filename: "logs.json"),
         writeLogs: @escaping WriteLogs = PersistenceService<LogEntry>.write) {
        self.writeLogs = writeLogs
        self.persistenceService = persistenceService
        do {
            logs = try persistenceService.load()
        } catch {
            report(error)
        }
    }

    init(initialLogs: [LogEntry]) {
        writeLogs = PersistenceService<LogEntry>.write
        persistenceService = nil
        self.logs = initialLogs
    }

    // MARK: - Public Methods

    func info(_ message: String, category: String = "General") { addLog(level: .info, message: message, category: category) }
    func success(_ message: String, category: String = "General") { addLog(level: .success, message: message, category: category) }
    func warning(_ message: String, category: String = "General") { addLog(level: .warning, message: message, category: category) }
    func error(_ message: String, category: String = "General") { addLog(level: .error, message: message, category: category) }

    func clearLogs() throws(ProjectServiceError) {
        try writeImmediately([]).get()
        pendingSave?.cancel()
        pendingSave = nil
        revision += 1
        savedRevision = revision
        logs.removeAll()
    }

    // MARK: - Internal Methods

    func addLog(level: LogLevel, message: String, category: String) {
        let entry = LogEntry(level: level, message: message, category: category)
        logs.insert(entry, at: 0)
        if logs.count > maxLogCount { logs.removeLast(logs.count - maxLogCount) }
        guard let persistenceService, persistenceService.loadError == nil else { return }
        revision += 1
        pendingSave?.cancel()
        pendingSave = Task { [self] in
            do { try await Task.sleep(for: .seconds(AppConfig.Persistence.saveDebounce)) }
            catch { return }
            let version = revision
            let entries = logs
            let url = persistenceService.storageURL
            writer.async { [writeLogs] in
                let result = writeLogs(entries, url)
                Task { @MainActor [weak self] in
                    guard let self, self.revision == version else { return }
                    switch result {
                    case .success:
                        self.savedRevision = version
                        self.persistenceError = nil
                    case .failure(let error): self.report(error)
                    }
                }
            }
        }
    }

    @discardableResult
    func flush() -> Result<Void, ProjectServiceError> {
        pendingSave?.cancel()
        pendingSave = nil
        if let error = persistenceService?.loadError { return .failure(error) }
        guard revision != savedRevision else { return .success(()) }
        // Ignore completions from writes queued before this barrier.
        revision += 1
        let result = writeImmediately(logs)
        if case .success = result { savedRevision = revision }
        return result
    }

    private func writeImmediately(_ entries: [LogEntry]) -> Result<Void, ProjectServiceError> {
        guard let persistenceService else { return .success(()) }
        if let error = persistenceService.loadError { return .failure(error) }
        let url = persistenceService.storageURL
        let result = writer.sync { writeLogs(entries, url) }
        switch result {
        case .success: persistenceError = nil
        case .failure(let error): report(error)
        }
        return result
    }

    private func report(_ error: ProjectServiceError) {
        persistenceError = error
        Logger().error("\(error.localizedDescription)")
    }
}
