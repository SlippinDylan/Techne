import Foundation

struct ProjectRuntimeProcessMatch: Equatable, Sendable {
    let representativePID: Int32
    let processGroupIDs: [Int32]
}

enum ProjectRuntimeProcessMatcher {
    nonisolated private static let ignoredCommandTokens: Set<String> = [
        "&&", "||", ";", "run", "exec", "--"
    ]

    nonisolated static func matches(
        for project: Project,
        in snapshots: [ProjectProcessSnapshot],
        managedProjectPaths: [String]
    ) -> ProjectRuntimeProcessMatch? {
        let scoped = snapshots.filter { owns($0, projectPath: project.path, managedProjectPaths: managedProjectPaths) }
        return match(for: project, scopedSnapshots: scoped)
    }

    private nonisolated static func match(
        for project: Project, scopedSnapshots: [ProjectProcessSnapshot]
    ) -> ProjectRuntimeProcessMatch? {
        guard project.runtimeKind == .shell, !scopedSnapshots.isEmpty else { return nil }

        let signatureTokens = commandSignatureTokens(project.startCommand)
        guard signatureTokens.isEmpty == false else {
            return nil
        }

        let groupedSnapshots = Dictionary(grouping: scopedSnapshots) { snapshot in
            snapshot.processGroupID > 0 ? snapshot.processGroupID : snapshot.pid
        }
        let matchingGroups = groupedSnapshots.filter { _, group in
            group.contains { snapshot in
                commandLine(snapshot.commandLine, contains: signatureTokens)
            }
        }
        guard matchingGroups.isEmpty == false else {
            return nil
        }

        let processGroupIDs = matchingGroups.keys.sorted()
        guard let selectedGroupID = processGroupIDs.last,
              let selectedGroup = matchingGroups[selectedGroupID] else {
            return nil
        }
        let representativePID = selectedGroup.first(where: { $0.pid == selectedGroupID })?.pid
            ?? selectedGroup.filter { commandLine($0.commandLine, contains: signatureTokens) }.map(\.pid).min()
            ?? selectedGroup.map(\.pid).max()
        guard let representativePID else {
            return nil
        }

        return ProjectRuntimeProcessMatch(
            representativePID: representativePID,
            processGroupIDs: processGroupIDs
        )
    }

    nonisolated static func owns(
        _ snapshot: ProjectProcessSnapshot, projectPath: String, managedProjectPaths: [String]
    ) -> Bool {
        guard let cwd = snapshot.currentWorkingDirectory else { return false }
        let owner = DevServerProjectMatcher.bestMatchingProjectPath(
            forServerPath: cwd, managedProjectPaths: managedProjectPaths
        )
        return owner == DevServerProjectMatcher.normalize(projectPath)
    }

    nonisolated static func reconcile(
        projects: [Project],
        snapshots: [ProjectProcessSnapshot]
    ) -> [UUID: ProjectRuntimeProcessMatch] {
        let paths = projects.map(\.path)
        let byDirectory = Dictionary(grouping: snapshots, by: \.currentWorkingDirectory)
        var byOwner: [String: [ProjectProcessSnapshot]] = [:]
        for (directory, processes) in byDirectory {
            guard let directory, let owner = DevServerProjectMatcher.bestMatchingProjectPath(
                forServerPath: directory, managedProjectPaths: paths
            ) else { continue }
            byOwner[owner, default: []].append(contentsOf: processes)
        }
        return Dictionary(uniqueKeysWithValues: projects.compactMap { project in
            let scoped = byOwner[DevServerProjectMatcher.normalize(project.path)] ?? []
            return match(for: project, scopedSnapshots: scoped).map { (project.id, $0) }
        })
    }

    private nonisolated static func commandSignatureTokens(_ command: String) -> [String] {
        command
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .map(normalizeCommandToken)
            .filter { token in
                token.isEmpty == false
                    && token.hasPrefix("-") == false
                    && token.contains("=") == false
                    && ignoredCommandTokens.contains(token.lowercased()) == false
            }
    }

    private nonisolated static func commandLine(
        _ commandLine: String,
        contains signatureTokens: [String]
    ) -> Bool {
        let commandTokens = Set(commandLine.split(whereSeparator: { $0.isWhitespace }).map {
            normalizeCommandToken(String($0))
        })
        return signatureTokens.allSatisfy(commandTokens.contains)
    }

    private nonisolated static func normalizeCommandToken(_ token: String) -> String {
        let trimmedToken = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'(),;"))
        let basename = URL(fileURLWithPath: trimmedToken).lastPathComponent.lowercased()

        switch basename {
        case "npm-cli.js":
            return "npm"
        case "npx-cli.js":
            return "npx"
        case "pnpm.cjs", "pnpm.js":
            return "pnpm"
        case "yarn.js", "yarn.cjs":
            return "yarn"
        default:
            return basename
        }
    }
}
