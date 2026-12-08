import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LoggingSettingsSection: View {
    @Environment(LogService.self) private var logService

    @State private var exportingLogs = false
    @State private var logExportDocument = TechneLogDocument()
    @State private var confirmingClearLogs = false
    @State private var logAlert: LogAlertContext?

    var body: some View {
        @Bindable var logs = logService

        Section {
            Picker("日志记录等级", selection: $logs.minimumLevel) {
                ForEach(LogMinimumLevel.allCases, id: \.self) { level in
                    Text(level.displayName).tag(level)
                }
            }
            .pickerStyle(.segmented)

            LabeledContent {
                HStack(spacing: 8) {
                    Button("打开日志文件") {
                        openLogFile()
                    }
                    .alert(item: $logAlert) { context in
                        Alert(
                            title: Text(context.title),
                            message: Text(context.message),
                            dismissButton: .default(Text("知道了"))
                        )
                    }

                    Button("打开日志目录") {
                        revealLogDirectory()
                    }
                }
            } label: {
                Text("日志")
                Text(formattedSize)
            }

            LabeledContent {
                HStack(spacing: 8) {
                    Button("导出日志") {
                        exportLogs()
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

                    Button("清空日志", role: .destructive) {
                        confirmingClearLogs = true
                    }
                    .disabled(logService.logs.isEmpty && logService.logFileSizeBytes == 0)
                    .confirmationDialog("清空日志", isPresented: $confirmingClearLogs, titleVisibility: .visible) {
                        Button("清空日志", role: .destructive) {
                            clearLogs()
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("确定要清空当前保存的操作日志吗？")
                    }
                }
            } label: {
                Text(verbatim: displayLogPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if let persistenceError = logService.persistenceError {
                Text(persistenceError.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        } header: {
            Text("日志")
        } footer: {
            Text("默认自动保存日志，单文件上限 10 MB，超出后自动清理最早记录。")
        }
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
