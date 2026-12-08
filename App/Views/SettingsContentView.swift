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
    @Namespace private var paneSelectorNamespace

    var body: some View {
        selectedPaneContent
            .toolbar {
                ToolbarItem(placement: .principal) {
                    paneSelector
                }
                .sharedBackgroundVisibility(.hidden)
            }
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

    @ViewBuilder
    private var selectedPaneContent: some View {
        switch selectedPane {
        case .general:
            generalSettingsPane
        case .about:
            AboutView(updateController: updateController)
        }
    }

    private var generalSettingsPane: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionHeader("通用", systemImage: "cpu")

                    GroupBox {
                        HStack {
                            Label("开机自动启动", systemImage: "power.circle")
                                .font(.headline)
                            Spacer()
                            @Bindable var settings = launchSettings
                            Toggle("", isOn: $settings.isLaunchAtLoginEnabled)
                                .toggleStyle(.switch)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        Divider()
                            .padding(.horizontal, 16)

                        HStack {
                            Label("应用语言", systemImage: "globe")
                                .font(.headline)
                            Spacer()
                            Picker("应用语言", selection: $selectedApplicationLanguage) {
                                ForEach(ApplicationLanguage.allCases, id: \.self) { language in
                                    Text(language.displayName).tag(language)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    settingsSectionHeader("数据与备份", systemImage: "externaldrive")

                    GroupBox {
                        HStack(alignment: .center, spacing: 16) {
                            Text("导出当前项目与命令配置，或从备份文件恢复本地数据。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            HStack(spacing: 10) {
                                Button("导出备份") {
                                    backupDocument = BackupService.makeDocument(
                                        projects: projectService.projects,
                                        commandConfigs: commandConfigService.configs
                                    )
                                    exportingBackup = true
                                }
                                .buttonStyle(.glass)
                                .buttonBorderShape(.capsule)

                                Button("导入备份") {
                                    importingBackup = true
                                }
                                .buttonStyle(.glass)
                                .buttonBorderShape(.capsule)

                                Button("打开数据目录") {
                                    BackupService.revealAppSupportDirectory()
                                }
                                .buttonStyle(.glass)
                                .buttonBorderShape(.capsule)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }

                Text("应用状态数据存放在 ~/Library/Application Support/studio.slippindylan.Techne/ 目录下。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                LoggingSettingsSection()
            }
            .padding(AppConfig.UI.extraLargePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var paneSelector: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(SettingsPane.allCases, id: \.self) { pane in
                    paneButton(for: pane)
                }
            }
            .padding(3)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .frame(maxWidth: 200)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func paneButton(for pane: SettingsPane) -> some View {
        let isSelected = selectedPane == pane

        return Button {
            withAnimation(.smooth(duration: 0.25)) {
                selectedPane = pane
            }
        } label: {
            Text(pane.title)
                .font(.callout.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, AppConfig.UI.smallPadding)
                .frame(minWidth: 80, minHeight: 32)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background {
            if isSelected {
                Color.clear
                    .glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())
                    .glassEffectID("settings-pane-selection", in: paneSelectorNamespace)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func applyPendingSettingsPane() {
        guard let pane = mainWindowNavigation.consumePendingSettingsPane() else {
            return
        }
        selectedPane = pane
    }

    private func settingsSectionHeader(_ title: String, systemImage: String) -> some View {
        Label(AppLocalized(title), systemImage: systemImage)
            .font(.headline)
    }
}

private struct BackupAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
