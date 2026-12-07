import SwiftUI

enum ProjectDetailTab: String, CaseIterable {
    case overview, terminal, diff

    func title(fileCount: Int = 0) -> String {
        switch self {
        case .overview: AppLocalized("基本信息")
        case .terminal: AppLocalized("终端输出")
        case .diff: fileCount > 0 ? AppLocalizedFormat("变更对比 (%lld)", Int64(fileCount)) : AppLocalized("变更对比")
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .terminal: "2"
        case .diff: "3"
        }
    }
}

extension FocusedValues {
    @Entry var projectDetailTab: Binding<ProjectDetailTab>?
}

struct ProjectDetailCommands: Commands {
    @FocusedValue(\.projectDetailTab) private var selection

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            ForEach(ProjectDetailTab.allCases, id: \.self) { tab in
                Button(tab.title()) { selection?.wrappedValue = tab }
                    .keyboardShortcut(tab.shortcut)
                    .disabled(selection == nil)
            }
        }
    }
}
