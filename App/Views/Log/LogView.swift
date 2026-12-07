//
//  LogView.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import AppKit
import SwiftUI

/// 日志视图
/// 使用与项目终端一致的深色终端视图展示应用日志
struct LogView: View {
    @Environment(LogService.self) var logService
    @State private var selectedLevel: LogLevel?
    @State private var clearError: ProjectServiceError?
    @State private var confirmsClear = false
    @State private var searchText = ""
    @State private var lineCache = LogAttributedLineCache()

    private static let terminalBackground = Color(red: 0.09, green: 0.10, blue: 0.12)

    var body: some View {
        logViewport
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .searchable(text: $searchText, placement: .toolbar, prompt: Text("搜索日志..."))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    levelFilterMenu
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItem(placement: .primaryAction) {
                    Button(action: copyAllLogs) {
                        Label("复制所有", systemImage: "doc.on.doc")
                            .labelStyle(.iconOnly)
                    }
                    .help("复制所有")
                    .disabled(filteredLogs.isEmpty)
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        confirmsClear = true
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(logService.logs.isEmpty ? Color.red.opacity(0.4) : Color.red)
                    }
                    .accessibilityLabel(Text("清空日志"))
                    .help("清空日志")
                    .disabled(logService.logs.isEmpty)
                }
            }
            .confirmationDialog("清空日志", isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("清空日志", role: .destructive) {
                    do throws(ProjectServiceError) {
                        try logService.clearLogs()
                    } catch {
                        clearError = error
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(AppLocalizedFormat("logs.confirm_clear_count", Int64(logService.logs.count)))
            }
            .alert("logs.clear_failed", isPresented: Binding(get: { clearError != nil }, set: { if !$0 { clearError = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(clearError?.localizedDescription ?? "")
            }
    }

    private var levelFilterMenu: some View {
        Menu {
            levelOptionButton(title: AppLocalized("全部"), level: nil)
            Divider()
            ForEach([LogLevel.info, .success, .warning, .error], id: \.self) { level in
                levelOptionButton(title: level.displayName, level: level)
            }
        } label: {
            Label(
                selectedLevel?.displayName ?? AppLocalized("全部级别"),
                systemImage: selectedLevel == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            )
            .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .help(selectedLevel?.displayName ?? AppLocalized("全部级别"))
    }

    private func levelOptionButton(title: String, level: LogLevel?) -> some View {
        Button {
            selectedLevel = level
        } label: {
            if selectedLevel == level {
                Label(title, systemImage: "checkmark")
            } else {
                Text(verbatim: title)
            }
        }
    }

    private var logViewport: some View {
        ZStack {
            Self.terminalBackground
            if filteredLogs.isEmpty {
                emptyLogViewport
            } else {
                let lines = lineCache.lines(for: filteredLogs)
                ConsoleTextViewport(
                    text: "",
                    attributedLines: lines,
                    isPlaceholder: false,
                    padding: 18,
                    autoScroll: false,
                    useDarkAppearance: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLogViewport: some View {
        VStack(spacing: AppConfig.UI.mediumSpacing) {
            Image(systemName: "doc.text")
                .font(.system(size: 28))
                .foregroundStyle(.white.opacity(0.45))

            if logService.logs.isEmpty {
                Text("logs.empty")
                    .foregroundStyle(.white.opacity(0.68))
            } else {
                Text("logs.no_matches")
                    .foregroundStyle(.white.opacity(0.68))
                Button("filter.clear") {
                    selectedLevel = nil
                    searchText = ""
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .colorScheme(.dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filteredLogs: [LogEntry] {
        Self.filter(logService.logs, level: selectedLevel, searchText: searchText)
    }

    static func filter(_ logs: [LogEntry], level: LogLevel?, searchText: String) -> [LogEntry] {
        var result = logs
        if let level {
            result = result.filter { $0.level == level }
        }
        if !searchText.isEmpty {
            result = result.filter {
                $0.message.localizedCaseInsensitiveContains(searchText) ||
                $0.category.localizedCaseInsensitiveContains(searchText)
            }
        }
        return result
    }

    static func attributedText(for logs: [LogEntry]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        for (index, entry) in logs.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: terminalColor(for: entry.level),
                .paragraphStyle: paragraph
            ]
            result.append(NSAttributedString(string: entry.formattedLine, attributes: attributes))
        }
        return result
    }

    fileprivate static func terminalColor(for level: LogLevel) -> NSColor {
        switch level {
        case .info: NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.96, alpha: 1)
        case .success: NSColor(calibratedRed: 0.34, green: 0.84, blue: 0.52, alpha: 1)
        case .warning: NSColor(calibratedRed: 0.98, green: 0.74, blue: 0.25, alpha: 1)
        case .error: NSColor(calibratedRed: 0.98, green: 0.45, blue: 0.45, alpha: 1)
        }
    }

    private func copyAllLogs() {
        let text = filteredLogs.map(\.formattedLine).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

@MainActor
private final class LogAttributedLineCache {
    private var entries: [UUID: ConsoleTextViewport.AttributedLine] = [:]
    private let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        return style
    }()

    func lines(for logs: [LogEntry]) -> [ConsoleTextViewport.AttributedLine] {
        if entries.count > 1000 {
            let activeIDs = Set(logs.map(\.id))
            entries = entries.filter { activeIDs.contains($0.key) }
        }
        return logs.map { entry in
            if let cached = entries[entry.id] { return cached }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: LogView.terminalColor(for: entry.level),
                .paragraphStyle: paragraph
            ]
            let line = ConsoleTextViewport.AttributedLine(
                id: entry.id,
                content: NSAttributedString(string: entry.formattedLine, attributes: attributes)
            )
            entries[entry.id] = line
            return line
        }
    }
}

#Preview {
    LogView()
        .environment(LogService.shared)
}
