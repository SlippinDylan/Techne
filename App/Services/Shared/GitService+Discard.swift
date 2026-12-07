import Foundation

nonisolated struct ProjectDiscardableChanges {
    let tracked: Bool
    let untracked: Bool

    var isEmpty: Bool { !tracked && !untracked }

    init(porcelain: Data) {
        var tracked = false
        var untracked = false
        // With -z and rename detection disabled each record is XY, a space, and one raw path.
        for entry in porcelain.split(separator: 0) {
            let xy = String(decoding: entry.prefix(2), as: UTF8.self)
            switch xy {
            case "??":
                // With --untracked-files=all a directory entry denotes an embedded repository.
                if entry.last != UInt8(ascii: "/") { untracked = true }
            case "DD", "AU", "UD", "UA", "DU", "AA", "UU":
                continue
            default:
                if xy.last != " " { tracked = true }
            }
        }
        self.tracked = tracked
        self.untracked = untracked
    }
}

extension GitService {
    nonisolated func discardableChanges(at path: String) async throws(ProjectServiceError) -> ProjectDiscardableChanges {
        let status = try await worktreeCommand(
            ["--no-optional-locks", "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all",
             "--ignore-submodules=all", "--", "."], at: path, operation: AppLocalized("工作目录")
        )
        return ProjectDiscardableChanges(porcelain: status)
    }

    nonisolated func discardChanges(at path: String) async -> Result<Void, ProjectServiceError> {
        do {
            let changes = try await discardableChanges(at: path)
            if changes.tracked {
                _ = try await worktreeCommand(["restore", "--worktree", "--ignore-unmerged", "--", "."], at: path,
                                              operation: AppLocalized("operation.git.restore_changes"))
            }
            if changes.untracked {
                _ = try await worktreeCommand(["clean", "-fd", "--", "."], at: path,
                                              operation: AppLocalized("operation.git.clean_untracked_files"))
            }
            return .success(())
        } catch { return .failure(error) }
    }

    private nonisolated func worktreeCommand(_ arguments: [String], at path: String,
                                             operation: String) async throws(ProjectServiceError) -> Data {
        let task = Process()
        task.currentDirectoryURL = URL(fileURLWithPath: path)
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = arguments
        let result: ProcessUtils.CaptureResult
        do { result = try await ProcessUtils.runAndCapture(task) }
        catch { throw .gitOperationFailed(operation: operation, reason: error.localizedDescription) }
        guard result.terminationStatus == 0 else {
            throw .gitOperationFailed(operation: operation, reason: String(decoding: result.standardError, as: UTF8.self))
        }
        return result.standardOutput
    }
}
