//
//  RelayApp.swift
//  Relay
//
//  Created by SlippinDylan on 2025/12/13.
//

import SwiftUI

@main
struct RelayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    // 注入全局自启设置
    @State private var launchSettings = LaunchSettings.shared
    @State private var commandConfigService: CommandConfigService
    @State private var projectService: ProjectService
    @State private var mainWindowNavigationCoordinator = MainWindowNavigationCoordinator.shared
    @State private var updateController = ApplicationUpdateController()

    @State private var devServers: DevServerDetectionService
    @State private var browserInstances = ChromeDetectionService()
    private let browserLaunchService = BrowserLaunchService()

    init() {
        let commandConfigService = CommandConfigService()
        let projectService = ProjectService(commandConfigService: commandConfigService)
        _commandConfigService = State(wrappedValue: commandConfigService)
        _projectService = State(wrappedValue: projectService)
        _devServers = State(wrappedValue: DevServerDetectionService(onScan: projectService.reconcileDetectedDevServers))
        ApplicationQuitCoordinator.shared.register(projectService: projectService)
    }

    private static let mainWindowSize = CGSize(width: 1200, height: 760)

    var body: some Scene {
        // 主窗口
        Window("Relay", id: "main") {
            ContentView(
                commandConfigService: commandConfigService,
                projectService: projectService,
                updateController: updateController,
                browserLaunchService: browserLaunchService
            )
            .environment(devServers)
            .environment(browserInstances)
            .environment(launchSettings)
            .environment(mainWindowNavigationCoordinator)
            .frame(minWidth: Self.mainWindowSize.width, minHeight: Self.mainWindowSize.height)
        }
        .defaultSize(Self.mainWindowSize)
        .windowResizability(.contentMinSize)
        .commands {
            MainWindowNavigationCommands()
            RelayAppCommands(updateController: updateController)
            SidebarCommands()
            ProjectDetailCommands()
        }

        Settings {
            SettingsContentView(
                projectService: projectService,
                commandConfigService: commandConfigService,
                updateController: updateController
            )
            .environment(launchSettings)
            .environment(mainWindowNavigationCoordinator)
            .environment(LogService.shared)
        }
        .windowResizability(.contentSize)
    }
}

struct RelayAppCommands: Commands {
    let updateController: ApplicationUpdateController
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 Relay") {
                MainWindowNavigationCoordinator.shared.requestSettingsPane(.about)
                openSettings()
            }
        }

        CommandGroup(before: .systemServices) {
            Button("检查更新…") {
                updateController.checkForUpdates()
            }
            .disabled(!updateController.canCheckForUpdates)
        }

        CommandGroup(replacing: .appTermination) {
            Button("退出 Relay") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }

        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(replacing: .printItem) {}
        CommandGroup(replacing: .importExport) {}
        CommandGroup(replacing: .textFormatting) {}
        CommandGroup(replacing: .help) {}

        CommandGroup(before: .windowSize) {
            Button("关闭窗口") {
                NSApp.keyWindow?.performClose(nil)
            }
            .keyboardShortcut("w", modifiers: .command)
        }
    }
}

struct MainWindowNavigationCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = MainWindowNavigationCoordinator.shared.registerOpenMainWindowAction {
            openWindow(id: "main")
        }

        CommandGroup(before: .appInfo) { }
    }
}
