import Foundation

nonisolated extension PackageManifestAnalyzer {
    static func builtinSnapshot(
        for type: ProjectType,
        path: String,
        fileManager: FileManager
    ) -> ProjectCommandSnapshot {
        let manifest = loadManifest(at: path)
        let packageManager = detectPackageManager(at: path, manifest: manifest, fileManager: fileManager)

        switch type {
        case .devServer:
            if isNextProject(manifest) {
                return nextSnapshot(packageManager: packageManager, manifest: manifest)
            }
            if isViteProject(manifest) {
                return viteSnapshot(packageManager: packageManager, manifest: manifest)
            }
            return genericDevServerSnapshot(packageManager: packageManager, manifest: manifest)
        case .miniApp:
            return miniAppSnapshot(packageManager: packageManager, manifest: manifest)
        }
    }

    private static func viteSnapshot(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> ProjectCommandSnapshot {
        let startupModes = resolvedStartupModes(packageManager: packageManager, manifest: manifest)
        let selectedMode = selectedStartupMode(from: startupModes)
        return ProjectCommandSnapshot(
            startCommand: selectedMode.startCommand,
            startupModes: startupModes,
            selectedStartupModeID: selectedMode.id,
            buildCommand: commandForFirstScript(["build"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("build"),
            cleanCommand: commandForScript("clean", packageManager: packageManager, manifest: manifest) ?? "rm -rf dist node_modules/.cache .vite",
            installCommand: packageManager.installCommand,
            stopCommand: ProjectCommandSnapshot.managedStopCommand,
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · Vite + \(packageManager.rawValue)",
            installStrategy: .ifMissing
        )
    }

    private static func nextSnapshot(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> ProjectCommandSnapshot {
        let startupModes = resolvedStartupModes(packageManager: packageManager, manifest: manifest)
        let selectedMode = selectedStartupMode(from: startupModes)
        return ProjectCommandSnapshot(
            startCommand: selectedMode.startCommand,
            startupModes: startupModes,
            selectedStartupModeID: selectedMode.id,
            buildCommand: commandForFirstScript(["build"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("build"),
            cleanCommand: commandForScript("clean", packageManager: packageManager, manifest: manifest) ?? "rm -rf .next",
            installCommand: packageManager.installCommand,
            stopCommand: ProjectCommandSnapshot.managedStopCommand,
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · Next.js + \(packageManager.rawValue)",
            installStrategy: .ifMissing
        )
    }

    private static func genericDevServerSnapshot(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> ProjectCommandSnapshot {
        let startupModes = resolvedStartupModes(packageManager: packageManager, manifest: manifest)
        let selectedMode = selectedStartupMode(from: startupModes)
        return ProjectCommandSnapshot(
            startCommand: selectedMode.startCommand,
            startupModes: startupModes,
            selectedStartupModeID: selectedMode.id,
            buildCommand: commandForFirstScript(["build"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("build"),
            cleanCommand: commandForScript("clean", packageManager: packageManager, manifest: manifest) ?? "rm -rf dist .cache",
            installCommand: packageManager.installCommand,
            stopCommand: ProjectCommandSnapshot.managedStopCommand,
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · 开发服务 + \(packageManager.rawValue)",
            installStrategy: .ifMissing
        )
    }

    private static func miniAppSnapshot(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> ProjectCommandSnapshot {
        let startCommand = commandForFirstScript(["dev:mp-weixin", "dev:mp", "dev", "start"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("dev:mp-weixin")
        let startupMode = ProjectStartupMode(
            id: "default",
            displayName: "默认",
            startCommand: startCommand,
            source: .autoDetected
        )
        return ProjectCommandSnapshot(
            startCommand: startCommand,
            startupModes: [startupMode],
            selectedStartupModeID: startupMode.id,
            buildCommand: commandForFirstScript(["build:mp-weixin", "build:mp", "build"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("build:mp-weixin"),
            cleanCommand: commandForScript("clean", packageManager: packageManager, manifest: manifest) ?? "rm -rf dist",
            installCommand: packageManager.installCommand,
            stopCommand: ProjectCommandSnapshot.managedStopCommand,
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · 微信小程序 + \(packageManager.rawValue)",
            installStrategy: .ifMissing
        )
    }

    private static func resolvedStartupModes(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> [ProjectStartupMode] {
        let detectedModes = detectedStartupModes(packageManager: packageManager, manifest: manifest)
        if detectedModes.isEmpty {
            return [
                ProjectStartupMode(
                    id: "default",
                    displayName: "默认",
                    startCommand: commandForFirstScript(["dev", "start"], packageManager: packageManager, manifest: manifest) ?? packageManager.runCommand("dev"),
                    source: .autoDetected
                )
            ]
        }
        return detectedModes
    }
}
