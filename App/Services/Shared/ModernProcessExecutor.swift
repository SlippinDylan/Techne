//
//  ModernProcessExecutor.swift
//  Techne
//
//  Created by SlippinDylan on 2026/03/10.
//

import Foundation
import os

/// 现代化的进程执行器 (Swift 6 并发安全)
/// 解决了线程阻塞、僵尸进程残留以及高频输出导致的 UI 队列积压问题
final actor ModernProcessExecutor: Sendable {
    
    /// 执行 Shell 命令并提供合并后的流式输出
    /// - Parameters:
    ///   - command: 待执行的脚本
    ///   - directory: 工作目录
    ///   - onOutput: 合并后的输出回调 (100ms 窗口)
    /// - Returns: (进程退出码, 最后冲刷的残留输出)
    @discardableResult
    static func execute(
        command: String,
        in directory: URL,
        group suppliedGroup: ManagedShellGroup? = nil,
        onStart: (@Sendable (Int32) -> Void)? = nil,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> (exitCode: Int32, finalOutput: String) {
        let group = suppliedGroup ?? ManagedShellGroup(projectPath: directory.path, managedProjectPaths: { [] })
        let process = group.process
        let gate = Pipe()
        let shell = ShellExecutionEnvironment.shellURL()
        // Run the user's shell only after verifying ownership of its process group.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"IFS= read -r ready && exec "$@""#, "techne", shell.path]
            + ShellExecutionEnvironment.arguments(for: (shell.lastPathComponent == "fish" ? "status job-control none" : "set +m") + "\n" + command)
        process.currentDirectoryURL = directory
        process.standardInput = gate
        let batcher = StreamBatcher(onOutput: onOutput, queue: DispatchQueue(label: "com.techne.io-batcher"))
        do {
            let code = try await ProcessUtils.runStreaming(process, terminateOnError: false, onStart: { child in
                do { try group.register(child.processIdentifier) }
                catch {
                    // EOF releases the waiting shell without running the project command.
                    try gate.fileHandleForWriting.close()
                    throw error
                }
                try gate.fileHandleForWriting.write(contentsOf: Data("\n".utf8))
                try gate.fileHandleForWriting.close()
                onStart?(child.processIdentifier)
            }, onOutput: batcher.process, onError: batcher.process)
            // A child can redirect both streams and outlive the shell.
            while try group.isAlive() { try await Task.sleep(for: .milliseconds(100)) }
            return (code, batcher.flush())
        } catch {
            // Cleanup must run even when the calling task is already cancelled.
            try await Task { try await group.stop() }.value
            throw error
        }
    }
}

nonisolated final class ManagedShellGroup: Sendable {
    let process = Process()
    private let projectPath: String
    private let installDirectory: String?
    private let managedProjectPaths: @MainActor @Sendable () -> [String]

    init(projectPath: String, installDirectory: String? = nil,
         managedProjectPaths: @escaping @MainActor @Sendable () -> [String]) {
        self.projectPath = ProjectPath.canonical(projectPath)
        self.installDirectory = installDirectory.map(ProjectPath.canonical)
        self.managedProjectPaths = managedProjectPaths
    }

    private struct Identity: Equatable, Sendable {
        let pid: Int32
        let birthSeconds: UInt64
        let birthMicroseconds: UInt64
    }
    private let identity = OSAllocatedUnfairLock<Identity?>(initialState: nil)

    private func leaderIdentity(_ pid: Int32) throws -> Identity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
            return Identity(pid: pid, birthSeconds: info.pbi_start_tvsec, birthMicroseconds: info.pbi_start_tvusec)
        }
        if errno == ESRCH { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    func register(_ pid: Int32) throws {
        guard pid > 1, getpgid(pid) == pid, pid != getpgrp(), let leader = try leaderIdentity(pid) else {
            throw ProjectServiceError.processStartFailed(AppLocalized("error.process.group_not_isolated"))
        }
        identity.withLock { $0 = leader }
    }

    func isAlive() throws -> Bool {
        guard let leader = identity.withLock({ $0 }) else { return false }
        let pid = leader.pid
        if kill(-pid, 0) != 0 {
            if errno == ESRCH { return false }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // A group with a different leader birth time cannot be this execution.
        if !process.isRunning, let current = try leaderIdentity(pid), current != leader { return false }
        return true
    }

    private func memberPIDs(in groupID: Int32) throws -> [Int32] {
        var capacity = 16
        while true {
            var members = [Int32](repeating: 0, count: capacity)
            let count = members.withUnsafeMutableBytes {
                proc_listpgrppids(groupID, $0.baseAddress, Int32($0.count))
            }
            if count <= 0 {
                let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                guard try isAlive() else { return [] }
                throw error
            }
            let memberCount = Int(count)
            if memberCount < capacity { return Array(members.prefix(memberCount)) }
            capacity *= 2
        }
    }

    private func workingDirectory(of pid: Int32, in groupID: Int32) throws -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            if getpgid(pid) != groupID { return nil }
            throw error
        }
        let cwd = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
            String(bytes: $0.prefix(while: { $0 != 0 }), encoding: .utf8)
        }
        guard let cwd, !cwd.isEmpty else { throw POSIXError(.EIO) }
        return cwd
    }

    @MainActor
    private func signalOwnedMembers(in groupID: Int32, signal: Int32?) throws -> Bool {
        guard try isAlive() else { return false }
        let paths = managedProjectPaths() + [projectPath]
        var needsVerification = false
        for pid in try memberPIDs(in: groupID) {
            guard let cwd = try workingDirectory(of: pid, in: groupID) else { continue }
            var owner = DevServerProjectMatcher.bestMatchingProjectPath(forServerPath: cwd, managedProjectPaths: paths)
            // Install hooks may enter workspace packages, but a deeper registered project keeps its members.
            if let installDirectory,
               owner == installDirectory || ProjectPath.canonical(cwd) == installDirectory ||
               (owner == nil && DevServerProjectMatcher.belongs(serverPath: cwd, toProjectPath: installDirectory)) {
                owner = projectPath
            }
            if let owner, owner != projectPath { continue }
            needsVerification = true
            guard owner != nil, getpgid(pid) == groupID else { continue }
            // Signal individual PIDs so a newly joined child project never receives a group signal.
            if let signal, kill(pid, signal) != 0 && errno != ESRCH {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return needsVerification
    }

    @MainActor
    func stop() async throws {
        guard let pid = identity.withLock({ $0?.pid }) else { return }
        for (signal, attempts) in [(SIGINT, 6), (SIGTERM, 4), (SIGKILL, 10)] {
            if try !signalOwnedMembers(in: pid, signal: signal) { break }
            for _ in 0..<attempts {
                try await Task.sleep(for: .milliseconds(50))
                if try !signalOwnedMembers(in: pid, signal: nil) { break }
            }
        }
        guard try !signalOwnedMembers(in: pid, signal: nil) else {
            throw ProjectServiceError.processStopFailed(AppLocalizedFormat("error.process.group_force_stop_failed", pid))
        }
        identity.withLock { $0 = nil }
    }
}

/// 内部辅助类：实现输出流的 100ms 窗口批处理
private final class StreamBatcher: @unchecked Sendable {
    nonisolated(unsafe) private var pendingOutput = ""
    nonisolated(unsafe) private var workItem: DispatchWorkItem?
    private let onOutput: @Sendable (String) -> Void
    private let queue: DispatchQueue
    private let lock = NSLock()

    nonisolated init(onOutput: @escaping @Sendable (String) -> Void, queue: DispatchQueue) {
        self.onOutput = onOutput
        self.queue = queue
    }

    nonisolated func process(data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        
        lock.lock()
        pendingOutput += text
        
        workItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let output = self.pendingOutput
            self.pendingOutput = ""
            self.lock.unlock()
            
            if !output.isEmpty {
                self.onOutput(output)
            }
        }
        
        self.workItem = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.1, execute: item)
    }
    
    /// 依据要求：显式强制冲刷缓冲区，不等待 100ms 窗口
    nonisolated func flush() -> String {
        lock.lock()
        defer { lock.unlock() }
        
        workItem?.cancel()
        workItem = nil
        
        let result = pendingOutput
        pendingOutput = ""
        return result
    }
}
