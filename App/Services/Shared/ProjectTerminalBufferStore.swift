import Foundation
import Observation

/// Lives with one managed project's runtime and is excluded from its persisted snapshot.
@MainActor
@Observable
final class ProjectTerminalBufferStore {
    struct Position: Equatable {
        let generation = UUID()
        var trimmedUTF16 = 0
    }

    private(set) var position = Position()
    private(set) var text = ""
    private(set) var hasOutput = false
    @ObservationIgnored private var characterCount = 0
    @ObservationIgnored var onDidChange: (() -> Void)?
    private let limit: Int

    nonisolated init(limit: Int = AppConfig.Process.terminalOutputLimit) {
        self.limit = limit
    }

    func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        // Graphemes at the join can combine, even when each chunk is valid UTF-8.
        if let last = text.last {
            characterCount += (String(last) + chunk).count - 1
        } else {
            characterCount = chunk.count
        }
        text.append(chunk)
        let overflow = characterCount - limit
        if overflow > 0 {
            let end = text.index(text.startIndex, offsetBy: overflow)
            position.trimmedUTF16 += text[..<end].utf16.count
            text.removeSubrange(..<end)
            characterCount = limit
        }
        if chunk.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil {
            if !hasOutput || overflow > 0 && chunk.count >= limit { updateVisibility() }
        } else if overflow > 0 && hasOutput {
            updateVisibility()
        }
        onDidChange?()
    }

    func replace(with value: String, notify: Bool = true) {
        position = Position()
        text = String(value.suffix(limit))
        characterCount = text.count
        updateVisibility()
        if notify {
            onDidChange?()
        }
    }

    private func updateVisibility() {
        let visible = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted) != nil
        if hasOutput != visible { hasOutput = visible }
    }
}
