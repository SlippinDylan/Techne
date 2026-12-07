//
//  ProjectOperationsManager.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation

/// 项目操作管理器
/// 提供所有项目类型共享的操作逻辑
@MainActor
class ProjectOperationsManager {
    // MARK: - Status Refresh

    /// 刷新所有项目的工作目录状态和当前分支
    nonisolated func refreshWorkingDirectoryStatus(projects: [Project]) async -> [Project] {
        await withTaskGroup(of: (Int, Int, String?).self) { group in
            var updatedProjects = projects

            for (index, project) in projects.enumerated() {
                let projectPath = project.path
                group.addTask {
                    let status = GitService.shared.getWorkingDirectoryStatus(at: projectPath)
                    let currentBranch = GitService.shared.getCurrentBranch(at: projectPath)
                    return (index, status.fileCount, currentBranch)
                }
            }

            for await (index, fileCount, currentBranch) in group {
                updatedProjects[index].uncommittedFileCount = fileCount
                if let branch = currentBranch {
                    updatedProjects[index].currentBranch = branch
                }
            }

            return updatedProjects
        }
    }

    // MARK: - Git Operations

    /// 放弃工作目录更改
    func discardChanges(
        at path: String,
        projectName: String,
        category: String
    ) async -> Result<Void, ProjectServiceError> {
        // 使用全局辅助函数，彻底解决隔离冲突
        AppLogInfo(AppLocalizedFormat("log.git.discarding_changes", projectName), category: category)

        let result = await GitService.shared.discardChanges(at: path)

        switch result {
        case .success:
            AppLogSuccess(AppLocalizedFormat("log.git.discarded_changes", projectName), category: category)
        case .failure(let error):
            AppLogError(AppLocalizedFormat("log.git.discard_changes_failed", projectName, error.localizedDescription), category: category)
        }

        return result
    }

    /// 切换分支 (异步化修复版)
    func switchBranch(
        at path: String,
        to branch: String,
        projectName: String,
        category: String,
        cleanCommand: String,
        isCurrent: () -> Bool,
        stopProcess: () async -> Result<Bool, ProjectServiceError>,
        startProcess: () async -> Result<Void, ProjectServiceError>,
        autoStart: Bool,
        onBranchChanged: () -> Result<Void, ProjectServiceError>,
        onStatusUpdate: (Int) -> Void
    ) async -> Result<Void, ProjectServiceError> {
        AppLogInfo(AppLocalizedFormat("log.git.switching_branch", projectName, branch), category: category)
        let git = GitService.shared
        var needsRecoveryStart = false
        do {
            // Resolve at action time: the worktree may have changed since the picker opened.
            guard let repository = try await git.repositoryInfo(at: path) else {
                throw ProjectServiceError.invalidConfiguration(AppLocalized("此项目不在 Git 仓库中"))
            }
            let root = repository.worktreeRoot
            let count = try await Task.detached { try git.workingDirectoryFileCount(at: root) }.value
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            onStatusUpdate(count)
            guard count == 0 else {
                throw ProjectServiceError.gitOperationFailed(operation: AppLocalized("operation.git.switch_branch"),
                                                            reason: AppLocalizedFormat("error.git.uncommitted_files", Int64(count)))
            }
            if let occupiedPath = try await git.worktreeUsingBranch(branch, excluding: root) {
                throw ProjectServiceError.gitOperationFailed(
                    operation: AppLocalizedFormat("operation.git.switch_to_branch", branch),
                    reason: AppLocalizedFormat("error.git.branch_checked_out_elsewhere", branch, occupiedPath)
                )
            }
            let cleanup = try await git.branchCleanup(at: path, repositoryRoot: root, branch: branch, command: cleanCommand)
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            let wasRunning = try await stopProcess().get()
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            needsRecoveryStart = wasRunning
            try await cleanup.before?.run(at: path)
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            let switchResult = await Task.detached { git.switchBranch(at: root, to: branch, expectedCommit: cleanup.target) }.value
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            if case .failure(let switchError) = switchResult {
                // A failing post-checkout hook leaves HEAD switched on disk; sync state and avoid restarting on it.
                if git.getCurrentBranch(at: root) == branch {
                    needsRecoveryStart = false
                    _ = onBranchChanged()
                }
                throw switchError
            }
            try onBranchChanged().get()
            try await cleanup.after?.run(at: path)
            guard isCurrent() else { return .failure(.pathNotFound(path)) }
            needsRecoveryStart = false
            if wasRunning && autoStart { try await startProcess().get() }
            AppLogSuccess(AppLocalizedFormat("log.git.branch_switch_completed", projectName, branch), category: category)
            return .success(())
        } catch {
            if needsRecoveryStart, isCurrent(), case .failure(let recovery) = await startProcess() {
                return .failure(.gitOperationFailed(operation: AppLocalized("operation.git.switch_branch"),
                    reason: AppLocalizedFormat("error.git.restart_after_failure", error.localizedDescription, recovery.localizedDescription)))
            }
            AppLogError(AppLocalizedFormat("log.git.switch_failed", projectName, error.localizedDescription), category: category)
            return .failure(error as? ProjectServiceError ?? .gitOperationFailed(operation: AppLocalized("operation.git.switch_branch"),
                                                                                reason: error.localizedDescription))
        }
    }
}
