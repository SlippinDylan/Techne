import AppKit
import Foundation

struct ProjectRuntimeSummary {
    let project: Project
    let server: DevServer?
    var matchingServers: [DevServer] = []

    var running: Bool { project.isRunning || server != nil || !matchingServers.isEmpty }
    var pid: Int32? { project.runningProcessPID ?? server?.pid ?? matchingServers.first?.pid }
    var showsPortAddress: Bool { project.type == .devServer }
    var showsPID: Bool { project.runtimeKind != .weChatNative }

    private var activeServers: [DevServer] {
        var result = matchingServers
        if let server, !result.contains(where: { $0.id == server.id }) {
            result.insert(server, at: 0)
        }
        return result
    }

    var allPIDs: [Int32] {
        var seen = Set<Int32>()
        var pids: [Int32] = []
        if let pid, seen.insert(pid).inserted { pids.append(pid) }
        for item in activeServers where seen.insert(item.pid).inserted {
            pids.append(item.pid)
        }
        return pids
    }

    var allPorts: [Int] {
        var seen = Set<Int>()
        var ports: [Int] = []
        for item in activeServers where seen.insert(item.port).inserted {
            ports.append(item.port)
        }
        return ports
    }

    var status: String {
        switch project.transitionState {
        case .idle: AppLocalized(running ? "运行中" : "已停止")
        case .installing: AppLocalized("安装中")
        case .starting: AppLocalized("启动中")
        case .stopping: AppLocalized("停止中")
        }
    }

    var address: String {
        let ports = allPorts
        guard !ports.isEmpty else { return AppLocalized("localhost: -") }
        return "localhost:\(ports.map(String.init).joined(separator: "/"))"
    }

    var pidCopyText: String? {
        let pids = allPIDs
        return pids.isEmpty ? nil : pids.map(String.init).joined(separator: "/")
    }

    var pidLabel: String {
        if let pidCopyText { return "PID: \(pidCopyText)" }
        return AppLocalized("PID: -")
    }

    var profile: String {
        if project.runtimeKind == .weChatNative { return AppLocalized("原生微信小程序") }
        let name = ProjectCommandDetails.profileName(for: project)
        let prefix = "自动识别 · "
        guard name.hasPrefix(prefix) else { return name }
        let profile = String(name.dropFirst(prefix.count))
        if let separator = profile.range(of: " + ") {
            let framework = String(profile[..<separator.lowerBound])
            return AppLocalized(framework) + String(profile[separator.lowerBound...])
        }
        return profile
    }

    var workingTree: String {
        project.uncommittedFileCount == 0 ? AppLocalized("工作区干净")
            : AppLocalizedFormat("%lld 处变更", Int64(project.uncommittedFileCount))
    }
}

@discardableResult
func copyProjectText(_ text: String) -> Bool {
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setString(text, forType: .string)
}

@MainActor
func openProjectTerminal(at path: String, onError: @escaping (String) -> Void) {
    guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
        onError(AppLocalized("project.terminal_unavailable"))
        return
    }
    Task {
        do {
            _ = try await NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: true)],
                                                  withApplicationAt: terminal, configuration: .init())
        } catch {
            onError(error.localizedDescription)
        }
    }
}
