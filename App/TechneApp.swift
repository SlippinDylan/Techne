//
//  TechneApp.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/13.
//

import SwiftUI

@main
struct TechneApp: App {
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

    var body: some Scene {
        // 主窗口
        Window("Techne", id: "main") {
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
            .frame(minWidth: 1080, minHeight: 720)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            MainWindowNavigationCommands()
            TechneAppCommands()
            ProjectDetailCommands()
        }
    }
}

struct TechneAppCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 Techne") {
                MainWindowNavigationCoordinator.shared.showMainWindow(
                    selecting: .settings,
                    settingsPane: .about
                )
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button("设置…") {
                MainWindowNavigationCoordinator.shared.showMainWindow(
                    selecting: .settings,
                    settingsPane: .general
                )
            }
        }

        CommandGroup(after: .windowArrangement) {
            Divider()

            Button("操作日志") {
                MainWindowNavigationCoordinator.shared.showMainWindow(selecting: .logs)
            }
        }

        CommandGroup(replacing: .appTermination) {
            Button("关闭 Techne 窗口") {
                MainWindowNavigationCoordinator.shared.closeMainWindow()
            }
            .keyboardShortcut("q", modifiers: .command)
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
