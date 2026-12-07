import Foundation

actor BackgroundWorker {
    static let shared = BackgroundWorker()

    private func gitOutput(_ arguments: [String], at path: String) async -> Data? {
        let task = GitCommand.process(arguments, in: URL(fileURLWithPath: path))
        guard let result = try? await ProcessUtils.runAndCapture(task), result.terminationStatus == 0 else { return nil }
        return result.standardOutput
    }

    private func gitText(_ arguments: [String], at path: String) async -> String? {
        await gitOutput(arguments, at: path).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) }
    }

    func getProjectStatus(path: String, pid: Int32?) async -> (branch: String?, fileCount: Int, isRunning: Bool) {
        let running = pid.map { kill($0, 0) == 0 } ?? false
        guard await gitText(["rev-parse", "--is-inside-work-tree"], at: path) == "true" else { return (nil, 0, running) }
        let branch = await gitText(["branch", "--show-current"], at: path)
        guard let status = await gitOutput(GitDiffIndex.statusArguments + ["--"], at: path) else { return (branch, 0, running) }
        do {
            return (branch, try GitDiffIndex.changes(status).count, running)
        } catch {
            await LogService.shared.error(error.localizedDescription, category: "Git")
            return (branch, 0, running)
        }
    }
}
