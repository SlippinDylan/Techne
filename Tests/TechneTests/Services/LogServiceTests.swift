import Foundation
import Testing
import os
@testable import Techne

@MainActor
struct LogServiceTests {
    @Test
    func defaultLogDirectoryPointsToLibraryLogsTechne() {
        let dir = LogService.defaultLogDirectoryURL()
        let expected = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Techne", isDirectory: true)
        #expect(dir.standardizedFileURL == expected.standardizedFileURL)
        #expect(LogService.defaultMaxFileSizeBytes == 10 * 1024 * 1024)
    }

    @Test
    func burstPersistsOnceOffMainThreadAndFlushSavesNextEntry() async throws {
        let session = PreviewPersistenceSession()
        let logURL = session.persistenceRoot.directoryURL.appending(path: "Logs/techne.log")
        let suiteName = "techne.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let counts = OSAllocatedUnfairLock(initialState: [Int]())
        let service = LogService(logFileURL: logURL, userDefaults: defaults) { op, url, maxBytes in
            if case .append(let lines) = op {
                #expect(!Thread.isMainThread || lines.count == 1)
                counts.withLock { $0.append(lines.count) }
            }
            return LogService.defaultWriteLog(operation: op, url: url, maxBytes: maxBytes)
        }

        for i in 0..<50 { service.info(String(i)) }
        #expect(counts.withLock { $0.isEmpty })

        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: logURL.path) && .now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let initialContent = try String(contentsOf: logURL, encoding: .utf8)
        #expect(initialContent.split(separator: "\n").count == 50)

        service.info("flush")
        try service.flush().get()
        #expect(counts.withLock { $0 } == [50, 1])
        let updatedContent = try String(contentsOf: logURL, encoding: .utf8)
        #expect(updatedContent.contains("flush"))
    }

    @Test
    func minimumLevelFiltersPersistedAndInMemoryLogs() throws {
        let session = PreviewPersistenceSession()
        let logURL = session.persistenceRoot.directoryURL.appending(path: "techne.log")
        let suiteName = "techne.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = LogService(logFileURL: logURL, userDefaults: defaults)
        service.minimumLevel = .warning
        service.info("ignored info")
        service.success("ignored success")
        service.warning("kept warning")
        service.error("kept error")
        try service.flush().get()

        #expect(service.logs.map(\.message) == ["kept error", "kept warning"])
        let text = try String(contentsOf: logURL, encoding: .utf8)
        #expect(!text.contains("ignored info"))
        #expect(!text.contains("ignored success"))
        #expect(text.contains("[WARNING]"))
        #expect(text.contains("[ERROR]"))
    }

    @Test
    func trimsOldestLinesWhenExceedingMaxFileSizeBytes() throws {
        let session = PreviewPersistenceSession()
        let logURL = session.persistenceRoot.directoryURL.appending(path: "techne.log")
        let suiteName = "techne.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let maxBytes = 1024
        let service = LogService(logFileURL: logURL, maxFileSizeBytes: maxBytes, userDefaults: defaults)
        for index in 0..<40 {
            service.info("entry-\(index)-\(String(repeating: "x", count: 40))")
        }
        try service.flush().get()

        let data = try service.exportLogData()
        #expect(data.count <= maxBytes)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("entry-39-"))
        #expect(!text.contains("entry-0-"))
    }

    @Test
    func clearWinsOverPendingAndPreviouslyQueuedLogWrites() async throws {
        let session = PreviewPersistenceSession()
        let logURL = session.persistenceRoot.directoryURL.appending(path: "techne.log")
        let suiteName = "techne.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let started = AsyncStream<Void>.makeStream()
        let service = LogService(logFileURL: logURL, userDefaults: defaults) { op, url, maxBytes in
            if case .append = op {
                started.continuation.yield()
                Thread.sleep(forTimeInterval: 0.05)
            }
            return LogService.defaultWriteLog(operation: op, url: url, maxBytes: maxBytes)
        }
        service.info("queued")
        for await _ in started.stream { break }
        service.info("pending")
        try service.clearLogs()
        try await Task.sleep(for: .milliseconds(650))

        #expect(service.logs.isEmpty)
        #expect(service.logFileSizeBytes == 0)
        #expect(try service.exportLogData().isEmpty)
    }

    @Test
    func clearingLogsOnlyChangesMemoryAfterSaving() throws {
        let session = PreviewPersistenceSession()
        let logURL = session.persistenceRoot.directoryURL.appending(path: "techne.log")
        let suiteName = "techne.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = LogService(logFileURL: logURL, userDefaults: defaults)
        service.info("fixture")
        let preparedURL = try service.prepareLogFileForViewing()
        #expect(preparedURL == logURL)
        let ids = service.logs.map(\.id)

        try FileManager.default.removeItem(at: logURL)
        try FileManager.default.createDirectory(at: logURL, withIntermediateDirectories: false)
        #expect(throws: ProjectServiceError.self) { try service.clearLogs() }
        #expect(service.persistenceError != nil)
        #expect(service.logs.map(\.id) == ids)

        try FileManager.default.removeItem(at: logURL)
        try service.clearLogs()
        #expect(service.logs.isEmpty)
        #expect(service.persistenceError == nil)
        #expect(try service.exportLogData().isEmpty)
    }
}
