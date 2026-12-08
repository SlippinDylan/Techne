import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable {
    case general
    case about

    var title: String {
        switch self {
        case .general: AppLocalized("通用")
        case .about: AppLocalized("关于")
        }
    }
}

struct SettingsContentView: View {
    @Environment(LaunchSettings.self) private var launchSettings
    @Environment(MainWindowNavigationCoordinator.self) private var mainWindowNavigation
    let projectService: ProjectService
    let commandConfigService: CommandConfigService
    let updateController: ApplicationUpdateController

    @State private var exportingBackup = false
    @State private var importingBackup = false
    @State private var backupDocument = BackupService.makeDocument(projects: [], commandConfigs: [])
    @State private var backupAlert: BackupAlertContext?
    @State private var selectedApplicationLanguage = ApplicationLanguage.selected()
    @State private var showingLanguageRelaunchConfirmation = false
    @State private var selectedPane: SettingsPane = .general

    var body: some View {
        TabView(selection: $selectedPane) {
            generalSettingsPane
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }
                .tag(SettingsPane.general)

            AboutView(updateController: updateController)
                .tabItem {
                    Label("关于", systemImage: "info.circle")
                }
                .tag(SettingsPane.about)
        }
        .labelStyle(.titleAndIcon)
        .presentedWindowToolbarStyle(.expanded)
        .contentShape(Rectangle())
        .frame(width: 500, height: 460)
        .fileExporter(
            isPresented: $exportingBackup,
            document: backupDocument,
            contentType: .json,
            defaultFilename: BackupService.defaultFilename
        ) { result in
            if case .failure(let error) = result {
                backupAlert = .init(title: AppLocalized("备份导出失败"), message: error.localizedDescription)
            }
        }
        .fileImporter(
            isPresented: $importingBackup,
            allowedContentTypes: TechneBackupDocument.readableContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }

                do {
                    try BackupService.mergeImport(
                        from: url,
                        projectService: projectService
                    )
                } catch {
                    backupAlert = .init(title: AppLocalized("备份导入失败"), message: error.localizedDescription)
                }
            case .failure(let error):
                backupAlert = .init(title: AppLocalized("备份导入失败"), message: error.localizedDescription)
            }
        }
        .alert(item: $backupAlert) { context in
            Alert(
                title: Text(context.title),
                message: Text(context.message),
                dismissButton: .default(Text("知道了"))
            )
        }
        .alert("语言更改将在重新启动后生效", isPresented: $showingLanguageRelaunchConfirmation) {
            Button("稍后", role: .cancel) {}
            Button("重新启动") {
                Task { await ApplicationRelaunchController.shared.requestRelaunch() }
            }
        } message: {
            Text("Techne 将在重新启动后使用所选语言。")
        }
        .onAppear {
            selectedPane = mainWindowNavigation.consumePendingSettingsPane() ?? .general
        }
        .onChange(of: mainWindowNavigation.selectionRevision) { _, _ in
            applyPendingSettingsPane()
        }
        .onChange(of: selectedApplicationLanguage) { _, language in
            showingLanguageRelaunchConfirmation = ApplicationLanguage.select(language)
        }
    }

    private var generalSettingsPane: some View {
        @Bindable var settings = launchSettings

        return Form {
            Section("通用") {
                Toggle("开机自动启动", isOn: $settings.isLaunchAtLoginEnabled)

                Picker("应用语言", selection: $selectedApplicationLanguage) {
                    ForEach(ApplicationLanguage.allCases, id: \.self) { language in
                        Text(language.displayName).tag(language)
                    }
                }
            }

            Section {
                LabeledContent("数据与备份") {
                    HStack(spacing: 8) {
                        Button("导出备份") {
                            backupDocument = BackupService.makeDocument(
                                projects: projectService.projects,
                                commandConfigs: commandConfigService.configs
                            )
                            exportingBackup = true
                        }

                        Button("导入备份") {
                            importingBackup = true
                        }

                        Button("打开数据目录") {
                            BackupService.revealAppSupportDirectory()
                        }
                    }
                }
            } header: {
                Text("数据与备份")
            } footer: {
                Text("应用状态数据存放在 ~/Library/Application Support/studio.slippindylan.Techne/ 目录下。")
            }

            LoggingSettingsSection()
        }
        .formStyle(.grouped)
    }

    private func applyPendingSettingsPane() {
        guard let pane = mainWindowNavigation.consumePendingSettingsPane() else {
            return
        }
        selectedPane = pane
    }
}

private struct BackupAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
