import SwiftUI

struct ProjectTerminalView: View {
    let runtime: ProjectRuntimeSummary
    @AppStorage("workspace.terminal.autoScroll") private var autoScroll = true

    var body: some View {
        let buffer = runtime.project.terminalBuffer
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Circle().fill(runtime.running ? Color.green : .secondary).frame(width: 7, height: 7)
                Text(runtime.status).foregroundStyle(.secondary)
                Spacer()
                Button("复制日志") { copyProjectText(buffer.text) }.disabled(buffer.text.isEmpty)
                Button("清空输出") { buffer.replace(with: "") }.disabled(buffer.text.isEmpty)
                Toggle("自动滚动", isOn: $autoScroll).toggleStyle(.switch)
            }
            .font(.caption).controlSize(.small).padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            ConsoleTextViewport(text: buffer.text.isEmpty ? AppLocalized("等待任务启动...") : buffer.text,
                                isPlaceholder: buffer.text.isEmpty, padding: 16,
                                position: buffer.position, autoScroll: autoScroll)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
