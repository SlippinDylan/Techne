import SwiftUI

enum TerminalDrawerMode: String, CaseIterable {
    case collapsed
    case expanded
    case maximized
}

extension FocusedValues {
    @Entry var terminalDrawerMode: Binding<TerminalDrawerMode>?
}

struct ProjectDetailCommands: Commands {
    @FocusedValue(\.terminalDrawerMode) private var drawerMode

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button("切换终端") {
                guard let drawerMode else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    drawerMode.wrappedValue = drawerMode.wrappedValue == .collapsed ? .expanded : .collapsed
                }
            }
            .keyboardShortcut("j", modifiers: .command)
            .disabled(drawerMode == nil)
        }
    }
}
