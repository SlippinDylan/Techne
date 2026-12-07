import Foundation

nonisolated enum GitCommand {
    static func process(_ arguments: [String], in directory: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = directory
        process.arguments = ["--no-optional-locks", "--literal-pathspecs"] + arguments
        var environment = ProcessInfo.processInfo.environment
        // The selected project, not the environment Techne was launched from, owns this index.
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                    "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE"] {
            environment.removeValue(forKey: key)
        }
        environment["LC_ALL"] = "C"
        process.environment = environment
        return process
    }
}
