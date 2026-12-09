import Foundation

/// Stores each project's terminal output snapshot under `<persistence-root>/terminals/<project-id>.log`.
struct ProjectTerminalPersistenceStore: Sendable {
    let directoryURL: URL
    let characterLimit: Int
    private let queue = DispatchQueue(label: "Relay.TerminalPersistence", qos: .utility)

    nonisolated init(
        persistenceRoot: PersistenceRoot = .applicationSupport(),
        characterLimit: Int = AppConfig.Process.terminalOutputLimit
    ) {
        self.directoryURL = persistenceRoot.directoryURL.appendingPathComponent("terminals", isDirectory: true)
        self.characterLimit = characterLimit
    }

    nonisolated init(
        directoryURL: URL,
        characterLimit: Int = AppConfig.Process.terminalOutputLimit
    ) {
        self.directoryURL = directoryURL
        self.characterLimit = characterLimit
    }

    nonisolated func fileURL(for projectID: UUID) -> URL {
        directoryURL.appendingPathComponent("\(projectID.uuidString).log")
    }

    nonisolated func load(for projectID: UUID) throws -> String? {
        try queue.sync {
            try Self.loadSync(from: fileURL(for: projectID), characterLimit: characterLimit)
        }
    }

    nonisolated func save(_ text: String, for projectID: UUID) throws {
        try queue.sync {
            try Self.saveSync(text, to: fileURL(for: projectID), directoryURL: directoryURL, characterLimit: characterLimit)
        }
    }

    nonisolated func saveAsync(
        _ text: String,
        for projectID: UUID,
        onComplete: (@Sendable (Error?) -> Void)? = nil
    ) {
        let directoryURL = directoryURL
        let fileURL = fileURL(for: projectID)
        let characterLimit = characterLimit
        queue.async {
            do {
                try Self.saveSync(text, to: fileURL, directoryURL: directoryURL, characterLimit: characterLimit)
                onComplete?(nil)
            } catch {
                onComplete?(error)
            }
        }
    }

    nonisolated func remove(for projectID: UUID) throws {
        try queue.sync {
            try Self.removeSync(at: fileURL(for: projectID))
        }
    }

    nonisolated func flush() {
        queue.sync {}
    }

    nonisolated static func restoredDisplayText(from savedText: String, divider: String) -> String {
        let separator = savedText.hasSuffix("\n") ? "" : "\n"
        return "\(savedText)\(separator)\(divider)"
    }

    nonisolated private static func loadSync(from url: URL, characterLimit: Int) throws -> String? {
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            guard text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil else {
                return nil
            }
            return String(text.suffix(characterLimit))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    nonisolated private static func saveSync(
        _ text: String,
        to url: URL,
        directoryURL: URL,
        characterLimit: Int
    ) throws {
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil else {
            try removeSync(at: url)
            return
        }

        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let bounded = String(text.suffix(characterLimit))
        guard let data = bounded.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try data.write(to: url, options: .atomic)
    }

    nonisolated private static func removeSync(at url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}
