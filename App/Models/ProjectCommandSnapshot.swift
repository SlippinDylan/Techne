import Foundation

struct ProjectCommandSnapshot: Equatable, Sendable {
    nonisolated static let managedStopCommand = "由 Techne 自动停止关联进程"
    nonisolated static let defaultDiscardChangesCommand = "git restore . && git clean -fd"

    let startCommand: String
    let startupModes: [ProjectStartupMode]
    let selectedStartupModeID: String?
    let buildCommand: String
    let cleanCommand: String
    let installCommand: String
    let stopCommand: String
    let discardChangesCommand: String
    let commandProfileName: String
    let installStrategy: InstallStrategy
    let runtimeKind: ProjectRuntimeKind

    nonisolated init(
        startCommand: String,
        startupModes: [ProjectStartupMode],
        selectedStartupModeID: String?,
        buildCommand: String,
        cleanCommand: String,
        installCommand: String,
        stopCommand: String,
        discardChangesCommand: String,
        commandProfileName: String,
        installStrategy: InstallStrategy,
        runtimeKind: ProjectRuntimeKind = .shell
    ) {
        self.startCommand = startCommand
        self.startupModes = startupModes
        self.selectedStartupModeID = selectedStartupModeID
        self.buildCommand = buildCommand
        self.cleanCommand = cleanCommand
        self.installCommand = installCommand
        self.stopCommand = stopCommand
        self.discardChangesCommand = discardChangesCommand
        self.commandProfileName = commandProfileName
        self.installStrategy = installStrategy
        self.runtimeKind = runtimeKind
    }
}

enum ProjectAnalysisError: LocalizedError, Equatable, Sendable {
    case missingPackageManifest
    case invalidPackageManifest
    case missingDevelopmentScript(ProjectType)

    var errorDescription: String? {
        switch self {
        case .missingPackageManifest:
            return AppLocalized("error.project_analysis.missing_package_manifest")
        case .invalidPackageManifest:
            return AppLocalized("error.project_analysis.invalid_package_manifest")
        case .missingDevelopmentScript(.devServer):
            return AppLocalized("error.project_analysis.missing_development_script")
        case .missingDevelopmentScript(.miniApp):
            return AppLocalized("error.project_analysis.missing_mini_program_script")
        }
    }
}
