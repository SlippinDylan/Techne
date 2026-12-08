import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LoggingSettingsSection: View {
    @Environment(LogService.self) private var logService
    @Namespace private var levelNamespace

    @State private var exportingLogs = false
    @State private var logExportDocument = TechneLogDocument()
    @State private var confirmingClearLogs = false
    @State private var logAlert: LogAlertContext?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(AppLocalized("日志"), systemImage: "doc.text")
                .font(.headline)

            GroupBox {
                VStack(spacing: 0) {
                    HStack(spacing: 16) {
                        Label("日志记录等级", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.headline)
                        Spacer(minLength: 12)
                        levelTabSelector
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                    Divider()
                        .padding(.horizontal, 16)

                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("默认自动保存日志，单文件上限 10 MB，超出后自动清理最早记录。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            Text(verbatim: "\(displayLogPath) · \(formattedSize)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .textSelection(.enabled)

                            if let persistenceError = logService.persistenceError {
                                Text(persistenceError.localizedDescription)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }

                        HStack(spacing: 10) {
                            Button("打开日志文件", systemImage: "doc.text") {
                                openLogFile()
                            }
                            .buttonStyle(.glassProminent)
                            .buttonBorderShape(.capsule)
                            .tint(.accentColor)

                            Button("打开日志目录", systemImage: "folder") {
                                revealLogDirectory()
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)

                            Button("导出日志") {
                                exportLogs()
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)

                            Spacer(minLength: 0)

                            Button("清空日志", role: .destructive) {
                                confirmingClearLogs = true
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .disabled(logService.logs.isEmpty && logService.logFileSizeBytes == 0)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
        }
        .fileExporter(
            isPresented: $exportingLogs,
            document: logExportDocument,
            contentType: .plainText,
            defaultFilename: "techne.log"
        ) { result in
            if case .failure(let error) = result {
                logAlert = .init(title: AppLocalized("日志导出失败"), message: error.localizedDescription)
            }
        }
        .confirmationDialog("清空日志", isPresented: $confirmingClearLogs, titleVisibility: .visible) {
            Button("清空日志", role: .destructive) {
                clearLogs()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定要清空当前保存的操作日志吗？")
        }
        .alert(item: $logAlert) { context in
            Alert(
                title: Text(context.title),
                message: Text(context.message),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private var levelTabSelector: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(LogMinimumLevel.allCases, id: \.self) { level in
                    levelTabButton(for: level)
                }
            }
            .padding(3)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }

    private func levelTabButton(for level: LogMinimumLevel) -> some View {
        let isSelected = logService.minimumLevel == level

        return Button {
            withAnimation(.smooth(duration: 0.2)) {
                logService.minimumLevel = level
            }
        } label: {
            Text(level.displayName)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .frame(minWidth: 56, minHeight: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .background {
            if isSelected {
                Color.clear
                    .glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())
                    .glassEffectID("log-level-selection", in: levelNamespace)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var displayLogPath: String {
        guard let path = logService.logFileURL?.path else { return "~/Library/Logs/Techne/techne.log" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: logService.logFileSizeBytes, countStyle: .file)
    }

    private func openLogFile() {
        do {
            let url = try logService.prepareLogFileForViewing()
            if !NSWorkspace.shared.open(url) {
                logAlert = .init(title: AppLocalized("无法打开日志文件"), message: url.path)
            }
        } catch {
            logAlert = .init(title: AppLocalized("无法打开日志文件"), message: error.localizedDescription)
        }
    }

    private func revealLogDirectory() {
        do {
            let url = try logService.prepareLogFileForViewing()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            logAlert = .init(title: AppLocalized("无法打开日志文件"), message: error.localizedDescription)
        }
    }

    private func exportLogs() {
        do {
            let data = try logService.exportLogData()
            logExportDocument = TechneLogDocument(data: data)
            exportingLogs = true
        } catch {
            logAlert = .init(title: AppLocalized("日志导出失败"), message: error.localizedDescription)
        }
    }

    private func clearLogs() {
        do {
            try logService.clearLogs()
        } catch {
            logAlert = .init(title: AppLocalized("清空日志失败"), message: error.localizedDescription)
        }
    }
}

private struct TechneLogDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }

    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct LogAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
