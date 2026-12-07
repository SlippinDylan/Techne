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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Circle().fill(runtime.running ? Color.green : .secondary).frame(width: 7, height: 7)
                Text(runtime.status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            TerminalPopoverActionRow(
                title: AppLocalized("在终端打开"),
                systemImage: "terminal"
            ) {
                showingControls = false
                openTerminal()
            }

            TerminalPopoverActionRow(
                title: copiedFeedback == nil ? AppLocalized("复制日志") : AppLocalized("已复制"),
                systemImage: copiedFeedback == nil ? "doc.on.doc" : "checkmark",
                tint: copiedFeedback == nil ? .primary : .green,
                disabled: buffer.text.isEmpty
            ) {
                if copyProjectText(buffer.text) { copiedFeedback = UUID() }
            }

            TerminalPopoverActionRow(
                title: AppLocalized("清空输出"),
                systemImage: "trash",
                tint: .red,
                disabled: buffer.text.isEmpty
            ) {
                buffer.replace(with: "")
                showingControls = false
            }

            Divider()
                .padding(.vertical, 4)

            HStack(spacing: 8) {
                Image(systemName: "arrow.down.to.line")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .center)
                Text("自动滚动")
                    .font(.callout)
                Spacer(minLength: 4)
                Toggle("自动滚动", isOn: $autoScroll)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .padding(10)
        .frame(width: 220)
        .presentationBackground(.thickMaterial)
    }
}

private struct TerminalPopoverActionRow: View {
    let title: String
    let systemImage: String
    var tint: Color = .primary
    var disabled = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.callout)
                    .foregroundStyle(disabled ? AnyShapeStyle(tint.opacity(0.4)) : (tint == .primary ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint)))
                    .frame(width: 18, alignment: .center)
                Text(verbatim: title)
                    .font(.callout)
                    .foregroundStyle(disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(tint))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(hovered && !disabled ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 }
    }
}
