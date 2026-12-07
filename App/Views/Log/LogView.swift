//
//  LogView.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import SwiftUI

/// 日志视图
/// 显示应用中的所有操作日志
struct LogView: View {
    @Environment(LogService.self) var logService
    @State private var selectedLevel: LogLevel?
    @State private var clearError: ProjectServiceError?
    @State private var confirmsClear = false
    @State private var searchText = ""
    @State private var selection = Set<UUID>()
    private let consolePanelConfiguration = ConsolePanelStyle.configuration(for: .logWindow)

    private static let terminalBackground = Color(red: 0.09, green: 0.10, blue: 0.12)

    var body: some View {
        logViewport
            .padding(AppConfig.UI.extraLargePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .searchable(text: $searchText, placement: .toolbar, prompt: Text("搜索日志..."))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    levelFilterMenu
                }

                ToolbarSpacer(.fixed, placement: .primaryAction)

                ToolbarItemGroup(placement: .primaryAction) {
                    if !selection.isEmpty {
                        Button(action: copySelectedLogs) {
                            Label("复制选中", systemImage: "doc.on.doc")
                                .labelStyle(.iconOnly)
                        }
                        .help("复制选中")
                    }

                    Button(action: copyAllLogs) {
                        Label("复制所有", systemImage: "doc.on.doc.fill")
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
                        selection.removeAll()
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
            .onAppear {
                selection = Self.reconciledSelection(selection, visibleLogs: filteredLogs)
            }
            .onChange(of: filteredLogIDs) { _, _ in
                selection = Self.reconciledSelection(selection, visibleLogs: filteredLogs)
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
        Group {
            if filteredLogs.isEmpty {
                emptyLogViewport
            } else {
                StructuredLogTableView(logs: filteredLogs, selection: $selection, useDarkAppearance: true)
                    .padding(6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.terminalBackground)
        .clipShape(RoundedRectangle(cornerRadius: consolePanelConfiguration.viewport.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: consolePanelConfiguration.viewport.cornerRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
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
                .buttonStyle(.bordered)
                .colorScheme(.dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(consolePanelConfiguration.viewport.padding)
    }

    private var filteredLogs: [LogEntry] {
        var logs = logService.logs

        if let level = selectedLevel {
            logs = logs.filter { $0.level == level }
        }

        if !searchText.isEmpty {
            logs = logs.filter {
                $0.message.localizedCaseInsensitiveContains(searchText) ||
                $0.category.localizedCaseInsensitiveContains(searchText)
            }
        }

        return logs
    }

    private var filteredLogIDs: [UUID] {
        filteredLogs.map(\.id)
    }

    private func copySelectedLogs() {
        let selectedLogs = filteredLogs.filter { selection.contains($0.id) }
        copyLogs(selectedLogs)
    }

    private func copyAllLogs() {
        copyLogs(filteredLogs)
    }

    private func copyLogs(_ logs: [LogEntry]) {
        let text = logs.map(\.formattedLine).joined(separator: "\n")

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func reconciledSelection(_ currentSelection: Set<UUID>, visibleLogs: [LogEntry]) -> Set<UUID> {
        let visibleLogIDs = Set(visibleLogs.map(\.id))
        return currentSelection.intersection(visibleLogIDs)
    }
}

#Preview {
    LogView()
        .environment(LogService.shared)
}
