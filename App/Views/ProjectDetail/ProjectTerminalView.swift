import SwiftUI

struct ProjectTerminalView: View {
    let runtime: ProjectRuntimeSummary
    let openTerminal: () -> Void
    @AppStorage("workspace.terminal.autoScroll") private var autoScroll = true
    @State private var showingControls = false
    @State private var copiedFeedback: UUID?

    private static let terminalBackground = Color(red: 0.09, green: 0.10, blue: 0.12)

    var body: some View {
        let buffer = runtime.project.terminalBuffer
        ZStack(alignment: .bottomTrailing) {
            Self.terminalBackground
            ConsoleTextViewport(
                text: buffer.text.isEmpty ? AppLocalized("等待任务启动...") : buffer.text,
                isPlaceholder: buffer.text.isEmpty,
                padding: 18,
                position: buffer.position,
                autoScroll: autoScroll,
                useDarkAppearance: true
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                showingControls.toggle()
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .glassEffect(.regular.interactive(), in: .circle)
            .colorScheme(.dark)
            .help("终端选项")
            .accessibilityLabel(Text("终端选项"))
            .padding(16)
            .popover(isPresented: $showingControls, arrowEdge: .top) {
                controlsPopover(buffer: buffer)
            }
        }
        .clipped()
        .task(id: copiedFeedback) {
            guard copiedFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            copiedFeedback = nil
        }
    }

    private func controlsPopover(buffer: ProjectTerminalBufferStore) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(runtime.running ? Color.green : .secondary).frame(width: 7, height: 7)
                Text(runtime.status).font(.callout.weight(.medium))
            }
            Divider()
            Button {
                showingControls = false
                openTerminal()
            } label: {
                Label("在终端打开", systemImage: "terminal")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                if copyProjectText(buffer.text) { copiedFeedback = UUID() }
            } label: {
                Label(copiedFeedback == nil ? AppLocalized("复制日志") : AppLocalized("已复制"),
                      systemImage: copiedFeedback == nil ? "doc.on.doc" : "checkmark")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(buffer.text.isEmpty)

            Button {
                buffer.replace(with: "")
                showingControls = false
            } label: {
                Label("清空输出", systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(buffer.text.isEmpty)

            Divider()
            Toggle("自动滚动", isOn: $autoScroll)
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .buttonStyle(.borderless)
        .padding(12)
        .frame(width: 210)
    }
}
