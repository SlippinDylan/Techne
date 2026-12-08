import Testing
@testable import Techne

struct ProjectRuntimeSummaryTests {
    @Test
    func builtInDefaultModeLocalizesWhileCustomModeNamesRemainVerbatim() {
        let builtin = ProjectStartupMode(id: "dev", displayName: "默认", startCommand: "npm run dev", source: .autoDetected)
        let custom = ProjectStartupMode(id: "custom", displayName: "默认", startCommand: "npm run custom", source: .commandConfig)
        #expect(builtin.displayTitle == AppLocalized("startup_mode.default"))
        #expect(custom.displayTitle == custom.displayName)
    }

    @Test
    func detectedServerProvidesRuntimeEvenBeforeProcessReconciliation() {
        let project = Project(name: "Site", path: "/site", type: .devServer)
        let server = DevServer(pid: 34, processName: "node", port: 5173, projectPath: project.path,
                               projectName: project.name, serverType: .vite, commandLine: "vite")
        let runtime = ProjectRuntimeSummary(project: project, server: server)
        #expect(runtime.running)
        #expect(runtime.pid == 34)
        #expect(runtime.address == "localhost:5173")
        let stopped = ProjectRuntimeSummary(project: project, server: nil)
        #expect(!stopped.running)
        #expect(stopped.pid == nil)
    }

    @Test
    func portAndPIDVisibilityMatchesProjectTypeAndRuntimeKind() {
        let devServer = ProjectRuntimeSummary(
            project: Project(name: "Site", path: "/site", type: .devServer),
            server: nil
        )
        #expect(devServer.showsPortAddress)
        #expect(devServer.showsPID)

        let compiledMiniApp = ProjectRuntimeSummary(
            project: Project(name: "Taro", path: "/taro", type: .miniApp, runtimeKind: .shell),
            server: nil
        )
        #expect(!compiledMiniApp.showsPortAddress)
        #expect(compiledMiniApp.showsPID)

        let nativeMiniApp = ProjectRuntimeSummary(
            project: Project(name: "WeChat", path: "/wx", type: .miniApp, runtimeKind: .weChatNative),
            server: nil
        )
        #expect(!nativeMiniApp.showsPortAddress)
        #expect(!nativeMiniApp.showsPID)
    }
}
