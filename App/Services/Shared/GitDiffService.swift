import Darwin
import Foundation

nonisolated struct GitDiffService: Sendable {
    static let untrackedEagerCountLimit = 32
    private let trash: @Sendable (URL) throws -> Void

    init(trash: @escaping @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }) {
        self.trash = trash
    }

    private static let diff = GitDiffIndex.renameOptions + [
        "-c", "diff.suppressBlankEmpty=false", "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=none", "-M"
    ]

    @concurrent func snapshot(at project: String) async throws -> GitDiffSnapshot? {
        guard let root = try await worktree(at: project) else { return nil }
        let head = try await currentHead(root)
        var files = try await changes(root)
        guard !files.isEmpty else { return .init(root: root, head: head, files: []) }
        let paths = Set(files.map(\.path))
        let parents = parentPaths(of: paths)
        let groups = Dictionary(grouping: files.indices.flatMap { i in
            comparisons(for: files[i], head: head).map { ($0, i) }
        }, by: { $0.0 })
        for (comparison, entries) in groups {
            let data = try await run(Self.diff + ["--numstat", "-z"] + comparison.arguments + ["--"], root).standardOutput
            let counts = try GitDiffIndex.counts(data)
            for (_, i) in entries {
                var stats = counts[files[i].path] ?? .init()
                if files[i].status == .renamed, let old = files[i].oldPath, !paths.contains(old), let deletion = counts[old] {
                    stats.deleted += deletion.deleted
                    stats.binary = stats.binary || deletion.binary
                }
                files[i].addedCount += stats.added
                files[i].deletedCount += stats.deleted
                files[i].binary = files[i].binary || stats.binary
            }
        }
        let untrackedCount = files.reduce(into: 0) { total, file in
            if file.readOnlyContent == nil, file.status == .untracked || file.recreatedAfterDeletion {
                total += 1
            }
        }
        let countUntracked = untrackedCount <= Self.untrackedEagerCountLimit
        for i in files.indices {
            try Task.checkCancellation()
            let file = files[i]
            guard file.readOnlyContent == nil else { continue }
            files[i].discard = discardAction(file, paths: paths, parents: parents, root: root, project: project, head: head)
            if file.status == .untracked || file.recreatedAfterDeletion {
                if countUntracked {
                    do {
                        let untracked = try GitDiffPaths.readUntracked(file.path, root: root)
                        files[i].addedCount += untracked.addedCount
                        if case .binary = untracked { files[i].binary = true }
                        if case .oversized = untracked { files[i].countsAvailable = false }
                    } catch {
                        // The row stays navigable so the content pane can report its read error.
                        files[i].discard = nil
                        files[i].countsAvailable = false
                    }
                } else {
                    files[i].countsAvailable = false
                }
            }
        }
        return .init(root: root, head: head, files: files)
    }

    @concurrent func file(_ change: DiffFileChange, in snapshot: GitDiffSnapshot) async throws -> DiffFile {
        if let readOnly = change.readOnlyContent { return .init(change: change, content: readOnly, review: nil) }
        // Bind confirmation to the exact index and filesystem entries surrounding the patch read.
        let before = try await review(change, in: snapshot)
        let content = try await content(of: change, in: snapshot)
        if before != nil, try await review(change, in: snapshot) != before { throw GitDiffError.changed }
        return .init(change: change, content: content, review: before)
    }

    private func content(of change: DiffFileChange, in snapshot: GitDiffSnapshot) async throws -> DiffFileContent {
        if change.status == .untracked {
            return try GitDiffPaths.readUntracked(change.path, root: snapshot.root).content
        }
        let total = change.addedCount + change.deletedCount
        if change.binary { return .binary }
        if total > GitDiffParser.lineLimit { return .oversized(byteCount: nil, lineCount: total) }
        var hunks: [DiffHunk] = []
        var bytes = 0
        var lines = 0
        func append(_ content: DiffFileContent) -> DiffFileContent? {
            switch content {
            case .empty: return nil
            case .text(let more):
                lines += more.reduce(0) { $0 + $1.lines.count }
                if lines > GitDiffParser.lineLimit { return .oversized(byteCount: bytes, lineCount: lines) }
                hunks += more
                return nil
            default: return content
            }
        }

        func read(_ parts: [Comparison]) async throws -> DiffFileContent? {
            for part in parts {
                try Task.checkCancellation()
                let paths = change.restorePaths
                let output = try await run(Self.diff + ["--unified=3"] + part.arguments + ["--"] + paths,
                                           snapshot.root, limit: GitDiffParser.byteLimit - bytes)
                bytes += output.outputByteCount
                if bytes > GitDiffParser.byteLimit { return .oversized(byteCount: bytes, lineCount: nil) }
                let content = try GitDiffParser.parse(output.standardOutput, comparison: part.kind, startingID: hunks.count,
                                                      rename: change.oldPath.map { ($0, change.path) })
                if let special = append(content) { return special }
            }
            return nil
        }

        if let special = try await read(comparisons(for: change, head: snapshot.head)) {
            return special
        }
        if change.recreatedAfterDeletion {
            let addition = try GitDiffPaths.readUntracked(change.path, root: snapshot.root)
            if case .data(let data) = addition {
                bytes += data.count
                if bytes > GitDiffParser.byteLimit { return .oversized(byteCount: bytes, lineCount: nil) }
            }
            if case let .text(more) = addition.content {
                let offset = hunks.count
                let renumbered = more.map { DiffHunk(id: offset + $0.id, header: $0.header, comparison: .unstaged, lines: $0.lines, rows: $0.rows) }
                if let special = append(.text(renumbered)) { return special }
            } else if let special = append(addition.content) { return special }
        }
        return hunks.isEmpty ? .empty : .text(hunks)
    }

    private struct Comparison: Hashable {
        let arguments: [String]
        let kind: DiffHunk.Comparison
    }

    private func comparisons(for file: DiffFileChange, head: String?) -> [Comparison] {
        guard file.readOnlyContent == nil, file.status != .untracked else { return [] }
        // An unmerged index has conflict stages rather than a single staged version.
        if let head, file.status == .conflicted || !(file.hasStagedChanges && file.hasUnstagedChanges) {
            return [.init(arguments: [head], kind: .workingTree)]
        }
        var parts: [Comparison] = []
        if file.hasStagedChanges { parts.append(.init(arguments: ["--cached"] + (head.map { [$0] } ?? []), kind: .staged)) }
        if file.hasUnstagedChanges && !file.recreatedAfterDeletion { parts.append(.init(arguments: [], kind: .unstaged)) }
        return parts
    }

    private func review(_ change: DiffFileChange, in snapshot: GitDiffSnapshot) async throws -> GitDiffReview? {
        guard change.discard != nil else { return nil }
        let root = snapshot.root
        let urls = try change.restorePaths.map { try GitDiffPaths.url($0, inside: root) }
        let index = try await run(["ls-files", "--stage", "-z", "--"] + change.restorePaths, root).standardOutput
        guard try await currentHead(root) == snapshot.head else { throw GitDiffError.changed }
        let entries = try urls.map(GitEntryIdentity.read(at:))
        return .init(head: snapshot.head, index: index, entries: entries)
    }

    @concurrent func discardFile(_ reviewed: DiffFile, in snapshot: GitDiffSnapshot, project: String) async throws {
        let file = reviewed.change
        guard let expected = reviewed.review, let root = try await worktree(at: project), root == snapshot.root,
              expected.head == snapshot.head else { throw GitDiffError.changed }
        let current = try await changes(root)
        let paths = Set(current.map(\.path))
        guard let live = current.first(where: { $0.path == file.path }),
              live.status == file.status, live.oldPath == file.oldPath,
              live.hasStagedChanges == file.hasStagedChanges, live.hasUnstagedChanges == file.hasUnstagedChanges,
              let action = discardAction(live, paths: paths, parents: parentPaths(of: paths), root: root, project: project, head: expected.head),
              action == file.discard else { throw GitDiffError.changed }
        switch action {
        case .trash:
            guard try await review(file, in: snapshot) == expected, let entry = expected.entries[0] else {
                throw GitDiffError.changed
            }
            let prepared = try GitTrashEntry(root: root, path: file.path, expected: entry)
            try Task.checkCancellation()
            try prepared.moveToTrash(using: trash)
        case .restore:
            guard let oid = expected.head else { throw GitDiffError.changed }
            let paths = live.restorePaths
            // Never turn a file action into a recursive restore after a file/directory type change.
            let tree = try await run(["ls-tree", "-z", oid, "--"] + paths, root).standardOutput
            guard !tree.split(separator: 0).contains(where: { $0.starts(with: "040000 ".utf8) || $0.starts(with: "160000 ".utf8) })
            else { throw GitDiffError.unsafePath }
            guard try await review(file, in: snapshot) == expected else { throw GitDiffError.changed }
            try Task.checkCancellation()
            if file.status == .renamed, let oldPath = file.oldPath,
               file.path.caseInsensitiveCompare(oldPath) == .orderedSame {
                // Remove the renamed alias before restoring HEAD case so restore does not delete the same inode.
                _ = try await run(["restore", "--source=" + oid, "--staged", "--worktree", "--", file.path], root)
                _ = try await run(["restore", "--source=" + oid, "--staged", "--worktree", "--", oldPath], root)
            } else {
                _ = try await run(["restore", "--source=" + oid, "--staged", "--worktree", "--"] + paths, root)
            }
        }
    }

    private func parentPaths(of paths: Set<String>) -> Set<String> {
        var parents = Set<String>()
        for path in paths {
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty && parents.insert(parent).inserted {
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return parents
    }

    private func discardAction(_ file: DiffFileChange, paths: Set<String>, parents: Set<String>, root: URL, project: String, head: String?) -> DiffFileChange.Discard? {
        let targets = file.restorePaths
        if file.status == .renamed, let old = file.oldPath, paths.contains(old) { return nil }
        guard file.readOnlyContent == nil, !file.recreatedAfterDeletion else { return nil }
        for target in targets {
            guard !parents.contains(target), let url = try? GitDiffPaths.url(target, inside: root),
                  GitDiffPaths.contains(url, in: URL(fileURLWithPath: project)) else { return nil }
            var statInfo = stat()
            let existsOnDisk = lstat(url.path, &statInfo) == 0
            // On case-insensitive APFS, a case-only rename points both names at the same inode.
            let isCaseAliasOfRenamedFile = file.status == .renamed
                && target == file.oldPath
                && existsOnDisk
                && file.path.caseInsensitiveCompare(target) == .orderedSame
                && {
                    var destinationStat = stat()
                    guard let destinationURL = try? GitDiffPaths.url(file.path, inside: root),
                          lstat(destinationURL.path, &destinationStat) == 0 else { return false }
                    return destinationStat.st_dev == statInfo.st_dev && destinationStat.st_ino == statInfo.st_ino
                }()
            // Never restore a staged deletion or rename source over an on-disk ignored file missing from the diff.
            if (file.status == .deleted || (file.status == .renamed && target == file.oldPath)) && existsOnDisk && !isCaseAliasOfRenamedFile {
                return nil
            }
            if file.status == .untracked, (try? GitEntryIdentity.read(at: url))?.isRegular != true { return nil }
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue { return nil }
        }
        return file.status == .untracked ? .trash : (head == nil ? nil : .restore)
    }

    private func worktree(at project: String) async throws -> URL? {
        let result = try await execute(["rev-parse", "--show-toplevel"], URL(fileURLWithPath: project))
        if result.terminationStatus != 0 {
            let error = String(decoding: result.standardError, as: UTF8.self)
            if error.contains("not a git repository") || error.contains("must be run in a work tree") { return nil }
            throw GitDiffError.command(error)
        }
        var path = result.standardOutput
        if path.last == 10 { path.removeLast() }
        guard let raw = String(data: path, encoding: .utf8), raw.hasPrefix("/") else { throw GitDiffError.invalidOutput }
        return URL(fileURLWithPath: raw, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
    }

    private func currentHead(_ root: URL) async throws -> String? {
        let result = try await execute(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], root)
        if result.terminationStatus == 1 { return nil }
        try check(result)
        return String(decoding: result.standardOutput, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private func changes(_ root: URL) async throws -> [DiffFileChange] {
        try GitDiffIndex.changes(await run(GitDiffIndex.statusArguments + ["--"], root).standardOutput)
    }

    private func run(_ arguments: [String], _ root: URL, limit: Int? = nil) async throws -> ProcessUtils.CaptureResult {
        let result = try await execute(arguments, root, limit: limit)
        try check(result)
        return result
    }

    private func check(_ result: ProcessUtils.CaptureResult) throws {
        if result.terminationStatus != 0 { throw GitDiffError.command(String(decoding: result.standardError, as: UTF8.self)) }
    }

    private func execute(_ arguments: [String], _ root: URL, limit: Int? = nil) async throws -> ProcessUtils.CaptureResult {
        let process = GitCommand.process(arguments, in: root)
        return try await ProcessUtils.runAndCapture(process, outputLimit: limit)
    }
}
