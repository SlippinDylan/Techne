import Foundation
import Testing
@testable import Techne

@MainActor
struct LogServiceTests {
    @Test
    func clearingLogsOnlyChangesMemoryAfterSaving() throws {
        let session = PreviewPersistenceSession()
        let storage = PersistenceService<LogEntry>(filename: "logs.json", root: session.persistenceRoot)
        let service = LogService(persistenceService: storage)
        service.info("fixture")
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
