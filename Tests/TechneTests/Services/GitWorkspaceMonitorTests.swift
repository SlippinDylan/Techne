import Foundation
import XCTest
@testable import Techne

nonisolated final class GitWorkspaceMonitorTests: XCTestCase {
    @MainActor func testNestedProjectReceivesSiblingEditsFromTheWorktreeStream() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let package = root.appending(path: "site")
        let sibling = root.appending(path: "api")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        let git = GitCommand.process(["init", "-q"], in: root)
        let result = try await ProcessUtils.runAndCapture(git)
        XCTAssertEqual(result.terminationStatus, 0)
        let location = GitWorkspaceMonitor.Location(for: package.path)
        XCTAssertEqual(location.root, ProjectPath.canonical(root.path))
        XCTAssertEqual(location, GitWorkspaceMonitor.Location(for: sibling.path))

        let updates = AsyncStream<Void>.makeStream()
        let monitor = GitWorkspaceMonitor(location: location) { updates.continuation.yield(()) }
        try XCTSkipUnless(monitor.start(), "The host declined to start the FSEvents stream.")
        defer { monitor.stop(); updates.continuation.finish() }
        try Data("change".utf8).write(to: sibling.appending(path: "source.txt"))

        let received = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in updates.stream { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(8))
                return false
            }
            let delivered = await group.next() == true
            group.cancelAll()
            return delivered
        }
        XCTAssertTrue(received)
    }
}
