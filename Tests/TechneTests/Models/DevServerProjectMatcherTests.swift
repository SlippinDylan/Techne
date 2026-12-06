import Foundation
import Testing
@testable import Techne

struct DevServerProjectMatcherTests {
    @Test
    func descendantServerPathMatchesAncestorManagedProject() {
        let projectPath = "/Users/test/Portlens"
        let server = makeServer(
            id: 26834,
            path: "/Users/test/Portlens/app",
            port: 3000
        )

        #expect(
            DevServerProjectMatcher.belongs(serverPath: server.projectPath, toProjectPath: projectPath)
        )
    }

    @Test
    func unrelatedSiblingPathDoesNotMatchManagedProject() {
        #expect(
            DevServerProjectMatcher.belongs(
                serverPath: "/Users/test/Portlens-docs/app",
                toProjectPath: "/Users/test/Portlens"
            ) == false
        )
    }

    @Test
    func bestMatchingProjectPrefersMostSpecificManagedAncestor() {
        let server = makeServer(
            id: 3001,
            path: "/Users/test/Portlens/app",
            port: 3001
        )

        let bestMatch = DevServerProjectMatcher.bestMatchingProjectPath(
            for: server,
            managedProjectPaths: [
                "/Users/test/Portlens",
                "/Users/test/Portlens/app"
            ]
        )

        #expect(bestMatch == "/Users/test/Portlens/app")
    }

    @Test
    func unmanagedServersExcludeNestedPathsOwnedByManagedProjects() {
        let managedPaths = [
            "/Users/test/blog",
            "/Users/test/Portlens"
        ]

        let servers = [
            makeServer(
                id: 13650,
                path: "/Users/test/Portlens/app",
                port: 3000
            ),
            makeServer(
                id: 22724,
                path: "/Users/test/elsewhere/demo",
                port: 3001
            )
        ]

        let unmanaged = servers.filter { server in
            DevServerProjectMatcher.bestMatchingProjectPath(
                for: server,
                managedProjectPaths: managedPaths
            ) == nil
        }

        #expect(unmanaged.map(\.pid) == [22724])
    }

    @Test
    func sharedPathMatchesOnlyTheShellRuntimeAndPrefersItsKnownPID() {
        let path = "/Users/test/workspace"
        var shell = Project(name: "Web", path: path, type: .devServer)
        shell.runningProcessPID = 3002
        let native = Project(name: "Mini", path: path, type: .miniApp, runtimeKind: .weChatNative)
        let nested = Project(name: "Nested", path: path + "/app", type: .devServer)
        let servers = [
            makeServer(id: 3001, path: path, port: 3001),
            makeServer(id: 3002, path: path, port: 3002),
            makeServer(id: 3003, path: nested.path, port: 3003)
        ]
        let related = DevServerProjectMatcher.relatedServers(servers, projects: [shell, native, nested])
        #expect(related[shell.id]?.pid == 3002)
        #expect(related[nested.id]?.pid == 3003)
        #expect(related[native.id] == nil)
    }

    @Test
    func shellMiniAppDoesNotClaimSameDirectoryDevServer() {
        let web = Project(name: "Web", path: "/repo", type: .devServer)
        let mini = Project(name: "Taro", path: web.path, type: .miniApp, runtimeKind: .shell)
        let server = makeServer(id: 11, path: web.path, port: 3000)
        let related = DevServerProjectMatcher.relatedServers([server], projects: [web, mini])
        #expect(related == [web.id: server])
    }

    @Test
    func nestedNativeProjectPreventsParentFromClaimingItsListener() {
        let web = Project(name: "Web", path: "/repo", type: .devServer)
        let mini = Project(name: "Mini", path: "/repo/mini", type: .miniApp, runtimeKind: .weChatNative)
        let server = makeServer(id: 12, path: "/repo/mini/src", port: 3000)
        #expect(DevServerProjectMatcher.relatedServers([server], projects: [web, mini]).isEmpty)
    }

    private func makeServer(id: Int32, path: String, port: Int) -> DevServer {
        DevServer(
            pid: id,
            processName: "node",
            port: port,
            projectPath: path,
            projectName: URL(fileURLWithPath: path).lastPathComponent,
            serverType: .nextjs,
            commandLine: "node ./scripts/workspace-next.mjs dev mock"
        )
    }
}
