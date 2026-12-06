import SwiftUI

struct TerminalPanel<ToolbarContent: View>: View {
    private let position: ProjectTerminalBufferStore.Position?
    private let output: String
    private let emptyText: String
    private let explicitHeight: CGFloat?
    private let configuration: ConsolePanelStyle.Configuration
    @ViewBuilder let toolbarContent: () -> ToolbarContent

    init(
        output: String,
        position: ProjectTerminalBufferStore.Position? = nil,
        emptyText: String,
        height: CGFloat? = nil,
        configuration: ConsolePanelStyle.Configuration = ConsolePanelStyle.configuration(for: .embeddedTerminal),
        @ViewBuilder toolbarContent: @escaping () -> ToolbarContent
    ) {
        self.position = position
        self.output = output
        self.emptyText = emptyText
        self.explicitHeight = height
        self.configuration = configuration
        self.toolbarContent = toolbarContent
    }

    var body: some View {
        Group {
            if ToolbarContent.self == EmptyView.self {
                ConsolePanelContainer(configuration: configuration) {
                    terminalViewport
                }
            } else {
                ConsolePanelContainer(configuration: configuration) {
                    toolbarContent()
                } content: {
                    terminalViewport
                }
            }
        }
    }

    private var terminalViewport: some View {
        ConsoleTextViewport(
            text: displayedText,
            isPlaceholder: output.isEmpty,
            padding: configuration.viewport.padding,
            position: position
        )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: viewportHeight)
            .consoleViewportSurface(configuration)
    }

    private var viewportHeight: CGFloat? {
        if let explicitHeight { return explicitHeight }
        if case .fixed(let height) = configuration.viewport.sizing { return height }
        return nil
    }

    private var displayedText: String {
        output.isEmpty ? emptyText : output
    }
}

extension TerminalPanel where ToolbarContent == EmptyView {
    init(
        output: String,
        position: ProjectTerminalBufferStore.Position? = nil,
        emptyText: String,
        height: CGFloat? = nil,
        configuration: ConsolePanelStyle.Configuration = ConsolePanelStyle.configuration(for: .embeddedTerminal)
    ) {
        self.position = position
        self.output = output
        self.emptyText = emptyText
        self.explicitHeight = height
        self.configuration = configuration
        self.toolbarContent = { EmptyView() }
    }
}
