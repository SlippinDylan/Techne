import Foundation
import XCTest
@testable import Techne

nonisolated final class DiffWorkspaceStateTests: XCTestCase {
    @MainActor func testFailedRefreshKeepsFilesBrowsableAndDisablesDiscardUntilSuccess() throws {
        var state = DiffWorkspaceState()
        let request = DiffWorkspaceState.Request(path: "/repo", status: 1, refresh: 0, manual: 0)
        let next = DiffWorkspaceState.Request(path: "/repo", status: 2, refresh: 0, manual: 0)
        let files = ["a", "b"].map { DiffFileChange(path: $0, oldPath: nil, status: .modified, hasStagedChanges: false, hasUnstagedChanges: true) }
        let snapshot = GitDiffSnapshot(root: URL(fileURLWithPath: request.path), head: nil, files: files)
        state.succeed(snapshot, for: request)
        let key = try XCTUnwrap(state.fileRequest)
        state.begin(next)
        state.fail("refresh failed")
        XCTAssertEqual(state.fileRequest, key)
        XCTAssertFalse(state.allowsDiscard(for: next))
        state.selection = "b"
        let stale = try XCTUnwrap(state.fileRequest)
        XCTAssertEqual(stale.generation, key.generation)
        let detail = DiffFile(change: files[1], content: .binary, review: nil)
        state.display(detail, for: stale)
        XCTAssertEqual(state.detail, detail.content)
        XCTAssertEqual(state.error, "refresh failed")
        state.succeed(snapshot, for: next)
        XCTAssertTrue(state.allowsDiscard(for: next))
        XCTAssertNil(state.error)
    }

    @MainActor func testBackgroundReloadRetainsViewportAndRejectsLateFileResults() throws {
        let request = DiffWorkspaceState.Request(path: "/repo", status: 1, refresh: 0, manual: 0)
        let change = DiffFileChange(path: "a", oldPath: nil, status: .modified, hasStagedChanges: false, hasUnstagedChanges: true)
        let snapshot = GitDiffSnapshot(root: URL(fileURLWithPath: request.path), head: nil, files: [change])
        let detail = DiffFile(change: change, content: .text([]), review: nil)
        var state = DiffWorkspaceState()
        state.succeed(snapshot, for: request)
        let first = try XCTUnwrap(state.fileRequest)
        state.display(detail, for: first)
        state.begin(request)
        XCTAssertEqual(state.detail, detail.content)
        state.succeed(snapshot, for: request)
        XCTAssertEqual(state.detail, detail.content)
        let second = try XCTUnwrap(state.fileRequest)
        XCTAssertNotEqual(first, second)
        state.display(DiffFile(change: change, content: .empty, review: nil), for: first)
        XCTAssertEqual(state.detail, detail.content)
        state.display(detail, for: second)
        XCTAssertEqual(state.detailGeneration, second.generation)
        state.succeed(nil, for: request)
        XCTAssertNil(state.detail)
        XCTAssertNil(state.selection)
        state.begin(.init(path: "/other", status: 0, refresh: 0, manual: 0))
        state.display(detail, for: second)
        XCTAssertNil(state.detail)
    }
}
