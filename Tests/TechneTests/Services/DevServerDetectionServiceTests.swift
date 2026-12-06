import Foundation
import Testing
import os
@testable import Techne

@MainActor
struct DevServerDetectionServiceTests {
    @Test
    func duplicateListenersUseOneMetadataBatchAndUniqueEndpoints() async {
        let batches = OSAllocatedUnfairLock(initialState: [[Int32]]())
        let parser = DevServerParser(devProcesses: ["node"], metadata: { pids in
            batches.withLock { $0.append(pids) }
            return ([11: "node vite", 12: "node next"], [11: "/web", 12: "/api"])
        })
        let servers = await parser.parseDevServers(from: """
        node 11 user 5u IPv4 0x1 0t0 TCP *:3000 (LISTEN)
        node 11 user 6u IPv6 0x2 0t0 TCP *:3000 (LISTEN)
        node 11 user 7u IPv4 0x3 0t0 TCP 127.0.0.1:3001 (LISTEN)
        node 12 user 8u IPv6 0x4 0t0 TCP [::1]:3000 (LISTEN)
        """)
        #expect(batches.withLock { $0 } == [[11, 12]])
        #expect(servers.map(\.port) == [3000, 3001, 3000])
        #expect(Set(servers.map(\.id)).count == 3)
        #expect(servers.map(\.projectPath) == ["/web", "/web", "/api"])
        #expect(servers.map(\.serverType) == [.vite, .vite, .nextjs])
    }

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
