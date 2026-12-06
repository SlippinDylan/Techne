import Foundation

enum ProjectTerminalVisibility {
    static func showsToggle(for project: Project) -> Bool {
        project.transitionState != .idle || project.terminalBuffer.hasOutput
    }

    static func showsConsole(for project: Project, expanded: Bool) -> Bool {
        expanded && showsToggle(for: project)
    }
}
