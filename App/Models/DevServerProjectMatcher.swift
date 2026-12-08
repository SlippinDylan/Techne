import Foundation

enum DevServerProjectMatcher {
    nonisolated static func normalize(_ path: String) -> String {
        ProjectPath.canonical(path)
    }

    nonisolated static func belongs(serverPath: String, toProjectPath projectPath: String) -> Bool {
        belongs(normalizedServerPath: normalize(serverPath), toNormalizedProjectPath: normalize(projectPath))
    }

    private nonisolated static func belongs(
        normalizedServerPath: String,
        toNormalizedProjectPath normalizedProjectPath: String
    ) -> Bool {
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
        bestMatchingProjectPath(
            forServerPath: serverPath,
            normalizedManagedProjectPaths: managedProjectPaths.map(normalize)
        )
    }

    nonisolated static func bestMatchingProjectPath(
        forServerPath serverPath: String,
        normalizedManagedProjectPaths: [String]
    ) -> String? {
        let normalizedServerPath = normalize(serverPath)
        return normalizedManagedProjectPaths
            .filter { belongs(normalizedServerPath: normalizedServerPath, toNormalizedProjectPath: $0) }
            .max(by: { $0.count < $1.count })
    }

    static func relatedServers(_ servers: [DevServer], projects: [Project]) -> [UUID: DevServer] {
        matchingServersByProject(servers, projects: projects).compactMapValues(\.first)
    }

    static func matchingServersByProject(_ servers: [DevServer], projects: [Project]) -> [UUID: [DevServer]] {
        guard !servers.isEmpty else { return [:] }
        let shellProjects = projects.filter { $0.type == .devServer && $0.runtimeKind == .shell }
        let normalizedPaths = projects.map { normalize($0.path) }
        let byPath = Dictionary(grouping: servers) {
            bestMatchingProjectPath(forServerPath: $0.projectPath, normalizedManagedProjectPaths: normalizedPaths)
        }
        var result: [UUID: [DevServer]] = [:]
        for project in shellProjects {
            guard let matches = byPath[normalize(project.path)] else { continue }
            result[project.id] = matches.sorted {
                let lhsPrimary = $0.pid == project.runningProcessPID
                let rhsPrimary = $1.pid == project.runningProcessPID
                if lhsPrimary != rhsPrimary { return lhsPrimary }
                return $0.port < $1.port
            }
        }
        return result
    }

    static func matchingServers(_ servers: [DevServer], for project: Project, allProjects: [Project]) -> [DevServer] {
        guard !servers.isEmpty, project.type == .devServer, project.runtimeKind == .shell else { return [] }
        let normalizedPaths = allProjects.map { normalize($0.path) }
        let projectPath = normalize(project.path)
        return servers
            .filter { bestMatchingProjectPath(forServerPath: $0.projectPath, normalizedManagedProjectPaths: normalizedPaths) == projectPath }
            .sorted {
                let lhsPrimary = $0.pid == project.runningProcessPID
                let rhsPrimary = $1.pid == project.runningProcessPID
                if lhsPrimary != rhsPrimary { return lhsPrimary }
                return $0.port < $1.port
            }
    }

}
