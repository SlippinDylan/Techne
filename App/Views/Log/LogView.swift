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

    var body: some View {
        VStack(spacing: 0) {
            // 固定的统计卡片区域
            statisticsSection
                .padding(AppConfig.UI.extraLargePadding)

            // 可滚动的内容区域
            logContentView
        }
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
                    Label("清空日志", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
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

    // MARK: - Statistics Section

    private var statisticsSection: some View {
        StatCardsRow(cards: [
            StatCardData(icon: "doc.text.fill", labelKey: "总日志数", value: "\(logService.logs.count)"),
            StatCardData(icon: "checkmark.circle.fill", labelKey: "成功", value: "\(successCount)", iconColor: .green),
            StatCardData(icon: "exclamationmark.triangle.fill", labelKey: "警告", value: "\(warningCount)", iconColor: .orange),
            StatCardData(icon: "xmark.circle.fill", labelKey: "错误", value: "\(errorCount)", iconColor: .red)
        ], joinsCards: true)
    }

    // MARK: - Log Content View

    private var logContentView: some View {
        logListCard
        .padding(.horizontal, AppConfig.UI.extraLargePadding)
        .padding(.bottom, AppConfig.UI.extraLargePadding)
    }

    private var levelFilterMenu: some View {
        Menu {
            Picker("全部级别", selection: $selectedLevel) {
                Text("全部").tag(nil as LogLevel?)
                ForEach([LogLevel.info, .success, .warning, .error], id: \.self) { level in
                    Text(level.displayName).tag(Optional(level))
                }
            }
        } label: {
            Label(
                selectedLevel?.displayName ?? AppLocalized("全部级别"),
                systemImage: selectedLevel == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            )
            .labelStyle(.iconOnly)
        }
        .help(selectedLevel?.displayName ?? AppLocalized("全部级别"))
    }

    // MARK: - Log List Card

    private var logListCard: some View {
        ConsolePanelContainer(configuration: consolePanelConfiguration) {
            logViewport
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var logViewport: some View {
        Group {
            if filteredLogs.isEmpty {
                emptyLogViewport
            } else {
                structuredLogList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .consoleViewportSurface(consolePanelConfiguration)
    }

    private var structuredLogList: some View {
        StructuredLogTableView(logs: filteredLogs, selection: $selection)
    }

    private var emptyLogViewport: some View {
        VStack(spacing: AppConfig.UI.mediumSpacing) {
            Image(systemName: "doc.text")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)

            if logService.logs.isEmpty {
                Text("logs.empty")
            } else {
                Text("logs.no_matches")
                Button("filter.clear") {
                    selectedLevel = nil
                    searchText = ""
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(consolePanelConfiguration.viewport.padding)
    }

    // MARK: - Computed Properties

    private var filteredLogs: [LogEntry] {
        var logs = logService.logs

        // 按级别筛选
        if let level = selectedLevel {
            logs = logs.filter { $0.level == level }
        }

        // 按搜索文本筛选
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

    private var successCount: Int {
        logService.logs.filter { $0.level == .success }.count
    }

    private var warningCount: Int {
        logService.logs.filter { $0.level == .warning }.count
    }

    private var errorCount: Int {
        logService.logs.filter { $0.level == .error }.count
    }

    // MARK: - Helper Methods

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
