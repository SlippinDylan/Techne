import Foundation
import Testing
import os
@testable import Techne

@MainActor
struct LogServiceTests {
    @Test
    func firstPublishedLogFileAlreadyContainsACompleteSnapshot() async throws {
        let session = PreviewPersistenceSession()
        let entries = [LogEntry(level: .info, message: String(repeating: "log", count: 8192))]
        for i in 0..<12 {
            let url = session.persistenceRoot.directoryURL.appending(path: "first-\(i).json")
            let writer = Task.detached { PersistenceService<LogEntry>.write(entries, to: url) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !FileManager.default.fileExists(atPath: url.path) && .now < deadline { await Task.yield() }
            let firstRead = try Data(contentsOf: url)
            try await writer.value.get()
            #expect(try JSONDecoder().decode([LogEntry].self, from: firstRead).map(\.id) == entries.map(\.id))
        }
    }

    @Test
    func burstPersistsOnceOffMainThreadAndFlushSavesTheNextEntry() async throws {
        let session = PreviewPersistenceSession()
        let storage = PersistenceService<LogEntry>(filename: "logs.json", root: session.persistenceRoot)
        let sizes = OSAllocatedUnfairLock(initialState: [Int]())
        let service = LogService(persistenceService: storage) { entries, url in
            if entries.count == 50 { #expect(!Thread.isMainThread) }
            sizes.withLock { $0.append(entries.count) }
            return PersistenceService<LogEntry>.write(entries, to: url)
        }
        for i in 0..<50 { service.info(String(i)) }
        #expect(sizes.withLock { $0.isEmpty })
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: storage.storageURL.path) && .now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try storage.load().count == 50)
        service.info("flush")
        try service.flush().get()
        #expect(sizes.withLock { $0 } == [50, 51])
        #expect(try storage.load().first?.message == "flush")
    }

    @Test
    func clearWinsOverPendingAndPreviouslyQueuedLogWrites() async throws {
        let session = PreviewPersistenceSession()
        let storage = PersistenceService<LogEntry>(filename: "logs.json", root: session.persistenceRoot)
        let writes = OSAllocatedUnfairLock(initialState: [Int]())
        let started = AsyncStream<Void>.makeStream()
        let service = LogService(persistenceService: storage) { entries, url in
            if !entries.isEmpty {
                started.continuation.yield()
                Thread.sleep(forTimeInterval: 0.05)
            }
            writes.withLock { $0.append(entries.count) }
            return PersistenceService<LogEntry>.write(entries, to: url)
        }
        service.info("queued")
        for await _ in started.stream { break }
        service.info("pending")
        try service.clearLogs()
        try await Task.sleep(for: .milliseconds(650))
        #expect(writes.withLock { $0 } == [1, 0])
        #expect(try storage.load().isEmpty)
        #expect(service.logs.isEmpty)
    }

    @Test
    func clearingLogsOnlyChangesMemoryAfterSaving() throws {
        let session = PreviewPersistenceSession()
        let storage = PersistenceService<LogEntry>(filename: "logs.json", root: session.persistenceRoot)
        let service = LogService(persistenceService: storage)
        service.info("fixture")
        try service.flush().get()
        let ids = service.logs.map(\.id)
        try FileManager.default.removeItem(at: storage.storageURL)
        try FileManager.default.createDirectory(at: storage.storageURL, withIntermediateDirectories: false)
        #expect(throws: ProjectServiceError.self) { try service.clearLogs() }
        #expect(service.persistenceError != nil)
        #expect(service.logs.map(\.id) == ids)
        try FileManager.default.removeItem(at: storage.storageURL)
        try service.clearLogs()
        #expect(service.logs.isEmpty)
        #expect(service.persistenceError == nil)
        #expect(try storage.load().isEmpty)
    }
}
