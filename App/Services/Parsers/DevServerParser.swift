import Foundation

nonisolated struct DevServerParser: Sendable {
    typealias Metadata = (commands: [Int32: String], directories: [Int32: String])
    private let devProcesses: [String]
    private let metadata: @Sendable ([Int32]) async -> Metadata
    private static let listener = try! NSRegularExpression(
        pattern: #"^(\S+)\s+(\d+)\s+(?:\S+\s+){6}\S+:(\d+)\s+\(LISTEN\)\s*$"#
    )

    init(devProcesses: [String] = AppConfig.DevServer.devProcesses,
         metadata: @escaping @Sendable ([Int32]) async -> Metadata = Self.loadMetadata) {
        self.devProcesses = devProcesses
        self.metadata = metadata
    }

    func parseDevServers(from output: String) async -> [DevServer] {
        var seen = Set<DevServer.ID>()
        var listeners: [(DevServer.ID, String)] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let text = String(line)
            guard devProcesses.contains(where: text.contains),
                  let match = Self.listener.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            let fields = text as NSString
            guard let pid = Int32(fields.substring(with: match.range(at: 2))),
                  let port = Int(fields.substring(with: match.range(at: 3))) else { continue }
            let id = DevServer.ID(pid: pid, port: port)
            if seen.insert(id).inserted {
                listeners.append((id, fields.substring(with: match.range(at: 1))))
            }
        }
        guard !listeners.isEmpty else { return [] }
        let info = await metadata(Set(listeners.map { $0.0.pid }).sorted())
        return listeners.map { endpoint, name in
            let command = info.commands[endpoint.pid] ?? ""
            let path = info.directories[endpoint.pid] ?? ""
            return DevServer(pid: endpoint.pid, processName: name, port: endpoint.port, projectPath: path,
                             projectName: extractProjectName(from: path), serverType: detectServerType(from: command),
                             commandLine: command)
        }
    }

    private static func loadMetadata(_ pids: [Int32]) async -> Metadata {
        let list = pids.map(String.init).joined(separator: ",")
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-p", list, "-ww", "-o", "pid=,command="]
        let cwd = SystemProcessInspector.makeCurrentWorkingDirectoryTask()
        cwd?.arguments = ["-a", "-p", list, "-d", "cwd", "-Fn"]
        async let commandOutput = output(of: ps)
        async let cwdOutput = output(of: cwd)
        var commands: [Int32: String] = [:]
        for line in await commandOutput.split(whereSeparator: \.isNewline) {
            let fields = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            if fields.count == 2, let pid = Int32(fields[0]) { commands[pid] = String(fields[1]) }
        }
        return (commands, SystemProcessInspector.parseCurrentWorkingDirectories(from: await cwdOutput))
    }

    private static func output(of task: Process?) async -> String {
        // A PID can exit during a batch. Keep metadata returned for the remaining listeners.
        guard let task, let result = try? await ProcessUtils.runAndCapture(task) else { return "" }
        return String(decoding: result.standardOutput, as: UTF8.self)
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
