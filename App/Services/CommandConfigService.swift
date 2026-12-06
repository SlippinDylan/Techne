//
//  CommandConfigService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation
import Observation

/// 命令配置管理服务
@MainActor
@Observable
final class CommandConfigService {
    private(set) var configs: [CommandConfig] = []

    private(set) var persistenceError: ProjectServiceError?
    private(set) var recoveryError: ProjectServiceError?
    private let persistenceService: PersistenceService<CommandConfig>

    var loadOrRecoveryError: ProjectServiceError? { recoveryError ?? persistenceService.loadError }

    // The pre-import bytes also serve as the durable marker until both files are settled.
    private var pendingBackup: URL { persistenceService.storageURL.appendingPathExtension("before-import.pending") }

    @discardableResult
    private func requireRecovery(_ details: String? = nil) -> ProjectServiceError {
        let guidance = AppLocalizedFormat("error.backup.recovery_pending", pendingBackup.path, persistenceService.storageURL.path)
        let error = ProjectServiceError.persistenceFailed([details, guidance].compactMap { $0 }.joined(separator: "\n"))
        persistenceError = error
        recoveryError = error
        AppLogError(error.localizedDescription)
        return error
    }

    init(
        persistenceService: PersistenceService<CommandConfig> = PersistenceService(filename: "commandconfigs.json")
    ) {
        self.persistenceService = persistenceService
        do {
            _ = try FileManager.default.attributesOfItem(atPath: pendingBackup.path)
            requireRecovery()
            return
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // No unfinished import.
        } catch {
            requireRecovery(error.localizedDescription)
            return
        }
        do {
            configs = try persistenceService.load()
        } catch {
            persistenceError = error
            AppLogError(error.localizedDescription)
        }
    }

    // MARK: - Config Management

    func addConfig(_ config: CommandConfig) -> Result<CommandConfig, ProjectServiceError> {
        // 验证配置
        if let error = validateConfig(config) {
            return .failure(error)
        }

        // 检查名称是否已存在
        if configs.contains(where: { $0.name == config.name }) {
            return .failure(.invalidConfiguration(AppLocalizedFormat("error.command_configuration.name_exists", config.name)))
        }

        return persist(configs + [config]).map { config }
    }

    func updateConfig(_ config: CommandConfig) -> Result<Void, ProjectServiceError> {
        // 验证配置
        if let error = validateConfig(config) {
            return .failure(error)
        }

        if let index = configs.firstIndex(where: { $0.id == config.id }) {
            var updated = configs
            updated[index] = config
            return persist(updated)
        }

        return .failure(.invalidConfiguration(AppLocalized("error.command_configuration.not_found")))
    }

    // MARK: - Validation

    /// 验证配置是否有效
    /// - Parameter config: 要验证的配置
    /// - Returns: 如果配置无效，返回错误；否则返回 nil
    private func validateConfig(_ config: CommandConfig) -> ProjectServiceError? {
        // 验证名称
        if config.name.trimmingCharacters(in: .whitespaces).isEmpty {
            return .invalidConfiguration(AppLocalized("error.command_configuration.name_required"))
        }

        // 验证启动命令
        if config.startCommand.trimmingCharacters(in: .whitespaces).isEmpty {
            return .invalidConfiguration(AppLocalized("error.command_configuration.start_command_required"))
        }

        // 验证所有命令字段的安全性
        let allCommands = [
            config.startCommand,
            config.buildCommand,
            config.cleanCommand,
            config.discardChangesCommand,
            config.installCommand,
            config.stopCommand
        ]

        // 危险命令模式
        let dangerousPatterns = [
            "rm -rf /",
            "sudo rm",
            ":(){ :|:& };:",  // Fork bomb
            "mkfs",
            "dd if=/dev/zero",
            ">/dev/",
            "curl.*|.*sh",  // 下载并执行脚本
            "wget.*|.*sh"
        ]

        for command in allCommands {
            guard !command.isEmpty else { continue }

            for pattern in dangerousPatterns {
                if command.contains(pattern) {
                    return .invalidConfiguration(AppLocalizedFormat("error.command_configuration.unsafe_command", pattern))
                }
            }
        }

        return nil
    }

    @discardableResult
    func removeConfig(_ config: CommandConfig) -> Result<Void, ProjectServiceError> {
        persist(configs.filter { $0.id != config.id })
    }

    func getConfig(by id: UUID) -> CommandConfig? {
        configs.first { $0.id == id }
    }

    func applyImportedConfigs(
        _ proposed: [CommandConfig], projectsChanged: Bool,
        saveProjects: () throws(ProjectServiceError) -> Void
    ) throws(ProjectServiceError) {
        if let error = loadOrRecoveryError { throw error }
        guard ProjectPersistenceMigration.configsChanged(from: configs, to: proposed) else {
            try saveProjects()
            return
        }
        guard projectsChanged else {
            try persist(proposed).get()
            return
        }

        let url = persistenceService.storageURL
        let backup = pendingBackup
        do {
            let previous: Data
            do { previous = try Data(contentsOf: url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                previous = try JSONEncoder().encode(configs)
            }
            try previous.write(to: backup, options: .withoutOverwriting)
        } catch {
            throw .persistenceFailed(error.localizedDescription)
        }

        // Publish the new configuration only after both atomic writes succeed.
        if case .failure(let error) = persistenceService.save(proposed) {
            persistenceError = error
            AppLogError(error.localizedDescription)
            try finishImport(after: error)
            throw error
        }
        persistenceError = nil
        do {
            try saveProjects()
        } catch let projectError {
            do { try Data(contentsOf: backup).write(to: url, options: .atomic) }
            catch let rollbackError {
                let failure = ProjectServiceError.persistenceFailed(AppLocalizedFormat(
                    "error.backup.rollback_failed", projectError.localizedDescription, rollbackError.localizedDescription,
                    backup.path, url.path
                ))
                persistenceError = failure
                recoveryError = failure
                AppLogError(failure.localizedDescription)
                throw failure
            }
            try finishImport(after: projectError)
            throw projectError
        }
        configs = proposed
        try finishImport()
        persistenceError = nil
    }

    private func finishImport(after failure: ProjectServiceError? = nil) throws(ProjectServiceError) {
        do { try FileManager.default.removeItem(at: pendingBackup) }
        catch {
            let details = [failure?.localizedDescription, error.localizedDescription].compactMap { $0 }.joined(separator: "\n")
            throw requireRecovery(details)
        }
    }

    @discardableResult
    private func persist(_ proposed: [CommandConfig]) -> Result<Void, ProjectServiceError> {
        if let recoveryError { return .failure(recoveryError) }
        let result = persistenceService.save(proposed)
        switch result {
        case .success:
            configs = proposed
            persistenceError = nil
        case .failure(let error):
            persistenceError = error
            AppLogError(error.localizedDescription)
        }
        return result
    }
}
