//
//  AddProjectSheet.swift
//  Techne
//
//  统一的添加项目弹窗
//

import SwiftUI
import UniformTypeIdentifiers

struct AddProjectSheet: View {
    private enum Layout {
        static let sheetWidth: CGFloat = 700
    }

    private struct AnalysisRequest: Equatable {
        let path: String
        let type: ProjectType
    }

    @State private var projectType: ProjectType
    let onAdd: (String, ProjectType) -> Result<Project, ProjectServiceError>

    @Environment(\.dismiss) private var dismiss

    @State private var projectPath = ""
    @State private var showingFilePicker = false
    @State private var addErrorMessage: String?

    @State private var projectAnalysis: Result<ProjectCommandSnapshot, ProjectAnalysisError>?

    init(projectType: ProjectType, onAdd: @escaping (String, ProjectType) -> Result<Project, ProjectServiceError>) {
        _projectType = State(initialValue: projectType)
        self.onAdd = onAdd
    }

    var body: some View {
        AppSheetContainer(
            title: AppLocalized(projectType == .devServer ? "添加开发项目" : "添加小程序项目"),
            primaryTitle: AppLocalized("添加"), primaryAction: add,
            primaryDisabled: projectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ) {
            Picker("项目类型", selection: $projectType) {
                ForEach(ProjectType.allCases, id: \.self) { type in Text(type.groupTitle).tag(type) }
            }
            .pickerStyle(.segmented)
            projectPathField
            ScrollView { autoDetectionSection }.frame(maxHeight: 330)
        }
        .frame(width: Layout.sheetWidth)
        .task(id: AnalysisRequest(path: projectPath, type: projectType)) {
            projectAnalysis = nil
            let path = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let analysis = await Self.analyze(type: projectType, path: path)
            if !Task.isCancelled { projectAnalysis = analysis }
        }
        .fileImporter(
            isPresented: $showingFilePicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            do { if let url = try result.get().first { projectPath = url.path } }
            catch let error as CocoaError where error.code == .userCancelled { return }
            catch { addErrorMessage = error.localizedDescription }
        }
        .alert(
            "无法添加项目",
            isPresented: Binding(
                get: { addErrorMessage != nil },
                set: { if $0 == false { addErrorMessage = nil } }
            )
        ) {
            Button("确定", role: .cancel) { }
        } message: {
            Text(addErrorMessage ?? "")
        }
    }

    @concurrent private static func analyze(type: ProjectType, path: String) async -> Result<ProjectCommandSnapshot, ProjectAnalysisError> {
        ProjectCommandSnapshotResolver.analyzedSnapshot(for: type, path: ProjectPath.canonical(path))
    }

    private var projectPathField: some View {
        VStack(alignment: .leading) {
            Text("项目路径")
            InteractivePathField(leadingSystemImage: "folder", editablePath: $projectPath,
                                 placeholder: AppLocalized("请输入项目路径"), browse: { showingFilePicker = true },
                                 onFile: { result in
                do {
                    let url = try result.get()
                    guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                        addErrorMessage = AppLocalized("project.choose_folder")
                        return
                    }
                    projectPath = url.path
                } catch { addErrorMessage = error.localizedDescription }
            }) { EmptyView() }
        }
    }

    private var autoDetectionSection: some View {
        VStack(alignment: .leading, spacing: AppConfig.UI.mediumSpacing) {
            Text("添加后会根据项目类型、lockfile 和 package.json scripts 自动生成完整的项目命令快照。")
                .font(.system(size: AppConfig.UI.smallFontSize))
                .foregroundStyle(.secondary)

            if let analysis = projectAnalysis {
                Divider()
                    .padding(.vertical, AppConfig.UI.smallSpacing)
                switch analysis {
                case .success(let snapshot):
                    snapshotRows(snapshot)
                case .failure(let error):
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: AppConfig.UI.smallFontSize))
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppConfig.UI.largePadding)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius))
    }

    private func snapshotRows(_ snapshot: ProjectCommandSnapshot) -> some View {
        VStack(alignment: .leading, spacing: AppConfig.UI.smallSpacing) {
            Text(snapshot.commandProfileName)
                .font(.system(size: AppConfig.UI.mediumFontSize, weight: .semibold))

            if snapshot.runtimeKind == .weChatNative {
                Text("使用微信开发者工具管理打开、关闭和文件监听，无需配置 Shell 命令。")
                    .font(.system(size: AppConfig.UI.smallFontSize))
                    .foregroundStyle(.secondary)
            } else {
                previewRow(AppLocalized("启动"), snapshot.startCommand)
                if !snapshot.startupModes.isEmpty {
                    Divider()
                        .padding(.vertical, AppConfig.UI.smallSpacing)
                    Text("可选启动模式")
                        .font(.system(size: AppConfig.UI.smallFontSize, weight: .medium))
                    ForEach(snapshot.startupModes) { mode in
                        previewRow(mode.displayTitle, mode.startCommand)
                    }
                }
                previewRow(AppLocalized("安装依赖"), snapshot.installCommand)
                previewRow(AppLocalized("构建"), snapshot.buildCommand)
                previewRow(AppLocalized("清理"), snapshot.cleanCommand)
                previewRow(AppLocalized("停止"), snapshot.stopCommand)
            }
            previewRow(AppLocalized("丢弃更改"), snapshot.discardChangesCommand)
        }
    }

    private func previewRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: AppConfig.UI.smallFontSize))
                .foregroundStyle(.secondary)

            Text(value)
                .font(.system(size: AppConfig.UI.smallFontSize, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        switch onAdd(projectPath, projectType) {
        case .success: dismiss()
        case .failure(let error): addErrorMessage = error.localizedDescription
        }
    }

}

#Preview {
    AddProjectSheet(
        projectType: .devServer,
        onAdd: { _, _ in .failure(.invalidConfiguration("预览不会添加项目")) }
    )
}
