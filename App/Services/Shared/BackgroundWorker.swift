import Foundation

actor BackgroundWorker {
    static let shared = BackgroundWorker()

    private func gitOutput(_ arguments: [String], at path: String) async -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.currentDirectoryURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        guard let result = try? await ProcessUtils.runAndCapture(task), result.terminationStatus == 0 else { return nil }
        return String(decoding: result.standardOutput, as: UTF8.self)
    }

    func getProjectStatus(path: String, pid: Int32?) async -> (branch: String?, fileCount: Int, isRunning: Bool) {
        let running = pid.map { kill($0, 0) == 0 } ?? false
        guard await gitOutput(["rev-parse", "--is-inside-work-tree"], at: path)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            return (nil, 0, running)
        }
        let branch = await gitOutput(["branch", "--show-current"], at: path)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = await gitOutput(["--no-optional-locks", "status", "--porcelain=v1"], at: path)
        return (branch, status?.split(separator: "\n").count ?? 0, running)
    }
}
