import AppKit
import Foundation

struct ProjectRuntimeSummary {
    let project: Project
    let server: DevServer?

    var running: Bool { project.isRunning || server != nil }
    var pid: Int32? { project.runningProcessPID ?? server?.pid }

    var status: String {
        switch project.transitionState {
        case .idle: AppLocalized(running ? "运行中" : "已停止")
        case .installing: AppLocalized("安装中")
        case .starting: AppLocalized("启动中")
        case .stopping: AppLocalized("停止中")
        }
    }

    var address: String { server.map { "localhost:\($0.port)" } ?? AppLocalized("localhost: -") }
    var pidLabel: String { pid.map { AppLocalizedFormat("PID: %lld", Int64($0)) } ?? AppLocalized("PID: -") }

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
