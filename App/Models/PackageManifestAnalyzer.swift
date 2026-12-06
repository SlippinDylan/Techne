import Foundation

nonisolated enum PackageManifestAnalyzer {
    static func analyzedSnapshot(
        for type: ProjectType,
        path: String,
        fileManager: FileManager = .default
    ) -> Result<ProjectCommandSnapshot, ProjectAnalysisError> {
        let manifestURL = URL(fileURLWithPath: path).appendingPathComponent("package.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            if type == .miniApp,
               WeChatProjectLocator.hasRootProjectConfiguration(at: path, fileManager: fileManager) {
                return .success(nativeMiniAppSnapshot())
            }
            return .failure(.missingPackageManifest)
        }

        let manifest: PackageManifest
        do {
            manifest = try JSONDecoder().decode(PackageManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            return .failure(.invalidPackageManifest)
        }

        let dependencyState = ProjectDependencyResolver.state(at: path, fileManager: fileManager)
        let packageManager = detectPackageManager(
            at: dependencyState.workspaceRootPath,
            manifest: manifest,
            fileManager: fileManager,
            defaultPackageManager: .npm
        )
        let startupModes: [ProjectStartupMode]
        let buildScriptNames: [String]
        let profileName: String

        switch type {
        case .devServer:
            startupModes = detectedStartupModes(packageManager: packageManager, manifest: manifest)
            buildScriptNames = ["build"]
            if isNextProject(manifest) {
                profileName = "Next.js"
            } else if isViteProject(manifest) {
                profileName = "Vite"
            } else {
                profileName = "开发服务"
            }
        case .miniApp:
            startupModes = detectedMiniAppStartupModes(packageManager: packageManager, manifest: manifest)
            buildScriptNames = ["build:weapp", "build:mp-weixin", "build:mp", "build"]
            profileName = miniAppFrameworkName(manifest)
        }

        guard startupModes.isEmpty == false else {
            if type == .miniApp,
               WeChatProjectLocator.hasRootProjectConfiguration(at: path, fileManager: fileManager) {
                return .success(nativeMiniAppSnapshot())
            }
            return .failure(.missingDevelopmentScript(type))
        }

        let selectedMode = selectedStartupMode(from: startupModes)
        return .success(
            ProjectCommandSnapshot(
                startCommand: selectedMode.startCommand,
                startupModes: startupModes,
                selectedStartupModeID: selectedMode.id,
                buildCommand: commandForFirstScript(
                    buildScriptNames,
                    packageManager: packageManager,
                    manifest: manifest
                ) ?? "",
                cleanCommand: commandForScript("clean", packageManager: packageManager, manifest: manifest) ?? "",
                installCommand: packageManager.installCommand,
                stopCommand: ProjectCommandSnapshot.managedStopCommand,
                discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
                commandProfileName: "自动识别 · \(profileName) + \(packageManager.rawValue)",
                installStrategy: .ifMissing
            )
        )
    }

    private static func nativeMiniAppSnapshot() -> ProjectCommandSnapshot {
        ProjectCommandSnapshot(
            startCommand: "",
            startupModes: [],
            selectedStartupModeID: nil,
            buildCommand: "",
            cleanCommand: "",
            installCommand: "",
            stopCommand: "",
            discardChangesCommand: ProjectCommandSnapshot.defaultDiscardChangesCommand,
            commandProfileName: "自动识别 · 原生微信小程序",
            installStrategy: .never,
            runtimeKind: .weChatNative
        )
    }

    static func commandForFirstScript(
        _ names: [String],
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> String? {
        for name in names {
            if let command = commandForScript(name, packageManager: packageManager, manifest: manifest) {
                return command
            }
        }
        return nil
    }

    static func commandForScript(
        _ name: String,
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> String? {
        guard let script = manifest?.scripts?[name],
              script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return nil
        }
        return packageManager.runCommand(name)
    }

    static func detectedStartupModes(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> [ProjectStartupMode] {
        let preferredNames = ["dev", "dev:mock", "dev:live"]
        let additionalNames = manifest?.nonemptyScriptNames
            .filter { $0.hasPrefix("dev:") && preferredNames.contains($0) == false }
            .sorted() ?? []
        return startupModes(
            scriptNames: preferredNames + additionalNames + ["mock", "start", "serve"],
            packageManager: packageManager,
            manifest: manifest
        )
    }

    private static func detectedMiniAppStartupModes(
        packageManager: ProjectPackageManager,
        manifest: PackageManifest
    ) -> [ProjectStartupMode] {
        let preferredNames = [
            "dev:weapp",
            "dev:mp-weixin",
            "dev:mp",
            "serve:wx"
        ]
        let additionalNames = manifest.nonemptyScriptNames
            .filter { name in
                (name.hasPrefix("dev:weapp:") ||
                    name.hasPrefix("dev:mp-weixin:") ||
                    name.hasPrefix("dev:mp:") ||
                    name.hasPrefix("serve:wx:")) &&
                    preferredNames.contains(name) == false
            }
            .sorted()
        let platformModes = startupModes(
            scriptNames: preferredNames + additionalNames,
            packageManager: packageManager,
            manifest: manifest
        )
        if platformModes.isEmpty == false {
            return platformModes
        }

        return startupModes(
            scriptNames: ["serve", "dev", "start"],
            packageManager: packageManager,
            manifest: manifest
        )
    }

    private static func startupModes(
        scriptNames: [String],
        packageManager: ProjectPackageManager,
        manifest: PackageManifest?
    ) -> [ProjectStartupMode] {
        scriptNames.compactMap { scriptName in
            guard commandForScript(scriptName, packageManager: packageManager, manifest: manifest) != nil else {
                return nil
            }
            return ProjectStartupMode(
                id: scriptName,
                displayName: startupModeDisplayName(scriptName),
                startCommand: packageManager.runCommand(scriptName),
                source: .autoDetected
            )
        }
    }

    private static func startupModeDisplayName(_ scriptName: String) -> String {
        switch scriptName {
        case "dev", "dev:weapp", "dev:mp-weixin", "dev:mp", "serve:wx", "serve":
            return "默认"
        case "dev:mock", "mock":
            return "Mock"
        case "dev:live":
            return "Live"
        case "start":
            return "Start"
        default:
            return scriptName.split(separator: ":").dropFirst().joined(separator: ":")
        }
    }

    static func selectedStartupMode(from startupModes: [ProjectStartupMode]) -> ProjectStartupMode {
        startupModes.first(where: { $0.id == "dev" }) ?? startupModes[0]
    }

    static func detectPackageManager(
        at path: String,
        manifest: PackageManifest?,
        fileManager: FileManager,
        defaultPackageManager: ProjectPackageManager = .pnpm
    ) -> ProjectPackageManager {
        if let rawPackageManager = manifest?.packageManager?.split(separator: "@").first,
           let packageManager = ProjectPackageManager(rawValue: String(rawPackageManager)) {
            return packageManager
        }

        let rootManifest = loadManifest(at: path)
        if let rawPackageManager = rootManifest?.packageManager?.split(separator: "@").first,
           let packageManager = ProjectPackageManager(rawValue: String(rawPackageManager)) {
            return packageManager
        }

        let rootURL = URL(fileURLWithPath: path)
        return ProjectPackageManager.fromLockfile {
            fileManager.fileExists(atPath: rootURL.appendingPathComponent($0).path)
        } ?? defaultPackageManager
    }

    static func loadManifest(at path: String) -> PackageManifest? {
        let packageJSONURL = URL(fileURLWithPath: path).appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: packageJSONURL) else {
            return nil
        }
        return try? JSONDecoder().decode(PackageManifest.self, from: data)
    }

    static func isNextProject(_ manifest: PackageManifest?) -> Bool {
        manifest?.hasDependency(named: "next") == true ||
        manifest?.scriptValues.contains(where: { $0.localizedCaseInsensitiveContains("next ") }) == true
    }

    static func isViteProject(_ manifest: PackageManifest?) -> Bool {
        manifest?.hasDependency(named: "vite") == true ||
        manifest?.scriptValues.contains(where: { $0.localizedCaseInsensitiveContains("vite") }) == true
    }

    private static func miniAppFrameworkName(_ manifest: PackageManifest) -> String {
        if manifest.hasDependency(named: "@tarojs/cli") ||
            manifest.hasDependency(named: "@tarojs/runtime") ||
            manifest.scriptValues.contains(where: { $0.localizedCaseInsensitiveContains("taro build") }) {
            return "Taro"
        }
        if manifest.hasDependency(named: "@dcloudio/uni-app") ||
            manifest.scriptValues.contains(where: { $0.localizedCaseInsensitiveContains("uni -p mp-weixin") }) {
            return "UniApp"
        }
        if manifest.hasDependency(named: "@mpxjs/core") ||
            manifest.hasDependency(named: "@mpxjs/mpx-cli-service") ||
            manifest.scriptValues.contains(where: { $0.localizedCaseInsensitiveContains("mpx-cli-service") }) {
            return "Mpx"
        }
        return "微信小程序"
    }
}
