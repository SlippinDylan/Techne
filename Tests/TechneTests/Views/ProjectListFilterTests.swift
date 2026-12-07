import Foundation
import Testing
@testable import Techne

struct ProjectListFilterTests {
    @Test
    func sidebarMatchesNameBranchAndPathAcrossBothGroups() {
        for type in ProjectType.allCases {
            let project = Project(name: "Frontend", path: "/workspace/site", type: type, currentBranch: "feature/one")
            for query in ["FRONT", "feature", " site ", "  "] {
                #expect(WorkspaceDestination.matches(project, query: query))
            }
            #expect(!WorkspaceDestination.matches(project, query: "backend"))
        }
    }

    @Test
    func groupNavigationPrefersAnActiveProjectWithinThatGroup() {
        let first = Project(name: "One", path: "/one", type: .devServer)
        var second = Project(name: "Two", path: "/two", type: .devServer)
        let mini = Project(name: "Mini", path: "/mini", type: .miniApp)
        let server = DevServer(pid: 123, processName: "node", port: 3000, projectPath: second.path,
                               projectName: second.name, serverType: .vite, commandLine: "node")
        let projects = [first, second, mini]
        #expect(WorkspaceDestination.preferred(in: .devServer, projects: projects, servers: [:]) == .project(first.id, .devServer))
        #expect(WorkspaceDestination.preferred(in: .devServer, projects: projects, servers: [second.id: server]) == .project(second.id, .devServer))
        #expect(WorkspaceDestination.preferred(in: .miniApp, projects: projects, servers: [second.id: server]) == .project(mini.id, .miniApp))
        second.isRunning = true
        #expect(WorkspaceDestination.preferred(in: .devServer, projects: [first, second], servers: [:]) == .project(second.id, .devServer))
        #expect(WorkspaceDestination.preferred(in: .miniApp, projects: [first], servers: [:]) == .page(.miniApp))
    }
}
