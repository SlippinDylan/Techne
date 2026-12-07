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
        static let sheetWidth: CGFloat = 520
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
    @State private var pendingDrop = PendingPathDrop()
    @Namespace private var typeNamespace

    init(projectType: ProjectType, onAdd: @escaping (String, ProjectType) -> Result<Project, ProjectServiceError>) {
        _projectType = State(initialValue: projectType)
        self.onAdd = onAdd
    }

    private var trimmedPath: String {
        projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var headerIcon: String {
        projectType == .devServer ? "macwindow" : "bubble.left.and.text.bubble.right"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                configurationSection
                if !trimmedPath.isEmpty {
                    analysisSection
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(height: formHeight)
            footer
        }
        .frame(width: Layout.sheetWidth)
        .animation(.easeInOut(duration: 0.18), value: trimmedPath.isEmpty)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil, perform: handleDrop)
        .task(id: AnalysisRequest(path: projectPath, type: projectType)) {
            projectAnalysis = nil
            guard !trimmedPath.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let analysis = await Self.analyze(type: projectType, path: trimmedPath)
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
                set: { if !$0 { addErrorMessage = nil } }
            )
        ) {
            Button("确定", role: .cancel) { }
        } message: {
            Text(addErrorMessage ?? "")
        }
    }

    private var formHeight: CGFloat {
        guard !trimmedPath.isEmpty else { return 164 }
        switch projectAnalysis {
        case .success(let snapshot) where snapshot.runtimeKind != .weChatNative:
            return 350
        default:
            return 236
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: headerIcon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            Text(AppLocalized(projectType == .devServer ? "添加开发项目" : "添加小程序项目"))
                .font(.title3.weight(.semibold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    private var configurationSection: some View {
        Section {
            LabeledContent("项目类型") {
                projectTypeSwitcher
            }

            LabeledContent("项目路径") {
                HStack(spacing: 8) {
                    if !trimmedPath.isEmpty {
                        Text(verbatim: trimmedPath)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(trimmedPath)
                    }
                    Button("浏览", action: chooseFolder)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
        } footer: {
            Text("添加后会根据项目类型、lockfile 和 package.json scripts 自动生成完整的项目命令快照。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var projectTypeSwitcher: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(ProjectType.allCases, id: \.self) { type in
                    let selected = projectType == type
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { projectType = type }
                    } label: {
                        Text(type.groupTitle)
                            .font(.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.11))
                                        .matchedGeometryEffect(id: "addProjectType", in: typeNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .padding(3)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    @ViewBuilder
    private var analysisSection: some View {
        if let projectAnalysis {
            switch projectAnalysis {
            case .success(let snapshot):
                Section(snapshot.commandProfileName) {
                    if snapshot.runtimeKind == .weChatNative {
                        Text("使用微信开发者工具管理打开、关闭和文件监听，无需配置 Shell 命令。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        commandRow(AppLocalized("启动"), snapshot.startCommand)
                        ForEach(snapshot.startupModes) { mode in
                            commandRow(mode.displayTitle, mode.startCommand)
                        }
                        commandRow(AppLocalized("安装依赖"), snapshot.installCommand)
                        commandRow(AppLocalized("构建"), snapshot.buildCommand)
                        commandRow(AppLocalized("清理"), snapshot.cleanCommand)
                        commandRow(AppLocalized("停止"), snapshot.stopCommand)
                    }
                    commandRow(AppLocalized("丢弃更改"), snapshot.discardChangesCommand)
                }
            case .failure(let error):
                Section {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        } else {
            Section {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func commandRow(_ title: String, _ value: String) -> some View {
        LabeledContent {
            Text(value)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(verbatim: title)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Button("取消") { dismiss() }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.cancelAction)
            Button("添加", action: add)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .tint(.accentColor)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPath.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 18)
    }

    private func chooseFolder() {
        pendingDrop.cancel()
        showingFilePicker = true
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let id = pendingDrop.begin()
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            Task { @MainActor in
                guard pendingDrop.accept(id) else { return }
                if let url, url.isFileURL {
                    do {
                        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                            addErrorMessage = AppLocalized("project.choose_folder")
                            return
                        }
                        projectPath = url.path
                    } catch {
                        addErrorMessage = error.localizedDescription
                    }
                } else {
                    addErrorMessage = (error ?? CocoaError(.fileReadUnknown)).localizedDescription
                }
            }
        }
        return true
    }

    @concurrent private static func analyze(type: ProjectType, path: String) async -> Result<ProjectCommandSnapshot, ProjectAnalysisError> {
        ProjectCommandSnapshotResolver.analyzedSnapshot(for: type, path: ProjectPath.canonical(path))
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
