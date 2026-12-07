import Foundation

nonisolated enum DiffViewMode: String, CaseIterable { case sideBySide, unified }
nonisolated enum DiffFileStatus: String {
    case modified = "M", added = "A", deleted = "D", renamed = "R", copied = "C", untracked = "?", conflicted = "U"
}

nonisolated struct DiffInlineSegment: Equatable, Sendable {
    let text: String
    let isEmphasized: Bool
}

nonisolated struct DiffLine: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case context, addition, deletion }
    let id: Int
    let kind: Kind
    let oldLineNumber: Int?
    let newLineNumber: Int?
    let text: String
    var segments: [DiffInlineSegment] = []
    var noFinalNewline = false
}

nonisolated struct DiffSideBySideRow: Identifiable, Equatable, Sendable {
    let id: Int
    let left: DiffLine?
    let right: DiffLine?
}

nonisolated struct DiffHunk: Identifiable, Equatable, Sendable {
    enum Comparison: Sendable { case workingTree, staged, unstaged }
    let id: Int
    let header: String
    let comparison: Comparison
    let lines: [DiffLine]
    let rows: [DiffSideBySideRow]
}

nonisolated enum DiffFileContent: Equatable, Sendable {
    case text([DiffHunk])
    case binary
    case oversized(byteCount: Int?, lineCount: Int?)
    case empty
    case unsupportedFile
    case submodule(pointerChanged: Bool, dirty: Bool)
}

// The list needs status and counts even when a file's patch has never been opened.
nonisolated struct DiffFileChange: Identifiable, Equatable, Sendable {
    enum Discard: Sendable { case restore, trash }
    var id: String { path }
    let path: String
    let oldPath: String?
    let status: DiffFileStatus
    let hasStagedChanges: Bool
    var hasUnstagedChanges: Bool
    var addedCount = 0
    var deletedCount = 0
    var discard: Discard?
    var recreatedAfterDeletion = false
    var readOnlyContent: DiffFileContent?
    var binary = false
    var countsAvailable = true

    var restorePaths: [String] {
        if status == .renamed, let oldPath { return [oldPath, path] }
        return [path]
    }
}

nonisolated struct DiffFile: Identifiable, Equatable, Sendable {
    let change: DiffFileChange
    let content: DiffFileContent
    let review: GitDiffReview?
    var id: String { change.id }
    var path: String { change.path }
    var oldPath: String? { change.oldPath }
    var status: DiffFileStatus { change.status }
    var addedCount: Int { change.addedCount }
    var deletedCount: Int { change.deletedCount }
    var hasStagedChanges: Bool { change.hasStagedChanges }
    var hasUnstagedChanges: Bool { change.hasUnstagedChanges }
}

nonisolated struct GitDiffSnapshot: Sendable {
    let root: URL
    let head: String?
    let files: [DiffFileChange]
}

nonisolated enum GitDiffError: LocalizedError {
    case invalidOutput, unsafePath, changed, unsupportedFile
    case command(String)

    var errorDescription: String? {
        switch self {
        case .invalidOutput: AppLocalized("diff.invalid_output")
        case .unsafePath: AppLocalized("diff.unsafe_path")
        case .changed: AppLocalized("diff.changed")
        case .unsupportedFile: AppLocalized("diff.unsupported_file")
        case .command(let message): message
        }
    }
}
