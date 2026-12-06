//
//  GitService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation
import SwiftGitX

/// Git 操作服务
/// 提供统一的 Git 操作接口，被 DevProjectService 和 MiniAppService 共享使用
final class GitService: Sendable {
    nonisolated static let shared = GitService()

    nonisolated private init() {}

    // MARK: - Public Methods

    /// 获取当前分支
    /// - Parameter path: 项目路径
    /// - Returns: 当前分支名称，失败返回 nil
    nonisolated func getCurrentBranch(at path: String) -> String? {
        do {
            let repository = try Repository.open(at: URL(fileURLWithPath: path))
            return try repository.branch.current.name
        } catch {
            return detachedHEADDescription(at: path)
        }
    }

    /// 获取本地分支列表
    /// - Parameter path: 项目路径
    /// - Returns: 分支名称数组
    nonisolated func getLocalBranches(at path: String) -> [String] {
        do {
            let repository = try Repository.open(at: URL(fileURLWithPath: path))
            return try repository.branch.list(.local).map(\.name)
        } catch {
            // 无法在 nonisolated 方法中调用 LogService，使用 print 记录错误
            print("⚠️ [GitService] 获取本地分支失败: \(error.localizedDescription)")
        }

        return []
    }

    /// 获取工作目录状态
    /// - Parameter path: 项目路径
    /// - Returns: (文件数量, 是否有更改)
    nonisolated func getWorkingDirectoryStatus(at path: String) -> (fileCount: Int, hasChanges: Bool) {
        let count = (try? workingDirectoryFileCount(at: path)) ?? 0
        return (count, count > 0)
    }

    nonisolated func workingDirectoryFileCount(at path: String) throws -> Int {
        let repository = try Repository.open(at: URL(fileURLWithPath: path))
        return try repository.status().count
    }

    /// 放弃工作目录的所有更改
    /// - Parameter path: 项目路径
    /// - Returns: 操作结果
    nonisolated func discardChanges(at path: String) -> Result<Void, ProjectServiceError> {
        // 先恢复已跟踪文件的更改
        let restoreResult = executeGitCommand(
            at: path,
            arguments: ["restore", "."],
            operation: AppLocalized("operation.git.restore_changes")
        )

        // 清理未跟踪的文件
        let cleanResult = executeGitCommand(
            at: path,
            arguments: ["clean", "-fd"],
            operation: AppLocalized("operation.git.clean_untracked_files")
        )

        // 检查两个操作的结果
        switch (restoreResult, cleanResult) {
        case (.success, .success):
            return .success(())
        case (.failure(let error), _):
            // restore 失败，返回 restore 的错误
            return .failure(error)
        case (_, .failure(let error)):
            // restore 成功但 clean 失败，返回 clean 的错误
            return .failure(error)
        }
    }

    /// 切换分支
    /// - Parameters:
    ///   - path: 项目路径
    ///   - branch: 目标分支名称
    /// - Returns: 操作结果
    nonisolated func switchBranch(at path: String, to branch: String, expectedCommit: OID) -> Result<Void, ProjectServiceError> {
        do {
            let repository = try Repository.open(at: URL(fileURLWithPath: path))
            let targetBranch = try repository.branch.get(named: branch, type: .local)
            guard targetBranch.target.id == expectedCommit else {
                return .failure(.invalidConfiguration(AppLocalized("error.git.branch_changed")))
            }
            try repository.switch(to: targetBranch)
            return .success(())
        } catch {
            return .failure(.gitOperationFailed(operation: AppLocalizedFormat("operation.git.switch_to_branch", branch), reason: error.localizedDescription))
        }
    }

    enum CacheCleanup {
        case removeCaches([String])
        case tool(URL, [String])

        nonisolated func run(at path: String) async throws {
            let task = Process()
            task.currentDirectoryURL = URL(fileURLWithPath: path)
            let executable: URL
            switch self {
            case .removeCaches(let targets):
                try Self.validateTargets(targets, at: path)
                executable = URL(fileURLWithPath: "/bin/rm")
                task.arguments = ["-rf"] + targets
            case .tool(let url, let arguments):
                executable = url
                task.arguments = arguments
            }
            task.executableURL = executable
            let result = try await ProcessUtils.runAndCapture(task)
            if result.terminationStatus != 0 {
                let output = String(decoding: result.standardError + result.standardOutput, as: UTF8.self)
                throw ProjectServiceError.gitOperationFailed(operation: AppLocalized("operation.git.clean_cache"),
                                                            reason: output.isEmpty ? AppLocalizedFormat("error.process.command_exit", executable.lastPathComponent, result.terminationStatus) : output)
            }
        }

        nonisolated static func validateTargets(_ targets: [String], at path: String) throws {
            let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            for target in targets {
                let parent = root.appendingPathComponent(target).deletingLastPathComponent().resolvingSymlinksInPath()
                guard DevServerProjectMatcher.belongs(serverPath: parent.path, toProjectPath: root.path) else {
                    throw ProjectServiceError.invalidConfiguration(AppLocalizedFormat("error.git.command_not_allowed", target))
                }
            }
        }
    }

    struct BranchCleanup {
        let target: OID
        let before: CacheCleanup?
        let after: CacheCleanup?
    }

    nonisolated func branchCleanup(at path: String, branch: String, command: String) async throws -> BranchCleanup {
        let repo = try Repository.open(at: URL(fileURLWithPath: path))
        let target = try repo.branch.get(named: branch, type: .local).target
        let words = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return BranchCleanup(target: target.id, before: nil, after: nil) }
        guard let commit = target as? Commit else { throw CocoaError(.fileReadCorruptFile) }
        var tree = try commit.tree
        let root = URL(fileURLWithPath: ProjectPath.canonical(try repo.workingDirectory.path)).pathComponents
        let directory = URL(fileURLWithPath: ProjectPath.canonical(path)).pathComponents
        var targetDirectories = [tree]
        for component in directory.dropFirst(root.count) {
            guard let entry = tree.entries.first(where: { $0.name == component && $0.type == .tree }) else {
                throw ProjectServiceError.pathNotFound(path)
            }
            tree = try repo.show(id: entry.id)
            targetDirectories.append(tree)
        }
        if isCleanCommandSafe(words) {
            let targets = Array(words.dropFirst(2))
            try CacheCleanup.validateTargets(targets, at: path)
            let plan = CacheCleanup.removeCaches(targets)
            for name in words.dropFirst(2) where name.contains("/") {
                let parent = String(name.prefix { $0 != "/" })
                if tree.entries.contains(where: { $0.name == parent && $0.mode == .symlink }) {
                    throw ProjectServiceError.invalidConfiguration(AppLocalizedFormat("error.git.command_not_allowed", command))
                }
            }
            return BranchCleanup(target: target.id, before: plan, after: plan)
        }
        try validateScriptCommand(words)
        let manifestURL = URL(fileURLWithPath: path).appendingPathComponent("package.json")
        let current: PackageManifest?
        do { current = try JSONDecoder().decode(PackageManifest.self, from: Data(contentsOf: manifestURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { current = nil }
        var incoming: PackageManifest?
        if let entry = tree.entries.first(where: { $0.name == "package.json" }) {
            guard entry.mode == .blob || entry.mode == .blobExecutable else { throw CocoaError(.fileReadCorruptFile) }
            let blob: Blob = try repo.show(id: entry.id)
            incoming = try JSONDecoder().decode(PackageManifest.self, from: blob.content)
        }
        var folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        var currentManager: ProjectPackageManager?
        var targetManager: ProjectPackageManager?
        for directoryTree in targetDirectories.reversed() {
            currentManager = currentManager ?? ProjectPackageManager.fromLockfile {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
            targetManager = targetManager ?? ProjectPackageManager.fromLockfile { name in
                directoryTree.entries.contains { $0.name == name }
            }
            folder.deleteLastPathComponent()
        }
        let before = try await scriptPlan(at: path, manifest: current, fallbackTool: currentManager?.rawValue ?? words[0])
        let after = try await scriptPlan(at: path, manifest: incoming, fallbackTool: targetManager?.rawValue ?? words[0])
        return BranchCleanup(target: target.id, before: before, after: after)
    }

    private nonisolated func validateScriptCommand(_ words: [String]) throws {
        let allowed = [["npm", "run", "clean"], ["pnpm", "clean"], ["pnpm", "run", "clean"],
                       ["yarn", "clean"], ["yarn", "run", "clean"], ["bun", "run", "clean"]]
        guard allowed.contains(words) else {
            throw ProjectServiceError.invalidConfiguration(AppLocalizedFormat("error.git.command_not_allowed", words.joined(separator: " ")))
        }
    }

    private nonisolated func scriptPlan(at path: String, manifest: PackageManifest?, fallbackTool: String) async throws -> CacheCleanup? {
        guard let manifest, manifest.nonemptyScriptNames.contains("clean") else { return nil }
        let contract = manifest.packageManager?.components(separatedBy: "@").first
        let tool = contract ?? fallbackTool
        guard let manager = ProjectPackageManager(rawValue: tool) else {
            throw ProjectServiceError.invalidConfiguration(AppLocalizedFormat("error.git.command_not_allowed", tool))
        }
        let shell = ShellExecutionEnvironment.shellURL()
        try await CacheCleanup.tool(shell, ShellExecutionEnvironment.arguments(for: "command -v " + manager.rawValue)).run(at: path)
        return CacheCleanup.tool(shell, ShellExecutionEnvironment.arguments(for: manager.runCommand("clean")))
    }

    private nonisolated func isCleanCommandSafe(_ words: [String]) -> Bool {
        let allowed = ["dist", "build", ".next", "node_modules/.cache", ".cache", "out", "target",
                       ".turbo", ".nuxt", ".output", "coverage", ".vite", ".parcel-cache"]
        return words.count > 2 && words[0] == "rm" && ["-rf", "-fr"].contains(words[1])
            && words.dropFirst(2).allSatisfy(allowed.contains)
    }

    // MARK: - Private Helper Methods

    /// 执行 Git 命令的通用方法
    nonisolated private func executeGitCommand(
        at path: String,
        arguments: [String],
        operation: String
    ) -> Result<Void, ProjectServiceError> {
        let task = Process()
        task.currentDirectoryURL = URL(fileURLWithPath: path)
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        task.standardOutput = outputPipe
        task.standardError = errorPipe

        do {
            let terminationStatus = try ProcessUtils.runAndWaitForTerminationSync(task, errorDomain: "GitService")

            if terminationStatus == 0 {
                return .success(())
            } else {
                // 读取错误输出
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let errorMessage = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? AppLocalized("error.unknown")

                // 不在这里记录日志，由调用方负责
                return .failure(.gitOperationFailed(operation: operation, reason: errorMessage))
            }
        } catch {
            // 不在这里记录日志，由调用方负责
            return .failure(.gitOperationFailed(operation: operation, reason: error.localizedDescription))
        }
    }

    nonisolated private func detachedHEADDescription(at path: String) -> String? {
        let headURL = URL(fileURLWithPath: path).appendingPathComponent(".git/HEAD")
        guard let headContent = try? String(contentsOf: headURL, encoding: .utf8) else {
            return nil
        }

        let trimmed = headContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        guard !trimmed.hasPrefix("ref: refs/heads/") else {
            return String(trimmed.dropFirst("ref: refs/heads/".count))
        }

        let shortSHA = String(trimmed.prefix(7))
        return shortSHA.isEmpty ? "(detached HEAD)" : shortSHA
    }

}
