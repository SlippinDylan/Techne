//
//  ContentView.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/13.
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    let commandConfigService: CommandConfigService
    let projectService: ProjectService
    let updateController: ApplicationUpdateController
    let browserLaunchService: BrowserLaunchService
    @Environment(MainWindowNavigationCoordinator.self) private var mainWindowNavigation

    private enum SidebarGroup { case primary, utility }
    @FocusState private var sidebarFocus: SidebarGroup?
    @State private var selectedItem: SidebarItem? = .devEnvironment
    @Environment(ChromeDetectionService.self) private var chromeDetectionService
    @Environment(DevServerDetectionService.self) private var devServerDetectionService
    @State private var browserDetectionService = BrowserDetectionService()
    @State private var adbDeployViewModel = ADBDeployViewModel()
    @AppStorage("expandedTerminalProjectIDs") private var storedExpandedIDs = ""
    private var expandedTerminalProjectIDs: Binding<Set<UUID>> {
        Binding(get: {
            Set(storedExpandedIDs.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        }, set: { ids in
            storedExpandedIDs = ids.map(\.uuidString).sorted().joined(separator: ",")
        })
    }
    @State private var sheet: ProjectSheet?
    @State private var projectError: String?
    @State private var weChatInstalled: Bool?
    @State private var relatedServers: [UUID: DevServer] = [:]

    private struct ShellProjectKey: Equatable {
        let id: UUID
        let path: String
        let pid: Int32?
    }

    private var shellProjectKeys: [ShellProjectKey] {
        projectService.projects.compactMap {
            $0.type == .devServer && $0.runtimeKind == .shell ? ShellProjectKey(id: $0.id, path: $0.path, pid: $0.runningProcessPID) : nil
        }
    }

    private func updateRelatedServers() {
        relatedServers = DevServerProjectMatcher.relatedServers(devServerDetectionService.servers, projects: projectService.projects)
    }

    private enum ProjectSheet: Identifiable, Hashable {
        case add(ProjectType)
        case browser(BrowserLaunchMode)
        var id: Self { self }
    }

    // LogService 是单例，直接引用
    private var logService: LogService { LogService.shared }

    var body: some View {
        let running = projectService.projects.filter { $0.isRunning || relatedServers[$0.id] != nil }
        return NavigationSplitView {
            // 侧边栏
            sidebarList(.primary, items: SidebarItem.primaryItems, running: running)
                .onKeyPress(.downArrow) {
                    guard selectedItem == SidebarItem.primaryItems.last else { return .ignored }
                    selectedItem = SidebarItem.utilityItems.first
                    sidebarFocus = .utility
                    return .handled
                }
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    sidebarList(.utility, items: SidebarItem.utilityItems, running: running)
                        .frame(height: 80)
                        .onKeyPress(.upArrow) {
                            guard selectedItem == SidebarItem.utilityItems.first else { return .ignored }
                            selectedItem = SidebarItem.primaryItems.last
                            sidebarFocus = .primary
                            return .handled
                        }
                }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
        } detail: {
            // 详情区域
            ZStack {
                projectList(.devServer, page: .devEnvironment)
                projectList(.miniApp, page: .miniApp)
                switch selectedItem ?? .devEnvironment {
                case .devEnvironment, .miniApp: EmptyView()
                case .adbDeploy: ADBDeployView(viewModel: adbDeployViewModel)
                case .settings:
                    SettingsContentView(projectService: projectService, commandConfigService: commandConfigService,
                                        updateController: updateController)
                case .logs: LogView()
                }
            }
            .environment(projectService)
            .environment(logService)
            .environment(browserDetectionService)
            .navigationTitle((selectedItem ?? .devEnvironment).title)
            .navigationSubtitle((selectedItem ?? .devEnvironment).subtitle)
            .sheet(item: $sheet) { target in
                switch target {
                case .add(let type):
                    AddProjectSheet(projectType: type) { projectService.addProject(path: $0, type: type) }
                case .browser(let target):
                    BrowserLaunchSheet(target: target, service: browserLaunchService)
                        .environment(browserDetectionService)
                }
            }
            .alert("错误", isPresented: Binding(get: { projectError != nil }, set: { if !$0 { projectError = nil } })) {
                Button("确定", role: .cancel) {}
            } message: { Text(projectError ?? "") }
            .toolbar {
                let item = selectedItem ?? .devEnvironment
                ProjectListToolbar(item: item, isLoading: projectService.isLoading,
                                   refresh: { refreshCurrentSidebarItem(item) }, openBrowser: { sheet = .browser(.manual) },
                                   addProject: { sheet = .add(item == .devEnvironment ? .devServer : .miniApp) })
            }
        }
        .navigationSplitViewStyle(.prominentDetail)
        .frame(minWidth: 1080, minHeight: 720)
        .onChange(of: selectedItem) { oldValue, newValue in
            if newValue == nil {
                selectedItem = oldValue ?? .devEnvironment
            }
        }
        .onChange(of: shellProjectKeys, initial: true) { updateRelatedServers() }
        .onChange(of: projectService.projects.map(\.path)) { updateRelatedServers() }
        .onChange(of: devServerDetectionService.servers) { updateRelatedServers() }
        .task(id: selectedItem) {
            if selectedItem == .miniApp { weChatInstalled = WeChatDevToolsService().isInstalled }
        }
        .onChange(of: projectService.projects.map(\.id)) { _, ids in
            if projectService.loadOrMigrationError == nil { expandedTerminalProjectIDs.wrappedValue.formIntersection(ids) }
        }
        .onAppear {
            applyPendingSidebarSelection()
        }
        .onChange(of: mainWindowNavigation.selectionRevision) { _, _ in
            applyPendingSidebarSelection()
        }
    }

    // MARK: - Helper Views & Methods

    private func projectList(_ type: ProjectType, page: SidebarItem) -> some View {
        let active = (selectedItem ?? .devEnvironment) == page
        return ProjectListView(projectType: type, relatedServers: relatedServers, weChatInstalled: weChatInstalled,
                               expandedTerminalProjectIDs: expandedTerminalProjectIDs, onAdd: { sheet = .add(type) },
                               onBrowser: { sheet = .browser($0) }, onError: { projectError = $0 })
            .opacity(active ? 1 : 0)
            .disabled(!active)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
    }

    private func sidebarList(_ group: SidebarGroup, items: [SidebarItem], running: [Project]) -> some View {
        List(items, selection: Binding(
            get: { selectedItem.flatMap { items.contains($0) ? $0 : nil } },
            set: { if let item = $0 { selectedItem = item } }
        )) { item in
            let count = switch item {
            case .devEnvironment: running.filter { $0.type == .devServer }.count
            case .miniApp: running.filter { $0.type == .miniApp }.count
            default: 0
            }
            Label(item.title, systemImage: item.icon)
                .badge(count)
                .padding(.vertical, 4)
                .tag(item)
                .accessibilityAddTraits(item == selectedItem ? .isSelected : [])
        }
        .listStyle(.sidebar)
        .focused($sidebarFocus, equals: group)
    }

    private func applyPendingSidebarSelection() {
        guard let item = mainWindowNavigation.consumePendingSidebarItem() else {
            return
        }
        selectedItem = item
    }

    private func refreshCurrentSidebarItem(_ item: SidebarItem) {
        projectService.refreshAll()
        if item == .miniApp { weChatInstalled = WeChatDevToolsService().isInstalled }

        if item == .devEnvironment {
            devServerDetectionService.refresh()
            chromeDetectionService.refresh()
            browserDetectionService.refresh()
        }
    }
}
