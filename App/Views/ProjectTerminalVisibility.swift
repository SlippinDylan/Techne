import Foundation

enum ProjectTerminalVisibility {
    static func showsToggle(for project: Project) -> Bool {
        project.transitionState != .idle || !project.terminalOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func showsConsole(for project: Project, expanded: Bool) -> Bool {
        expanded && showsToggle(for: project)
    }
}
