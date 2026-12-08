//
//  ADBDeployViewModel.swift
//  Techne
//
//  Created by SlippinDylan on 2026/03/10.
//

import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// 部署状态
enum DeployStatus: Equatable {
    case idle
    case parsingAPK      // 正在解析 APK 信息
    case cleaning        // 正在强力卸载旧版
    case installing      // 正在执行深度安装
    case launching       // 正在强制激活
    case success
    case failure(String)
    
    var description: String {
        switch self {
        case .idle: return AppLocalized("deploy.status.ready")
        case .parsingAPK: return AppLocalized("deploy.status.parsing_apk")
        case .cleaning: return AppLocalized("deploy.status.cleaning")
        case .installing: return AppLocalized("deploy.status.installing")
        case .launching: return AppLocalized("deploy.status.launching")
        case .success: return AppLocalized("deploy.status.success")
        case .failure(let msg): return AppLocalizedFormat("deploy.status.failure", msg)
        }
    }
}

/// 设备信息模型
struct ADBDevice: Sendable {
    let serial: String
    let brand: String
    let model: String
    let androidVersion: String
    let sdkVersion: String
    
    var isConnected: Bool { !serial.isEmpty }
}

/// APK 文件模型
struct APKFile: Sendable {
    let url: URL
    let name: String
    let size: Int64
    let modificationDate: Date
    
    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

@MainActor
@Observable
final class ADBDeployViewModel {
    private(set) var devices: [ADBDevice] = []
    var selectedSerial: String?
    var device: ADBDevice? { devices.first { $0.serial == selectedSerial } }
    private(set) var deviceError: String?
    private(set) var apkSelectionError: String?
    private(set) var selectedAPK: APKFile?
    private(set) var status: DeployStatus = .idle
    var terminalOutput = ""
    private var pollingTask: Task<Void, Never>?
    private let environment: [String: String]
    private let loginShellEnvironment: () async -> [String: String]
    private var cachedShellEnvironment: [String: String]?

    private let log: LogService

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        log: LogService = .shared,
        loginShellEnvironment: (() async -> [String: String])? = nil
    ) {
        self.log = log
        self.environment = environment
        self.loginShellEnvironment = loginShellEnvironment ?? { await Self.resolveLoginShellEnvironment(baseEnvironment: environment) }
    }

    isolated deinit { pollingTask?.cancel() }

    var isDeploying: Bool {
        switch status {
        case .idle, .failure, .success: false
        default: true
        }
    }

    func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.updateDeviceInfo()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func updateDeviceInfo() async {
        do {
            let adb = try await adbURL()
            let listing = try await run(adb, ["devices"])
            try Task.checkCancellation()
            var found: [ADBDevice] = []
            var errors: [String] = []
            for line in listing.split(whereSeparator: \.isNewline) {
                let fields = line.split(whereSeparator: \.isWhitespace)
                guard fields.count == 2, fields[1] == "device" else { continue }
                let serial = String(fields[0])
                var props: [String: String] = [:]
                do {
                    try Task.checkCancellation()
                    let output = try await run(adb, ["-s", serial, "shell", "getprop"])
                    for line in output.components(separatedBy: .newlines) {
                        let parts = line.components(separatedBy: "]: [")
                        if parts.count == 2, line.hasPrefix("["), line.hasSuffix("]") {
                            props[String(parts[0].dropFirst())] = String(parts[1].dropLast())
                        }
                    }
                } catch is CancellationError { return }
                catch { errors.append(error.localizedDescription) }
                found.append(ADBDevice(serial: serial, brand: props["ro.product.brand"] ?? "",
                                       model: props["ro.product.model"] ?? "", androidVersion: props["ro.build.version.release"] ?? "",
                                       sdkVersion: props["ro.build.version.sdk"] ?? ""))
            }
            guard !Task.isCancelled else { return }
            devices = found
            if !isDeploying {
                reconcileSelectedSerial()
            }
            deviceError = errors.isEmpty ? nil : errors.joined(separator: "\n")
        } catch {
            guard !Task.isCancelled else { return }
            devices = []
            if !isDeploying {
                reconcileSelectedSerial()
            }
            deviceError = error.localizedDescription
        }
    }

    private func reconcileSelectedSerial() {
        if devices.count == 1 {
            selectedSerial = devices[0].serial
        } else if !devices.contains(where: { $0.serial == selectedSerial }) {
            selectedSerial = nil
        }
    }

    func selectAPK() {
        guard !isDeploying else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType.init(filenameExtension: "apk")!]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        
        if panel.runModal() == .OK, let url = panel.url {
            selectAPKFile(at: url)
        }
    }

    func beginAPKDrop() {
        guard !isDeploying else { return }
        selectedAPK = nil
        apkSelectionError = nil
        status = .idle
    }

    func receiveAPK(_ result: Result<URL, Error>) {
        guard !isDeploying else { return }
        beginAPKDrop()
        do {
            let url = try result.get()
            guard url.isFileURL, url.pathExtension.lowercased() == "apk" else {
                apkSelectionError = AppLocalized("deploy.choose_apk")
                return
            }
            let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard metadata.isRegularFile == true, let size = metadata.fileSize, let date = metadata.contentModificationDate else {
                throw CocoaError(.fileReadUnknown)
            }
            let file = try FileHandle(forReadingFrom: url)
            try file.close()
            selectedAPK = APKFile(url: url, name: url.lastPathComponent, size: Int64(size), modificationDate: date)
        } catch {
            apkSelectionError = AppLocalizedFormat("deploy.read_apk_failed", error.localizedDescription)
        }
    }

    func selectAPKFile(at url: URL) {
        receiveAPK(.success(url))
    }

    func deploy(clearingData: Bool = false) async {
        guard !isDeploying, let apk = selectedAPK, let serial = device?.serial else { return }
        status = .parsingAPK
        terminalOutput = AppLocalized("terminal.adb.deployment_started")
        log.info(AppLocalizedFormat("log.adb.deployment_started", apk.name))
        do {
            let adb = try await adbURL()
            let target = ["-s", serial]
            let package = try await detectPackageName(at: apk.url)
            terminalOutput += AppLocalizedFormat("terminal.adb.package_name_found", package)
            let before = try await updateTime(adb: adb, serial: serial, package: package)
            if clearingData {
                let installed = try await run(adb, target + ["shell", "pm", "list", "packages", package])
                if installed.split(whereSeparator: \.isNewline).contains("package:" + package) {
                    status = .cleaning
                    terminalOutput += AppLocalized("terminal.adb.uninstalling")
                    let output = try await run(adb, target + ["uninstall", package])
                    terminalOutput += output
                    guard Self.didSucceed(output) else { throw failure(AppLocalized("error.adb.uninstall_failed")) }
                }
            }
            status = .installing
            terminalOutput += AppLocalized("terminal.adb.installing")
            let install = try await run(adb, target + ["install", "-r", "-d", "-t", apk.url.path])
            terminalOutput += install
            guard Self.didSucceed(install) else { throw failure(AppLocalized("error.adb.install_failed")) }

            let paths = try await run(adb, target + ["shell", "pm", "path", package])
            guard paths.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("package:/") && $0.hasSuffix(".apk") }) else {
                throw failure(AppLocalized("error.adb.install_not_applied"))
            }
            guard let after = try await updateTime(adb: adb, serial: serial, package: package),
                  clearingData || before != after else {
                throw failure(AppLocalized("error.adb.install_not_applied"))
            }
            terminalOutput += AppLocalizedFormat("terminal.adb.install_verified", after)
            terminalOutput += paths
            status = .launching
            terminalOutput += AppLocalized("terminal.adb.launching")
            let launched = try await run(adb, target + ["shell", "monkey", "-p", package, "-c", "android.intent.category.LAUNCHER", "1"])
            terminalOutput += launched
            status = .success
            log.success(AppLocalizedFormat("log.adb.deployment_succeeded", apk.name))
        } catch {
            status = .failure(error.localizedDescription)
            terminalOutput += AppLocalizedFormat("terminal.adb.fatal_error", error.localizedDescription)
            log.error(AppLocalizedFormat("log.adb.deployment_failed", error.localizedDescription))
        }
        reconcileSelectedSerial()
    }

    func clearTerminal() { terminalOutput = "" }

    private func updateTime(adb: URL, serial: String, package: String) async throws -> String? {
        let output = try await run(adb, ["-s", serial, "shell", "dumpsys", "package", package])
        let prefix = "lastUpdateTime="
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(prefix), trimmed.count > prefix.count { return String(trimmed.dropFirst(prefix.count)) }
        }
        return nil
    }

    private static func didSucceed(_ output: String) -> Bool {
        output.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == "Success" }
    }

    private func detectPackageName(at apk: URL) async throws -> String {
        var errors: [String] = []
        for name in ["aapt2", "aapt"] {
            guard let tool = await findTool(name) else { continue }
            do {
                let output = try await run(tool, ["dump", name == "aapt2" ? "packagename" : "badging", apk.path])
                let raw: String
                if name == "aapt2" {
                    raw = output.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    let prefix = "package: name='"
                    let line = output.split(whereSeparator: \.isNewline).first { $0.hasPrefix(prefix) }
                    raw = line.flatMap { $0.dropFirst(prefix.count).split(separator: "'").first }.map(String.init) ?? ""
                }
                if let package = Self.sanitizePackageName(raw) { return package }
                errors.append(AppLocalized("error.adb.invalid_package"))
            } catch { errors.append(error.localizedDescription) }
        }
        throw failure(errors.isEmpty ? AppLocalized("error.adb.build_tools_not_found") : errors.joined(separator: "\n"))
    }

    static func sanitizePackageName(_ name: String) -> String? {
        name.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+/) == nil ? nil : name
    }

    func resolvedToolURL(named name: String) async -> URL? {
        await findTool(name)
    }

    private func adbURL() async throws -> URL {
        guard let url = await findTool("adb") else { throw failure(AppLocalized("error.adb.not_found")) }
        return url
    }

    private func findTool(_ name: String) async -> URL? {
        if let url = Self.findTool(name, in: environment, includeSystemFallbacks: false) {
            return url
        }
        let shellEnv = await resolveShellEnvironmentIfNeeded()
        return Self.findTool(name, in: effectiveEnvironment(merging: shellEnv), includeSystemFallbacks: true)
    }

    private func resolveShellEnvironmentIfNeeded() async -> [String: String] {
        if let cachedShellEnvironment { return cachedShellEnvironment }
        let resolved = await loginShellEnvironment()
        guard !Task.isCancelled else { return [:] }
        cachedShellEnvironment = resolved
        return resolved
    }

    private func effectiveEnvironment(merging shellEnv: [String: String]) -> [String: String] {
        guard !shellEnv.isEmpty else { return environment }
        var merged = shellEnv
        for (key, value) in environment where !value.isEmpty && key != "PATH" {
            merged[key] = value
        }
        if let combinedPath = Self.mergedPATH(primary: environment["PATH"], secondary: shellEnv["PATH"]) {
            merged["PATH"] = combinedPath
        }
        return merged
    }

    private static func mergedPATH(primary: String?, secondary: String?) -> String? {
        var seen = Set<String>()
        var combined: [String] = []
        for raw in [primary, secondary].compactMap({ $0 }) {
            for component in raw.split(separator: ":").map(String.init) where !component.isEmpty && seen.insert(component).inserted {
                combined.append(component)
            }
        }
        return combined.isEmpty ? nil : combined.joined(separator: ":")
    }

    private static func findTool(_ name: String, in env: [String: String], includeSystemFallbacks: Bool) -> URL? {
        let fm = FileManager.default
        var sdkRoots = [env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"]]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if includeSystemFallbacks {
            sdkRoots.append(fm.homeDirectoryForCurrentUser.appending(path: "Library/Android/sdk").path)
        }
        var directories = (env["PATH"] ?? "").components(separatedBy: ":").filter { $0.hasPrefix("/") }
        for root in sdkRoots {
            let sdk = URL(fileURLWithPath: root)
            if name == "adb" {
                directories.append(sdk.appending(path: "platform-tools").path)
            } else {
                let builds = sdk.appending(path: "build-tools")
                let versions = (try? fm.contentsOfDirectory(atPath: builds.path)) ?? []
                for version in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
                    directories.append(builds.appending(path: version).path)
                }
            }
        }
        if includeSystemFallbacks {
            directories += ["/opt/homebrew/bin", "/usr/local/bin"]
        }
        return directories.lazy.map { URL(fileURLWithPath: $0).appending(path: name) }
            .first { fm.isExecutableFile(atPath: $0.path) }
    }

    private static func resolveLoginShellEnvironment(baseEnvironment: [String: String]) async -> [String: String] {
        let marker = "__TECHNE_ADB_ENV__"
        // Avoid POSIX parameter expansion so zsh, bash, and fish all execute cleanly.
        let script = "/usr/bin/printf '\(marker)\\0'; /usr/bin/env -0"
        let process = Process()
        process.executableURL = ShellExecutionEnvironment.shellURL(environment: baseEnvironment)
        process.arguments = ShellExecutionEnvironment.arguments(for: script)
        process.environment = baseEnvironment
        process.standardInput = FileHandle.nullDevice
        guard let result = try? await ProcessUtils.runAndCapture(process), result.terminationStatus == 0 else {
            return [:]
        }
        let markerData = Data((marker + "\0").utf8)
        guard let range = result.standardOutput.range(of: markerData, options: .backwards) else {
            return [:]
        }
        let targetKeys: Set<String> = ["ANDROID_HOME", "ANDROID_SDK_ROOT", "PATH"]
        var env: [String: String] = [:]
        for record in result.standardOutput[range.upperBound...].split(separator: 0, omittingEmptySubsequences: true) {
            let line = String(decoding: record, as: UTF8.self)
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals])
            let value = String(line[line.index(after: equals)...])
            if targetKeys.contains(key), !value.isEmpty {
                env[key] = value
            }
        }
        return env
    }

    private func run(_ executable: URL, _ arguments: [String]) async throws -> String {
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        task.environment = effectiveEnvironment(merging: cachedShellEnvironment ?? [:])
        let result = try await ProcessUtils.runAndCapture(task)
        let output = String(decoding: result.standardOutput, as: UTF8.self)
        guard result.terminationStatus == 0 else {
            let diagnostic = String(decoding: result.standardError, as: UTF8.self) + output
            throw failure(AppLocalizedFormat("error.adb.command_failed", executable.lastPathComponent, result.terminationStatus, diagnostic))
        }
        return output
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "ADBDeploy", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
