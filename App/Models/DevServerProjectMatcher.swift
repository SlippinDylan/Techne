import Foundation

enum DevServerProjectMatcher {
    nonisolated static func normalize(_ path: String) -> String {
        ProjectPath.canonical(path)
    }

    nonisolated static func belongs(serverPath: String, toProjectPath projectPath: String) -> Bool {
        let normalizedServerPath = normalize(serverPath)
        let normalizedProjectPath = normalize(projectPath)

        if normalizedServerPath == normalizedProjectPath {
            return true
        }

        let projectPrefix = normalizedProjectPath == "/" ? "/" : normalizedProjectPath + "/"
        return normalizedServerPath.hasPrefix(projectPrefix)
    }

    nonisolated static func bestMatchingProjectPath(
        for server: DevServer,
        managedProjectPaths: [String]
    ) -> String? {
        bestMatchingProjectPath(
            forServerPath: server.projectPath,
            managedProjectPaths: managedProjectPaths
        )
    }

    nonisolated static func bestMatchingProjectPath(
        forServerPath serverPath: String,
        managedProjectPaths: [String]
    ) -> String? {
        managedProjectPaths
            .map(normalize)
            .filter { belongs(serverPath: serverPath, toProjectPath: $0) }
            .max(by: { $0.count < $1.count })
    }

    static func relatedServers(_ servers: [DevServer], projects: [Project]) -> [UUID: DevServer] {
        guard !servers.isEmpty else { return [:] }
        let shellProjects = projects.filter { $0.type == .devServer && $0.runtimeKind == .shell }
        let paths = projects.map(\.path)
        let byPath = Dictionary(grouping: servers) { bestMatchingProjectPath(for: $0, managedProjectPaths: paths) }
        var result: [UUID: DevServer] = [:]
        for project in shellProjects {
            guard let matches = byPath[normalize(project.path)] else { continue }
            result[project.id] = matches.first { $0.pid == project.runningProcessPID } ?? matches.first
        }
        return result
    }

    static func matchingServers(_ servers: [DevServer], for project: Project, allProjects: [Project]) -> [DevServer] {
        guard !servers.isEmpty, project.type == .devServer, project.runtimeKind == .shell else { return [] }
        let paths = allProjects.map(\.path)
        let projectPath = normalize(project.path)
        return servers
            .filter { bestMatchingProjectPath(for: $0, managedProjectPaths: paths) == projectPath }
            .sorted {
                let lhsPrimary = $0.pid == project.runningProcessPID
                let rhsPrimary = $1.pid == project.runningProcessPID
                if lhsPrimary != rhsPrimary { return lhsPrimary }
                return $0.port < $1.port
            }
    }

}
