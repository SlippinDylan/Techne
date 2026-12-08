import SwiftUI

struct ProjectTerminalView: View {
    let runtime: ProjectRuntimeSummary
    let pathExists: Bool
    @Binding var drawerMode: TerminalDrawerMode
    let openTerminal: () -> Void
    let onDragHeight: (CGFloat) -> Void
    let onDragEnded: () -> Void

    @AppStorage("workspace.terminal.autoScroll") private var autoScroll = true
    @State private var copiedFeedback: UUID?

    private static let terminalBackground = Color(red: 0.09, green: 0.10, blue: 0.12)

    var body: some View {
        let buffer = runtime.project.terminalBuffer
        VStack(spacing: 0) {
            Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 1)
            if drawerMode == .collapsed {
                collapsedBar(buffer: buffer)
            } else {
                expandedHeader(buffer: buffer)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                ConsoleTextViewport(
                    text: buffer.text.isEmpty ? AppLocalized("等待任务启动...") : buffer.text,
                    isPlaceholder: buffer.text.isEmpty,
                    padding: 16,
                    position: buffer.position,
                    autoScroll: autoScroll,
                    useDarkAppearance: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Self.terminalBackground)
        .overlay(alignment: .top) {
            if drawerMode == .expanded {
                // Keep vertical resize cursor strictly on the top divider edge, not across header controls.
                Color.clear
                    .frame(height: 6)
                    .contentShape(Rectangle())
                    .pointerStyle(.rowResize)
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { onDragHeight($0.translation.height) }
                            .onEnded { _ in onDragEnded() }
                    )
            }
        }
        .clipped()
        .colorScheme(.dark)
        .task(id: copiedFeedback) {
            guard copiedFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            copiedFeedback = nil
        }
    }

    private func collapsedBar(buffer: ProjectTerminalBufferStore) -> some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .expanded }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                    Text("终端")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Circle()
                        .fill(runtime.running ? Color.green : Color.white.opacity(0.32))
                        .frame(width: 6, height: 6)
                    if let lastLine = latestOutputLine(in: buffer.text) {
                        Text(verbatim: lastLine)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            drawerButton(
                titleKey: "展开终端",
                systemImage: "chevron.up"
            ) {
                withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .expanded }
            }

            drawerButton(
                titleKey: "最大化终端",
                systemImage: "arrow.up.left.and.arrow.down.right"
            ) {
                withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .maximized }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
    }

    private func expandedHeader(buffer: ProjectTerminalBufferStore) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "terminal")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                Text("终端")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Circle()
                    .fill(runtime.running ? Color.green : Color.white.opacity(0.32))
                    .frame(width: 6, height: 6)
                Text(runtime.status)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer(minLength: 0)

            drawerButton(titleKey: "在终端打开", systemImage: "terminal", disabled: !pathExists, action: openTerminal)

            drawerButton(
                titleKey: copiedFeedback == nil ? "复制日志" : "已复制",
                systemImage: copiedFeedback == nil ? "doc.on.doc" : "checkmark",
                tint: copiedFeedback == nil ? .white.opacity(0.72) : .green,
                disabled: buffer.text.isEmpty
            ) {
                if copyProjectText(buffer.text) { copiedFeedback = UUID() }
            }

            drawerButton(
                titleKey: "清空输出",
                systemImage: "trash",
                tint: .red.opacity(0.9),
                disabled: buffer.text.isEmpty
            ) {
                buffer.replace(with: "")
            }

            drawerButton(
                titleKey: "自动滚动",
                systemImage: "arrow.down.to.line",
                tint: autoScroll ? Color.accentColor : .white.opacity(0.55)
            ) {
                autoScroll.toggle()
            }

            Divider()
                .frame(height: 12)
                .overlay(Color.white.opacity(0.14))

            drawerButton(
                titleKey: drawerMode == .maximized ? "还原终端" : "最大化终端",
                systemImage: drawerMode == .maximized
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right"
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    drawerMode = drawerMode == .maximized ? .expanded : .maximized
                }
            }

            drawerButton(titleKey: "收起终端", systemImage: "chevron.down") {
                withAnimation(.easeInOut(duration: 0.16)) { drawerMode = .collapsed }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Color.white.opacity(0.035))
        .contentShape(Rectangle())
    }

    private func drawerButton(
        titleKey: String,
        systemImage: String,
        tint: Color = .white.opacity(0.72),
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(AppLocalized(titleKey), systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(disabled ? tint.opacity(0.35) : tint)
            .disabled(disabled)
            .help(AppLocalized(titleKey))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
    }

    private func latestOutputLine(in text: String) -> String? {
        var end = text.endIndex
        while end > text.startIndex {
            let prev = text.index(before: end)
            if !text[prev].isWhitespace && !text[prev].isNewline { break }
            end = prev
        }
        guard end > text.startIndex else { return nil }
        var start = end
        while start > text.startIndex {
            let prev = text.index(before: start)
            if text[prev].isNewline { break }
            start = prev
        }
        let line = text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }
}
