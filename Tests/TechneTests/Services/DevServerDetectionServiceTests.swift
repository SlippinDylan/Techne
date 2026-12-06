import Foundation
import Testing
@testable import Techne

@MainActor
struct DevServerDetectionServiceTests {
    @Test
    func largeScanDrainsBothPipesAndRunsPendingRefresh() async throws {
        let started = AsyncStream<Void>.makeStream()
        var scans = 0
        var published = 0
        let detection = DevServerDetectionService(notifications: NotificationCenter(), logService: LogService(initialLogs: []), scan: {
            scans += 1
            started.continuation.yield()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/awk")
            process.arguments = ["BEGIN { for (i=0; i<20000; i++) { print \"irrelevant output line\"; print \"diagnostic output line\" > \"/dev/stderr\" } }"]
            return try await DevServerDetectionService.detectServers(using: process)
        }, onScan: { _ in published += 1 })
        detection.refresh()
        for await _ in started.stream { break }
        detection.refresh()
        detection.refresh()
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while detection.isLoading && .now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!detection.isLoading)
        #expect(scans == 2)
        #expect(published == 1)
    }
}
