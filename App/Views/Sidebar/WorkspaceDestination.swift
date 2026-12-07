import Foundation

enum WorkspaceDestination: Hashable, RawRepresentable {
    case project(UUID, ProjectType)
    case page(SidebarItem)

    init?(rawValue: String) {
        if let page = SidebarItem(rawValue: rawValue) {
            self = .page(page)
            return
        }
        let parts = rawValue.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let type = ProjectType(rawValue: String(parts[0])),
              let id = UUID(uuidString: String(parts[1])) else { return nil }
        self = .project(id, type)
    }

    var rawValue: String {
        switch self {
        case let .project(id, type): "\(type.rawValue)/\(id.uuidString)"
        case let .page(page): page.rawValue
        }
    }

    var projectType: ProjectType? {
        switch self {
        case let .project(_, type): type
        case .page(.devEnvironment): .devServer
        case .page(.miniApp): .miniApp
        default: nil
        }
    }

    static func preferred(in type: ProjectType, projects: [Project], servers: [UUID: DevServer]) -> Self {
        let group = projects.filter { $0.type == type }
        if let project = group.first(where: { $0.isRunning || servers[$0.id] != nil }) ?? group.first {
            return .project(project.id, type)
        }
        return .page(type == .devServer ? .devEnvironment : .miniApp)
    }

    static func matches(_ project: Project, query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [project.name, project.currentBranch, project.path].contains {
            $0.localizedCaseInsensitiveContains(term)
        }
    }
}

extension ProjectType {
    var groupTitle: String { AppLocalized(self == .devServer ? "开发服务" : "微信小程序") }
}
