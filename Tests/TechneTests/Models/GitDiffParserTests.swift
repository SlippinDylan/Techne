import Foundation
import XCTest
@testable import Techne

nonisolated final class GitDiffParserTests: XCTestCase {
    func testHunksNumbersNoNewlineAndUnequalReplacementRuns() throws {
        let patch = """
        diff --git a/foo b/foo
        --- a/foo
        +++ b/foo
        @@ -7,3 +7,4 @@ sample
         context
        -let name = old
        -last
        +let name = new
        +more
        +last
        \\ No newline at end of file
        @@ -22 +23 @@
        -before
        +after
        """
        guard case let .text(hunks) = try GitDiffParser.parse(Data(patch.utf8)) else { return XCTFail("expected text") }
        XCTAssertEqual(hunks.count, 2)
        let first = hunks[0], second = hunks[1]
        XCTAssertEqual(first.lines.map(\.oldLineNumber), [7, 8, 9, nil, nil, nil])
        XCTAssertEqual(first.lines.map(\.newLineNumber), [7, nil, nil, 8, 9, 10])
        XCTAssertEqual(first.rows.count, 4)
        XCTAssertNil(first.rows.last?.left)
        XCTAssertEqual(first.rows.last?.right?.noFinalNewline, true)
        XCTAssertEqual(second.lines.first?.oldLineNumber, 22)
        XCTAssertEqual(second.lines.last?.newLineNumber, 23)
        XCTAssertEqual(first.rows[1].left?.segments.filter(\.isEmphasized).map(\.text).joined(), "old")
        XCTAssertEqual(first.rows[1].right?.segments.filter(\.isEmphasized).map(\.text).joined(), "new")
        XCTAssertEqual(first.rows[1].left?.segments.map(\.text).joined(), "let name = old")
    }

    func testSuppressedBlankContextConsumesBothLineNumbers() throws {
        let patch = "@@ -3,2 +5,2 @@\n\n-old\n+new\n"
        guard case let .text(hunks) = try GitDiffParser.parse(Data(patch.utf8)) else { return XCTFail() }
        XCTAssertEqual(hunks[0].lines.map(\.text), ["", "old", "new"])
        XCTAssertEqual(hunks[0].lines.map(\.oldLineNumber), [3, 4, nil])
        XCTAssertEqual(hunks[0].lines.map(\.newLineNumber), [5, nil, 6])
    }

    func testRenameHeadersBinaryAndModeOnlyPatches() throws {
        let rename = Data(#"""
        diff --git "a/old\tname" "b/new\tname"
        similarity index 100%
        rename from "old\tname"
        rename to "new\tname"
        """#.utf8)
        XCTAssertEqual(try GitDiffParser.parse(rename, rename: ("old\tname", "new\tname")), .empty)
        XCTAssertThrowsError(try GitDiffParser.parse(rename, rename: ("different", "new\tname")))
        XCTAssertEqual(try GitDiffParser.parse(Data("Binary files a/image and b/image differ\n".utf8)), .binary)
        XCTAssertEqual(try GitDiffParser.parse(Data("old mode 100644\nnew mode 100755\n".utf8)), .empty)
    }

    func testLimitsAndInlineWorkBudget() throws {
        let limit = GitDiffParser.byteLimit
        XCTAssertEqual(try GitDiffParser.parse(Data(repeating: 65, count: limit + 1)), .oversized(byteCount: limit + 1, lineCount: nil))
        let many = Data(String(repeating: "x\n", count: 5001).utf8)
        XCTAssertEqual(GitDiffParser.untracked(many), .oversized(byteCount: many.count, lineCount: 5001))
        let manyPatch = Data(("@@ -0,0 +1,5001 @@\n" + String(repeating: "+a\n", count: 5001)).utf8)
        XCTAssertEqual(try GitDiffParser.parse(manyPatch), .oversized(byteCount: manyPatch.count, lineCount: 5001))
        for body in ["-" + String(repeating: "a", count: 501) + "\n+b", String(repeating: "-a\n", count: 40) + "+b"] {
            guard case let .text(hunks) = try GitDiffParser.parse(Data(("@@ -1 +1 @@\n" + body).utf8)) else { return XCTFail() }
            XCTAssertTrue(hunks[0].lines.allSatisfy { $0.segments.isEmpty })
        }
        XCTAssertEqual(GitDiffParser.untracked(Data([65, 0, 66])), .binary)
        XCTAssertEqual(GitDiffParser.untracked(Data()), .empty)
        guard case let .text(hunks) = GitDiffParser.untracked(Data("\n雪\n".utf8)) else { return XCTFail() }
        XCTAssertEqual(hunks[0].lines.map(\.text), ["", "雪"])
        XCTAssertFalse(hunks[0].lines[1].noFinalNewline)
    }

    func testSubmoduleOnlyChangesRemainVisibleAndDistinguishCommitFromLocalEdits() throws {
        for (flags, pointer, dirty) in [("SC..", true, false), ("S.M.", false, true), ("S..U", false, true)] {
            let status = Data("1 .M \(flags) 160000 160000 160000 a a nested module\0".utf8)
            let changes = try GitDiffIndex.changes(status)
            XCTAssertEqual(changes.count, 1)
            let file = try XCTUnwrap(changes.first)
            XCTAssertFalse(file.hasStagedChanges)
            XCTAssertTrue(file.hasUnstagedChanges)
            XCTAssertFalse(file.countsAvailable)
            XCTAssertNil(file.discard)
            XCTAssertEqual(file.readOnlyContent, .submodule(pointerChanged: pointer, dirty: dirty))
        }
    }

    func testNulDelimitedStatusAndNumstatDoNotParseDisplayPathSyntax() throws {
        let name = "new\t雪\n\".txt"
        let changes = try GitDiffIndex.changes(Data(("2 RM N... 100644 100644 100644 a b R100 " + name + "\0old name\0u UU N... 100644 100644 100644 100644 a b c conflict\02 C. N... 100644 100644 100644 a b C100 copy\0source\0").utf8))
        XCTAssertEqual(changes.map(\.status), [.renamed, .conflicted, .copied])
        XCTAssertEqual(changes.first?.path, name)
        XCTAssertEqual(changes.first?.oldPath, "old name")
        XCTAssertTrue(try XCTUnwrap(changes.first).hasUnstagedChanges)
        let counts = try GitDiffIndex.counts(Data(("12\t2\t\0old name\0" + name + "\0-\t-\timage\0").utf8))
        XCTAssertEqual(counts[name]?.added, 12)
        XCTAssertEqual(counts[name]?.deleted, 2)
        XCTAssertEqual(counts["image"]?.binary, true)
        XCTAssertThrowsError(try GitDiffIndex.changes(Data("R  missing-source\0".utf8)))
    }

    @MainActor
    func testVisualSegmentChunksLargeChangeBlocksAboveLimit() {
        let count = DiffVisualSegment.maxChangeBlockLines + 25
        let rows = (0..<count).map { index in
            DiffSideBySideRow(
                id: index,
                left: nil,
                right: DiffLine(id: index, kind: .addition, oldLineNumber: nil, newLineNumber: index + 1, text: "line \(index)")
            )
        }
        let segments = DiffVisualSegment.segments(for: rows)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(Set(segments.map(\.id)).count, 2)
        if case let .change(_, _, deletions, additions) = segments[0] {
            XCTAssertTrue(deletions.isEmpty)
            XCTAssertEqual(additions.count, DiffVisualSegment.maxChangeBlockLines)
        } else {
            XCTFail("Expected first chunk to be a change segment")
        }
        if case let .change(_, _, _, additions) = segments[1] {
            XCTAssertEqual(additions.count, 25)
        } else {
            XCTFail("Expected second chunk to be a change segment")
        }
    }
}
