//
//  PersistenceService.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import Foundation

/// 持久化根目录策略。
/// 默认使用 ~/Library/Application Support/<bundle-id>/，测试场景可显式注入隔离目录。
struct PersistenceRoot: Sendable {
    let directoryURL: URL

    nonisolated static func applicationSupport(
        fileManager: FileManager = .default,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        fallbackBundleIdentifier: String = "studio.slippindylan.Techne"
    ) -> PersistenceRoot {
        let resolvedBundleIdentifier = bundleIdentifier ?? fallbackBundleIdentifier
        let directoryURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(resolvedBundleIdentifier, isDirectory: true)
        return PersistenceRoot(directoryURL: directoryURL)
    }

    nonisolated static func custom(_ directoryURL: URL) -> PersistenceRoot {
        PersistenceRoot(directoryURL: directoryURL)
    }
}

/// 预览场景的临时持久化租约。
/// 生命周期结束时自动清理隔离目录，避免测试和 Preview 累积垃圾目录。
@MainActor
final class PreviewPersistenceSession {
    let persistenceRoot: PersistenceRoot

    init(
        fileManager: FileManager = .default,
        sessionID: String = ProcessInfo.processInfo.globallyUniqueString
    ) {
        let directoryURL = fileManager.temporaryDirectory
            .appendingPathComponent("Techne/Previews", isDirectory: true)
            .appendingPathComponent(sessionID, isDirectory: true)

        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        self.persistenceRoot = .custom(directoryURL)
    }

    deinit {
        try? FileManager.default.removeItem(at: persistenceRoot.directoryURL)
    }
}

/// 通用持久化服务
/// 数据存放在 ~/Library/Application Support/<bundle-id>/
@MainActor
final class PersistenceService<T: Codable & Identifiable> {
    private(set) var loadError: ProjectServiceError?
    let storageURL: URL

    init(filename: String, root: PersistenceRoot = .applicationSupport()) {
        self.storageURL = root.directoryURL.appendingPathComponent(filename)
    }

    func load() throws(ProjectServiceError) -> [T] {
        do {
            let data = try Data(contentsOf: storageURL)
            let items = try JSONDecoder().decode([T].self, from: data)
            guard Set(items.map(\.id)).count == items.count else { throw CocoaError(.fileReadCorruptFile) }
            loadError = nil
            return items
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            if let loadError { throw loadError }
            do {
                try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            } catch {
                let failure = ProjectServiceError.persistenceFailed(error.localizedDescription)
                loadError = failure
                throw failure
            }
            return []
        } catch {
            let backupURL = storageURL.appendingPathExtension("corrupt.\(Date().timeIntervalSince1970)")
            var detail = "\(storageURL.path): \(error.localizedDescription)"
            do {
                // Keep the original in place so a subsequent launch also detects the failure.
                let attributes = try FileManager.default.attributesOfItem(atPath: storageURL.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadUnknown) }
                try FileManager.default.copyItem(at: storageURL, to: backupURL)
                detail += "\n\(backupURL.path)"
            } catch {
                detail += "\n\(error.localizedDescription)"
            }
            let failure = ProjectServiceError.persistenceFailed(detail)
            loadError = failure
            throw failure
        }
    }

    func save(_ items: [T]) -> Result<Void, ProjectServiceError> {
        if let loadError { return .failure(loadError) }
        return Self.write(items, to: storageURL)
    }

    nonisolated static func write(_ items: [T], to storageURL: URL) -> Result<Void, ProjectServiceError> {
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(items)
            // Foundation can expose a zero-byte destination during its first atomic write.
            // Publish a completed sibling by rename so concurrent readers never decode that placeholder.
            if !FileManager.default.fileExists(atPath: storageURL.path) {
                let staged = storageURL.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
                defer { try? FileManager.default.removeItem(at: staged) }
                try data.write(to: staged, options: .atomic)
                do {
                    try FileManager.default.moveItem(at: staged, to: storageURL)
                    return .success(())
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    // A concurrent first save won publication. Replace it using the usual atomic path.
                }
            }
            try data.write(to: storageURL, options: .atomic)
            return .success(())
        } catch {
            return .failure(.persistenceFailed(error.localizedDescription))
        }
    }
}
