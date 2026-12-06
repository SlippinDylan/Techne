import Foundation

nonisolated enum ProjectPackageManager: String, Sendable {
    case pnpm
    case npm
    case yarn
    case bun

    static func fromLockfile(_ contains: (String) -> Bool) -> ProjectPackageManager? {
        let knownFiles: [(String, ProjectPackageManager)] = [
            ("pnpm-lock.yaml", .pnpm),
            ("package-lock.json", .npm),
            ("yarn.lock", .yarn),
            ("bun.lock", .bun),
            ("bun.lockb", .bun)
        ]

        return knownFiles.first { contains($0.0) }?.1
    }

    var installCommand: String {
        switch self {
        case .pnpm:
            return "pnpm install"
        case .npm:
            return "npm install"
        case .yarn:
            return "yarn install"
        case .bun:
            return "bun install"
        }
    }

    func runCommand(_ scriptName: String) -> String {
        switch self {
        case .pnpm:
            return "pnpm \(scriptName)"
        case .npm:
            return "npm run \(scriptName)"
        case .yarn:
            return "yarn \(scriptName)"
        case .bun:
            return "bun run \(scriptName)"
        }
    }
}

nonisolated struct PackageManifest: Decodable, Sendable {
    let packageManager: String?
    let scripts: [String: String]?
    let dependencies: [String: String]?
    let devDependencies: [String: String]?

    var scriptValues: [String] {
        Array((scripts ?? [:]).values)
    }

    var nonemptyScriptNames: [String] {
        (scripts ?? [:]).compactMap { name, command in
            command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name
        }
    }

    func hasDependency(named packageName: String) -> Bool {
        dependencies?[packageName] != nil || devDependencies?[packageName] != nil
    }
}
