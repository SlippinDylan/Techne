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

/// 持久化最低日志等级
enum LogMinimumLevel: String, CaseIterable, Codable, Sendable {
    case info
    case warning
    case error

    var displayName: String {
        switch self {
        case .info: return AppLocalized("log_level.info")
        case .warning: return AppLocalized("log_level.warning")
        case .error: return AppLocalized("log_level.error")
        }
    }

    func includes(_ level: LogLevel) -> Bool {
        switch self {
        case .info:
            return true
        case .warning:
            return level == .warning || level == .error
        case .error:
            return level == .error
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

    func formattedFileLine(using formatter: DateFormatter) -> String {
        "[\(formatter.string(from: timestamp))] [\(level.rawValue)] [\(category)] \(message)\n"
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
    static let shared = LogService()

    nonisolated static let defaultMaxFileSizeBytes = 10 * 1024 * 1024
    private static let minimumLevelDefaultsKey = "logging.minimumLevel"

    nonisolated static func defaultLogDirectoryURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Techne", isDirectory: true)
    }

    nonisolated static func defaultLogFileURL(fileManager: FileManager = .default) -> URL {
        defaultLogDirectoryURL(fileManager: fileManager).appendingPathComponent("techne.log")
    }

    enum WriteOperation: Sendable {
        case append([String])
        case clear
    }

    typealias WriteLog = @Sendable (_ operation: WriteOperation, _ url: URL, _ maxBytes: Int) -> Result<Int64, ProjectServiceError>

    var logs: [LogEntry] = []
    var minimumLevel: LogMinimumLevel {
        didSet {
            userDefaults.set(minimumLevel.rawValue, forKey: Self.minimumLevelDefaultsKey)
        }
    }
    let logFileURL: URL?
    let maxFileSizeBytes: Int
    private(set) var logFileSizeBytes: Int64 = 0
    private(set) var persistenceError: ProjectServiceError?

    private let maxLogCount = 500
    private let userDefaults: UserDefaults
    private let writeLog: WriteLog
    private let writer = DispatchQueue(label: "Techne.LogPersistence", qos: .utility)
    @ObservationIgnored private var pendingLines: [String] = []
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private let fileTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    init(
        logFileURL: URL = LogService.defaultLogFileURL(),
        maxFileSizeBytes: Int = LogService.defaultMaxFileSizeBytes,
        userDefaults: UserDefaults = .standard,
        writeLog: @escaping WriteLog = LogService.defaultWriteLog
    ) {
        self.logFileURL = logFileURL
        self.maxFileSizeBytes = max(maxFileSizeBytes, 1)
        self.userDefaults = userDefaults
        self.writeLog = writeLog
        if let raw = userDefaults.string(forKey: Self.minimumLevelDefaultsKey),
           let stored = LogMinimumLevel(rawValue: raw) {
            self.minimumLevel = stored
        } else {
            self.minimumLevel = .info
        }
        self.logFileSizeBytes = Self.existingFileSize(at: logFileURL)
    }

    init(initialLogs: [LogEntry], userDefaults: UserDefaults = .standard) {
        self.logFileURL = nil
        self.maxFileSizeBytes = Self.defaultMaxFileSizeBytes
        self.userDefaults = userDefaults
        self.writeLog = Self.defaultWriteLog
        self.minimumLevel = .info
        self.logs = initialLogs
    }

    // MARK: - Public Methods

    func info(_ message: String, category: String = "General") { addLog(level: .info, message: message, category: category) }
    func success(_ message: String, category: String = "General") { addLog(level: .success, message: message, category: category) }
    func warning(_ message: String, category: String = "General") { addLog(level: .warning, message: message, category: category) }
    func error(_ message: String, category: String = "General") { addLog(level: .error, message: message, category: category) }

    func clearLogs() throws(ProjectServiceError) {
        if let logFileURL {
            let result = executeSync(.clear, at: logFileURL)
            try result.get()
        }
        pendingSave?.cancel()
        pendingSave = nil
        pendingLines.removeAll()
        revision += 1
        logs.removeAll()
        logFileSizeBytes = 0
    }

    func prepareLogFileForViewing() throws(ProjectServiceError) -> URL {
        guard let logFileURL else {
            throw .persistenceFailed("Log file path is unavailable.")
        }
        try flush().get()
        if !FileManager.default.fileExists(atPath: logFileURL.path) {
            _ = try executeSync(.clear, at: logFileURL).get()
        } else {
            logFileSizeBytes = Self.existingFileSize(at: logFileURL)
        }
        return logFileURL
    }

    func exportLogData() throws(ProjectServiceError) -> Data {
        let url = try prepareLogFileForViewing()
        do {
            return try Data(contentsOf: url)
        } catch {
            throw .persistenceFailed(error.localizedDescription)
        }
    }

    // MARK: - Internal Methods

    func addLog(level: LogLevel, message: String, category: String) {
        guard minimumLevel.includes(level) else { return }
        let entry = LogEntry(level: level, message: message, category: category)
        logs.insert(entry, at: 0)
        if logs.count > maxLogCount { logs.removeLast(logs.count - maxLogCount) }

        guard let logFileURL else { return }
        pendingLines.append(entry.formattedFileLine(using: fileTimestampFormatter))
        revision += 1
        pendingSave?.cancel()
        pendingSave = Task { [self] in
            do { try await Task.sleep(for: .seconds(AppConfig.Persistence.saveDebounce)) }
            catch { return }
            let version = revision
            let lines = pendingLines
            pendingLines.removeAll()
            guard !lines.isEmpty else { return }
            let maxBytes = maxFileSizeBytes
            writer.async { [writeLog] in
                let result = writeLog(.append(lines), logFileURL, maxBytes)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch result {
                    case .success(let size):
                        if self.revision == version {
                            self.logFileSizeBytes = size
                            self.persistenceError = nil
                        }
                    case .failure(let error):
                        if self.revision == version {
                            self.report(error)
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    func flush() -> Result<Void, ProjectServiceError> {
        pendingSave?.cancel()
        pendingSave = nil
        guard let logFileURL else { return .success(()) }
        let lines = pendingLines
        pendingLines.removeAll()
        if lines.isEmpty {
            writer.sync {}
            logFileSizeBytes = Self.existingFileSize(at: logFileURL)
            return persistenceError.map { .failure($0) } ?? .success(())
        }
        revision += 1
        return executeSync(.append(lines), at: logFileURL).map { _ in () }
    }

    private func executeSync(_ operation: WriteOperation, at url: URL) -> Result<Int64, ProjectServiceError> {
        let maxBytes = maxFileSizeBytes
        let result = writer.sync { writeLog(operation, url, maxBytes) }
        switch result {
        case .success(let size):
            logFileSizeBytes = size
            persistenceError = nil
        case .failure(let error):
            report(error)
        }
        return result
    }

    private func report(_ error: ProjectServiceError) {
        persistenceError = error
        Logger().error("\(error.localizedDescription)")
    }

    nonisolated private static func existingFileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    @Sendable
    nonisolated static func defaultWriteLog(
        operation: WriteOperation,
        url: URL,
        maxBytes: Int
    ) -> Result<Int64, ProjectServiceError> {
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

            switch operation {
            case .clear:
                try Data().write(to: url, options: .atomic)
                return .success(0)

            case .append(let lines):
                let payload = Data(lines.joined().utf8)
                guard !payload.isEmpty else {
                    return .success(existingFileSize(at: url))
                }
                if !fileManager.fileExists(atPath: url.path) {
                    let initial = trimmedTail(of: payload, maxBytes: maxBytes)
                    try initial.write(to: url, options: .atomic)
                    return .success(Int64(initial.count))
                }

                let currentSize = existingFileSize(at: url)
                if currentSize + Int64(payload.count) <= Int64(maxBytes) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: payload)
                    return .success(currentSize + Int64(payload.count))
                }

                var combined = (try? Data(contentsOf: url)) ?? Data()
                combined.append(payload)
                let trimmed = trimmedTail(of: combined, maxBytes: maxBytes)
                try trimmed.write(to: url, options: .atomic)
                return .success(Int64(trimmed.count))
            }
        } catch {
            return .failure(.persistenceFailed(error.localizedDescription))
        }
    }

    nonisolated private static func trimmedTail(of data: Data, maxBytes: Int) -> Data {
        guard data.count > maxBytes else { return data }
        let targetKeep = max(maxBytes / 2, 1)
        let preferredStart = data.count - targetKeep
        if let newlineIndex = data[preferredStart...].firstIndex(of: 0x0A) {
            let lineStart = data.index(after: newlineIndex)
            if lineStart < data.endIndex {
                return Data(data[lineStart...])
            }
        }
        // Fallback when the newest line alone exceeds targetKeep.
        return Data(data.suffix(maxBytes))
    }
}
