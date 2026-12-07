import Foundation
import XCTest
@testable import Techne

nonisolated final class GitDiffServiceTests: XCTestCase {
    private let git = GitDiffService()

    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func command(_ args: [String], at dir: URL) async throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.currentDirectoryURL = dir
        p.arguments = ["--no-optional-locks", "--literal-pathspecs"] + args
        let result = try await ProcessUtils.runAndCapture(p)
        guard result.terminationStatus == 0 else { throw GitDiffError.command(String(decoding: result.standardError, as: UTF8.self)) }
        return result.standardOutput
    }

    private func clone() async throws -> URL {
        let dir = try directory()
        let bundle = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/branch-cleanup.bundle")
        _ = try await command(["clone", "-q", "--branch", "source", "--", bundle.path, "."], at: dir)
        return dir
    }

    private func snapshot(_ project: URL, service: GitDiffService = .init()) async throws -> GitDiffSnapshot {
        let result = try await service.snapshot(at: project.path)
        return try XCTUnwrap(result)
    }

    func testNestedProjectShowsRepoWideTrackedAndUntrackedChangesWithLiteralNames() async throws {
        let root = try await clone()
        let project = root.appending(path: "packages/site")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let clean = try await snapshot(project)
        XCTAssertTrue(clean.files.isEmpty)

        let tracked = root.appending(path: "package.json")
        try Data("index\n".utf8).write(to: tracked)
        _ = try await command(["add", "--", "package.json"], at: root)
        try Data("final\n".utf8).write(to: tracked)
        try FileManager.default.removeItem(at: root.appending(path: ".gitignore"))
        let name = "雪 \"note\"\n.txt"
        try Data("one\ntwo".utf8).write(to: project.appendingPathComponent(name))
        try Data([1, 0, 2]).write(to: project.appending(path: "image.bin"))

        let result = try await snapshot(project)
        XCTAssertEqual(result.root.path, root.resolvingSymlinksInPath().standardizedFileURL.path)
        XCTAssertEqual(result.files.count, 4)
        let file = try XCTUnwrap(result.files.first { $0.path == "package.json" })
        XCTAssertTrue(file.hasStagedChanges && file.hasUnstagedChanges)
        XCTAssertNil(file.discard)
        let loaded = try await git.file(file, in: result)
        guard case let .text(hunks) = loaded.content else { return XCTFail() }
        XCTAssertEqual(hunks.flatMap(\.lines).filter { $0.kind == .addition }.map(\.text), ["index", "final"])
        XCTAssertEqual(hunks.map(\.comparison), [.staged, .unstaged])
        XCTAssertEqual(file.addedCount, 2)
        XCTAssertEqual(file.deletedCount, hunks.flatMap(\.lines).filter { $0.kind == .deletion }.count)
        XCTAssertEqual(result.files.first { $0.path == ".gitignore" }?.status, .deleted)
        let note = try XCTUnwrap(result.files.first { $0.path == "packages/site/" + name })
        XCTAssertEqual(note.addedCount, 2)
        XCTAssertEqual(note.discard, .trash)
        let image = try XCTUnwrap(result.files.first { $0.path.hasSuffix(".bin") })
        let binary = try await git.file(image, in: result)
        XCTAssertEqual(binary.content, .binary)
    }

    func testRenameAndSingleFileRestoreIncludingIndex() async throws {
        let root = try await clone()
        let sentinel = root.appending(path: "keep")
        try Data([7]).write(to: sentinel)
        let old = "package.json", new = "名 with spaces.json"
        let original = try Data(contentsOf: root.appending(path: old))
        _ = try await command(["config", "status.renames", "false"], at: root)
        _ = try await command(["config", "diff.renames", "false"], at: root)
        _ = try await command(["mv", "--", old, new], at: root)
        let renamed = try await snapshot(root)
        let change = try XCTUnwrap(renamed.files.first { $0.path == new })
        XCTAssertEqual(change.status, .renamed)
        XCTAssertEqual(change.oldPath, old)
        let patch = try await git.file(change, in: renamed)
        XCTAssertEqual(patch.content, .empty)
        try await git.discardFile(patch, in: renamed, project: root.path)
        XCTAssertEqual(try Data(contentsOf: root.appending(path: old)), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: new).path))

        try Data("staged".utf8).write(to: root.appending(path: old))
        _ = try await command(["add", "--", old], at: root)
        try Data("unstaged".utf8).write(to: root.appending(path: old))
        let mixed = try await snapshot(root)
        let reviewed = try await git.file(try XCTUnwrap(mixed.files.first { $0.path == old }), in: mixed)
        try await git.discardFile(reviewed, in: mixed, project: root.path)
        let remaining = try await snapshot(root)
        XCTAssertEqual(remaining.files.map(\.path), ["keep"])
        XCTAssertEqual(try Data(contentsOf: root.appending(path: old)), original)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([7]))
    }

    func testUnbornStagesAndProjectScopedTrash() async throws {
        let root = try directory()
        let absent = try await git.snapshot(at: root.path)
        XCTAssertNil(absent)
        _ = try await command(["init", "-q"], at: root)
        let file = root.appending(path: "new.txt")
        try Data("staged\n".utf8).write(to: file)
        _ = try await command(["add", "--", "new.txt"], at: root)
        try Data("changed\n".utf8).write(to: file)
        let name = ":(glob)*literal"
        let loose = root.appendingPathComponent(name)
        try Data([42]).write(to: loose)
        // Inject a temporary trash destination to keep the user's Trash untouched.
        let trash = try directory().appending(path: "trashed")
        let service = GitDiffService(trash: { try FileManager.default.moveItem(at: $0, to: trash) })
        let result = try await snapshot(root, service: service)
        XCTAssertNil(result.head)
        let staged = try XCTUnwrap(result.files.first { $0.path == "new.txt" })
        XCTAssertNil(staged.discard)
        let patch = try await service.file(staged, in: result)
        guard case let .text(hunks) = patch.content else { return XCTFail() }
        XCTAssertEqual(hunks.map(\.comparison), [.staged, .unstaged])
        let untracked = try XCTUnwrap(result.files.first { $0.path == name })
        try await service.discardFile(service.file(untracked, in: result), in: result, project: root.path)
        XCTAssertEqual(try Data(contentsOf: trash), Data([42]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: loose.path))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "changed\n")
    }

    func testCancelledStagedEditsHaveTwoLabelledComparisonsAndMatchingCounts() async throws {
        let root = try await clone()
        let url = root.appending(path: "package.json")
        let original = try Data(contentsOf: url)
        try Data("intermediate\n".utf8).write(to: url)
        _ = try await command(["add", "--", "package.json"], at: root)
        try original.write(to: url)
        let result = try await snapshot(root)
        let change = try XCTUnwrap(result.files.first)
        let loaded = try await git.file(change, in: result)
        guard case let .text(hunks) = loaded.content else { return XCTFail() }
        XCTAssertEqual(hunks.map(\.comparison), [.staged, .unstaged])
        let lines = hunks.flatMap(\.lines)
        XCTAssertEqual(change.addedCount, lines.filter { $0.kind == .addition }.count)
        XCTAssertEqual(change.deletedCount, lines.filter { $0.kind == .deletion }.count)
    }

    func testBinaryAndOversizedTrackedFilesStayOutOfRenderer() async throws {
        let root = try await clone()
        try Data([0, 1]).write(to: root.appending(path: ".gitignore"))
        try Data(repeating: 65, count: GitDiffParser.byteLimit + 100).write(to: root.appending(path: "package.json"))
        let result = try await snapshot(root)
        let binary = try await git.file(try XCTUnwrap(result.files.first { $0.path == ".gitignore" }), in: result)
        XCTAssertEqual(binary.content, .binary)
        let large = try await git.file(try XCTUnwrap(result.files.first { $0.path == "package.json" }), in: result)
        guard case let .oversized(bytes, _) = large.content else { return XCTFail() }
        XCTAssertGreaterThan(try XCTUnwrap(bytes), GitDiffParser.byteLimit)
    }

    func testReplacingAFileWithADirectoryCannotRecursivelyRestoreStagedChildren() async throws {
        let root = try await clone()
        let path = root.appending(path: "package.json")
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        let child = path.appending(path: "new")
        try Data([33]).write(to: child)
        _ = try await command(["add", "--", "package.json"], at: root)
        try FileManager.default.removeItem(at: path)
        let result = try await snapshot(root)
        let file = try XCTUnwrap(result.files.first { $0.path == "package.json" })
        XCTAssertNil(file.discard)
        do { try await git.discardFile(git.file(file, in: result), in: result, project: root.path); XCTFail("recursive restore") }
        catch GitDiffError.changed {}
        let staged = try await command(["ls-files", "-z", "--", "package.json/new"], at: root)
        XCTAssertFalse(staged.isEmpty)
    }

    func testUnsafeStaleAndOutOfScopeFilesCannotBeDiscarded() async throws {
        let root = try await clone()
        let outside = try directory().appending(path: "outside")
        try Data([90]).write(to: outside)
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let result = try await snapshot(root)
        let unsafe = try XCTUnwrap(result.files.first { $0.path == "link" })
        XCTAssertNil(unsafe.discard)
        do { _ = try await git.file(unsafe, in: result); XCTFail("followed a symlink outside the worktree") }
        catch GitDiffError.unsafePath {}
        try FileManager.default.createSymbolicLink(at: root.appending(path: "alias"), withDestinationURL: outside.deletingLastPathComponent())
        for path in ["../outside", "/absolute", ".git/config", "x/../file", "link", "alias/missing"] {
            XCTAssertThrowsError(try GitDiffPaths.url(path, inside: root))
            let forged = DiffFileChange(path: path, oldPath: nil, status: .untracked, hasStagedChanges: false,
                                        hasUnstagedChanges: true, discard: .trash)
            do { try await git.discardFile(git.file(forged, in: result), in: result, project: root.path); XCTFail("accepted unsafe path") }
            catch GitDiffError.unsafePath {}
        }
        let target = root.appending(path: "outside-package.txt")
        try Data([7]).write(to: target)
        let child = root.appending(path: "package")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let latest = try await snapshot(root)
        let loose = try XCTUnwrap(latest.files.first { $0.path == "outside-package.txt" })
        let reviewedLoose = try await git.file(loose, in: latest)
        do { try await git.discardFile(reviewedLoose, in: latest, project: child.path); XCTFail("crossed project boundary") }
        catch GitDiffError.changed {}
        _ = try await command(["add", "--", loose.path], at: root)
        do { try await git.discardFile(reviewedLoose, in: latest, project: root.path); XCTFail("stale untracked action") }
        catch GitDiffError.changed {}
        XCTAssertEqual(try Data(contentsOf: outside), Data([90]))
        XCTAssertEqual(try Data(contentsOf: target), Data([7]))
    }

    func testRecreatedStagedDeletionCountsAndRendersEachHalfOnce() async throws {
        let root = try await clone()
        let path = "package.json"
        let url = root.appending(path: path)
        let original = try String(contentsOf: url, encoding: .utf8)
        _ = try await command(["rm", "--cached", "--", path], at: root)
        try Data("replacement\nsecond\n".utf8).write(to: url)
        let result = try await snapshot(root)
        XCTAssertEqual(result.files.count, 1)
        let file = try XCTUnwrap(result.files.first)
        let detail = try await git.file(file, in: result)
        guard case let .text(hunks) = detail.content else { return XCTFail() }
        XCTAssertEqual(hunks.map(\.comparison), [.staged, .unstaged])
        XCTAssertEqual(hunks[0].lines.map(\.text), original.split(separator: "\n").map(String.init))
        XCTAssertTrue(hunks[0].lines.allSatisfy { $0.kind == .deletion })
        XCTAssertEqual(hunks[1].lines.map(\.text), ["replacement", "second"])
        XCTAssertEqual(file.addedCount, 2)
        XCTAssertEqual(file.deletedCount, hunks[0].lines.count)
        XCTAssertNil(file.discard)
    }

    func testProjectScopeIncludesBothLinkLocationAndTargetAndBothRenamePaths() async throws {
        let root = try await clone()
        let site = root.appending(path: "site")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let inside = site.appending(path: "target")
        try Data([42]).write(to: inside)
        let outside = root.appending(path: ".gitignore")
        for (link, target) in [(root.appending(path: "incoming"), inside), (site.appending(path: "outgoing"), outside)] {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        }
        _ = try await command(["add", "--", "incoming", "site/outgoing"], at: root)
        _ = try await command(["mv", "--", "package.json", "site/new"], at: root)
        let result = try await snapshot(site)
        for path in ["incoming", "site/outgoing", "site/new"] {
            let change = try XCTUnwrap(result.files.first { $0.path == path })
            XCTAssertNil(change.discard, path)
        }
        let topLevel = try await snapshot(root)
        for path in ["incoming", "site/outgoing", "site/new"] {
            let change = try XCTUnwrap(topLevel.files.first { $0.path == path })
            let reviewed = try await git.file(change, in: topLevel)
            do { try await git.discardFile(reviewed, in: topLevel, project: site.path); XCTFail(path) }
            catch GitDiffError.changed {}
        }
    }

    func testTrashRejectsSwappedDirectoryAndSymlinkAndRollsBackFailures() throws {
        let root = try directory().resolvingSymlinksInPath()
        let target = root.appending(path: "target")
        try Data([33]).write(to: target)
        for name in ["dir", "link"] {
            let path = root.appending(path: name)
            try Data([42]).write(to: path)
            let prepared = try GitTrashEntry(root: root, path: name, expected: XCTUnwrap(GitEntryIdentity.read(at: path)))
            try FileManager.default.moveItem(at: path, to: root.appending(path: name + "-original"))
            if name == "dir" {
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
                try Data([88]).write(to: path.appending(path: "child"))
            } else {
                try FileManager.default.createSymbolicLink(at: path, withDestinationURL: target)
            }
            XCTAssertThrowsError(try prepared.moveToTrash { _ in XCTFail("Unreviewed item reached Trash") })
            XCTAssertEqual(try Data(contentsOf: root.appending(path: name + "-original")), Data([42]))
            if name == "dir" { XCTAssertEqual(try Data(contentsOf: path.appending(path: "child")), Data([88])) }
            else { XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: path.path), target.path) }
        }
        let prepared = try GitTrashEntry(root: root, path: "target", expected: XCTUnwrap(GitEntryIdentity.read(at: target)))
        XCTAssertThrowsError(try prepared.moveToTrash { staged in
            XCTAssertNotEqual(staged, target)
            XCTAssertEqual(try Data(contentsOf: staged), Data([33]))
            throw POSIXError(.EACCES)
        })
        XCTAssertEqual(try Data(contentsOf: target), Data([33]))
    }

    func testDiscardRejectsLaterWorktreeIndexAndHeadChanges() async throws {
        let root = try await clone()
        let path = "package.json"
        let url = root.appending(path: path)
        try Data("index\n".utf8).write(to: url)
        _ = try await command(["add", "--", path], at: root)
        try Data("first\n".utf8).write(to: url)
        func review(_ name: String) async throws -> (GitDiffSnapshot, DiffFile) {
            let result = try await snapshot(root)
            return try await (result, git.file(XCTUnwrap(result.files.first { $0.path == name }), in: result))
        }
        func reject(_ pair: (GitDiffSnapshot, DiffFile)) async throws {
            do { try await git.discardFile(pair.1, in: pair.0, project: root.path); XCTFail("Accepted a stale review") }
            catch GitDiffError.changed {}
        }

        let working = try await review(path)
        try Data("later\n".utf8).write(to: url)
        try await reject(working)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "later\n")

        let staged = try await review(path)
        let blob = try await command(["rev-parse", "origin/target:package.json"], at: root)
        let oid = String(decoding: blob, as: UTF8.self).trimmingCharacters(in: .newlines)
        _ = try await command(["update-index", "--cacheinfo", "100644", oid, path], at: root)
        try await reject(staged)
        let liveBlob = try await command(["rev-parse", ":package.json"], at: root)
        XCTAssertEqual(blob, liveBlob)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "later\n")

        let loose = root.appending(path: "keep")
        try Data([41]).write(to: loose)
        let firstLoose = try await review("keep")
        try Data([55]).write(to: loose)
        try await reject(firstLoose)
        let head = try await review("keep")
        _ = try await command(["restore", "--source=HEAD", "--worktree", "--staged", "--", path], at: root)
        _ = try await command(["switch", "--detach", "origin/target"], at: root)
        try await reject(head)
        XCTAssertEqual(try Data(contentsOf: loose), Data([55]))
    }

    func testEmbeddedRepositoryAndGitlinkAreReadOnlyWithDistinctSummaries() async throws {
        let root = try await clone()
        let nested = root.appending(path: "embedded")
        _ = try await command(["clone", "-q", "--", root.path, nested.path], at: root)
        let untracked = try await snapshot(root)
        let embedded = try XCTUnwrap(untracked.files.first { $0.path == "embedded/" })
        XCTAssertNil(embedded.discard)
        XCTAssertFalse(embedded.countsAvailable)
        let unsupported = try await git.file(embedded, in: untracked)
        XCTAssertEqual(unsupported.content, .unsupportedFile)

        _ = try await command(["add", "--", "embedded"], at: root)
        try Data("dirty\n".utf8).write(to: nested.appending(path: "package.json"))
        _ = try await command(["config", "diff.ignoreSubmodules", "all"], at: root)
        let result = try await snapshot(root)
        let gitlink = try XCTUnwrap(result.files.first { $0.path == "embedded" })
        XCTAssertNil(gitlink.discard)
        XCTAssertFalse(gitlink.countsAvailable)
        let detail = try await git.file(gitlink, in: result)
        XCTAssertEqual(detail.content, .submodule(pointerChanged: true, dirty: true))
        XCTAssertNil(detail.review)
    }

    func testStagedDeletionOfIgnoredOnDiskFileIsNotDiscardable() async throws {
        let root = try await clone()
        let fileURL = root.appending(path: "package.json")
        try Data("package.json\n".utf8).write(to: root.appending(path: ".gitignore"))
        _ = try await command(["rm", "--cached", "--", "package.json"], at: root)
        try Data("{\"local\":\"secret\"}\n".utf8).write(to: fileURL)

        let result = try await snapshot(root)
        let entry = try XCTUnwrap(result.files.first { $0.path == "package.json" })
        XCTAssertEqual(entry.status, .deleted)
        XCTAssertNil(entry.discard)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "{\"local\":\"secret\"}\n")
    }

    func testSnapshotDefersUntrackedLineCountingAboveLimitWhilePreservingOnDemandRead() async throws {
        let root = try await clone()
        let fileCount = GitDiffService.untrackedEagerCountLimit + 4
        for index in 0..<fileCount {
            let file = root.appending(path: "extra-\(index).txt")
            try Data("line1\nline2\n".utf8).write(to: file)
        }

        let result = try await snapshot(root)
        XCTAssertEqual(result.files.count, fileCount)
        let sample = try XCTUnwrap(result.files.first { $0.path == "extra-0.txt" })
        XCTAssertFalse(sample.countsAvailable)
        XCTAssertNotNil(sample.discard)

        let loaded = try await git.file(sample, in: result)
        guard case let .text(hunks) = loaded.content else { return XCTFail("Expected on-demand untracked text content") }
        XCTAssertEqual(hunks.first?.lines.map(\.text), ["line1", "line2"])
    }

    func testCaseOnlyRenameRemainsDiscardableWhileSeparateIgnoredOldPathStaysBlocked() async throws {
        let root = try await clone()
        let originalPackage = try Data(contentsOf: root.appending(path: "package.json"))
        _ = try await command(["mv", "-f", "--", "package.json", "PACKAGE.json"], at: root)
        let lowerToUpperSnapshot = try await snapshot(root)
        let lowerToUpperEntry = try XCTUnwrap(lowerToUpperSnapshot.files.first { $0.path == "PACKAGE.json" })
        XCTAssertEqual(lowerToUpperEntry.status, .renamed)
        XCTAssertEqual(lowerToUpperEntry.discard, .restore)
        let lowerToUpperLoaded = try await git.file(lowerToUpperEntry, in: lowerToUpperSnapshot)
        try await git.discardFile(lowerToUpperLoaded, in: lowerToUpperSnapshot, project: root.path)
        let afterLowerToUpperEntries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(afterLowerToUpperEntries.contains("package.json"))
        XCTAssertFalse(afterLowerToUpperEntries.contains("PACKAGE.json"))
        XCTAssertEqual(try Data(contentsOf: root.appending(path: "package.json")), originalPackage)
        let cleanAfterLower = try await snapshot(root)
        XCTAssertTrue(cleanAfterLower.files.isEmpty)

        _ = try await command(["config", "user.email", "test@example.com"], at: root)
        _ = try await command(["config", "user.name", "Techne Test"], at: root)
        let upperFile = root.appending(path: "Foo.swift")
        let upperContent = Data("struct Foo {}\n".utf8)
        try upperContent.write(to: upperFile)
        _ = try await command(["add", "--", "Foo.swift"], at: root)
        _ = try await command(["commit", "-m", "add uppercase file"], at: root)
        _ = try await command(["mv", "-f", "--", "Foo.swift", "foo.swift"], at: root)
        let upperToLowerSnapshot = try await snapshot(root)
        let upperToLowerEntry = try XCTUnwrap(upperToLowerSnapshot.files.first { $0.path == "foo.swift" })
        XCTAssertEqual(upperToLowerEntry.status, .renamed)
        XCTAssertEqual(upperToLowerEntry.discard, .restore)
        let upperToLowerLoaded = try await git.file(upperToLowerEntry, in: upperToLowerSnapshot)
        try await git.discardFile(upperToLowerLoaded, in: upperToLowerSnapshot, project: root.path)
        let afterUpperToLowerEntries = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(afterUpperToLowerEntries.contains("Foo.swift"))
        XCTAssertFalse(afterUpperToLowerEntries.contains("foo.swift"))
        XCTAssertEqual(try Data(contentsOf: upperFile), upperContent)
        let cleanAfterUpper = try await snapshot(root)
        XCTAssertTrue(cleanAfterUpper.files.isEmpty)

        _ = try await command(["mv", "-f", "--", "package.json", "other.json"], at: root)
        try Data("package.json\n".utf8).write(to: root.appending(path: ".gitignore"))
        try Data("{\"ignored\":\"local\"}\n".utf8).write(to: root.appending(path: "package.json"))

        let blockedSnapshot = try await snapshot(root)
        let blockedEntry = try XCTUnwrap(blockedSnapshot.files.first { $0.path == "other.json" })
        XCTAssertEqual(blockedEntry.status, .renamed)
        XCTAssertNil(blockedEntry.discard)
    }
}
