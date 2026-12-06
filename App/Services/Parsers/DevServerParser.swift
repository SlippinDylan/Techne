//
//  DevServerParser.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation

/// 开发服务器解析器
/// 负责解析 lsof 输出并提取服务器信息
final class DevServerParser: Sendable {
    private let devProcesses: [String]

    /// 初始化解析器
    /// - Parameter devProcesses: 开发进程关键词列表，默认从 AppConfig 读取
    nonisolated init(devProcesses: [String] = AppConfig.DevServer.devProcesses) {
        self.devProcesses = devProcesses
    }

    // MARK: - Public Methods

    /// 解析 lsof 输出
    nonisolated func parseDevServers(from output: String) async -> [DevServer] {
        let lines = output.components(separatedBy: "\n")
        var servers: [DevServer] = []

        for line in lines {
            // 只匹配开发相关的进程
            guard isDevProcess(line) else { continue }

            if let server = await parseServerLine(line) {
                servers.append(server)
            }
        }

        return servers
    }

    // MARK: - Private Methods

    /// 检查是否是开发进程
    private nonisolated func isDevProcess(_ line: String) -> Bool {
        return devProcesses.contains { line.contains($0) }
    }

    /// 解析单行服务器信息
    private nonisolated func parseServerLine(_ line: String) async -> DevServer? {
        // 格式: COMMAND  PID  USER  FD  TYPE  DEVICE  SIZE/OFF  NODE  NAME
        // 例如: node    1234 user  28u IPv4  0x123...  0t0  TCP *:5173 (LISTEN)

        // 使用正则表达式解析，避免空格分割问题
        let pattern = #"^(\S+)\s+(\d+)\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: line, options: [], range: NSRange(line.startIndex..., in: line)),
              match.numberOfRanges >= 4 else {
            return nil
        }

        // 提取进程名
        guard let processNameRange = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let processName = String(line[processNameRange])

        // 提取 PID
        guard let pidRange = Range(match.range(at: 2), in: line),
              let pid = Int32(String(line[pidRange])) else {
            return nil
        }

        // 提取端口信息（NAME 字段）
        guard let portStringRange = Range(match.range(at: 3), in: line) else {
            return nil
        }
        let portString = String(line[portStringRange])

        guard let port = extractPort(from: portString) else {
            return nil
        }

        // 获取详细信息
        let commandLine = await output(of: SystemProcessInspector.makeCommandLineTask(pid: pid))
        let cwd = await output(of: SystemProcessInspector.makeCurrentWorkingDirectoryTask(pid: pid))
        let projectPath = SystemProcessInspector.parseCurrentWorkingDirectories(from: cwd)[pid] ?? ""
        let projectName = extractProjectName(from: projectPath)
        let serverType = detectServerType(from: commandLine)

        return DevServer(
            id: pid,
            processName: processName,
            port: port,
            projectPath: projectPath,
            projectName: projectName,
            serverType: serverType,
            commandLine: commandLine
        )
    }

    /// 提取端口号
    private nonisolated func extractPort(from portString: String) -> Int? {
        // 格式: *:5173 (LISTEN) 或 127.0.0.1:5173 (LISTEN) 或 TCP *:5173 (LISTEN)
        let components = portString.components(separatedBy: ":")
        guard let lastComponent = components.last else {
            return nil
        }

        // 提取数字部分，去掉 " (LISTEN)" 等后缀
        let portString = lastComponent.trimmingCharacters(in: .whitespaces)
        let digits = portString.components(separatedBy: .whitespaces).first ?? portString
        return Int(digits)
    }

    private nonisolated func output(of task: Process?) async -> String {
        // Process metadata may disappear between the listener snapshot and inspection.
        guard let task, let result = try? await ProcessUtils.runAndCapture(task),
              result.terminationStatus == 0 else { return "" }
        return String(decoding: result.standardOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 提取项目名称
    private nonisolated func extractProjectName(from projectPath: String) -> String {
        guard !projectPath.isEmpty else {
            return "Unknown Project"
        }

        let url = URL(fileURLWithPath: projectPath)
        return url.lastPathComponent
    }

    /// 检测服务器类型
    private nonisolated func detectServerType(from commandLine: String) -> DevServer.ServerType {
        let typeKeywords: [(String, DevServer.ServerType)] = [
            ("vite", .vite),
            ("next", .nextjs),
            ("webpack", .webpack),
            ("react-scripts", .react),
            ("vue-cli-service", .vue),
            ("@vue/cli", .vue),
            ("nuxt", .nuxt)
        ]

        for (keyword, type) in typeKeywords {
            if commandLine.contains(keyword) {
                return type
            }
        }

        return .unknown
    }
}
