import Foundation
import os

nonisolated final class StartupOutputInterpreter: Sendable {
    typealias Output = (events: [ProjectStartupEvent], visibleOutput: String, logMessages: [String])
    private struct Pending {
        var control = ""
        var logLine = LogLine()
    }
    private let pending = OSAllocatedUnfairLock(initialState: Pending())

    // The preview and the keyword overlap are independent: a match may arrive far beyond the preview.
    private struct LogLine {
        private static let keywords = ["error", "warn", "failed", "✓", "✗", "listening", "ready", "started"]
        private static let overlap = (keywords + ProjectStartupCoordinator.startPhaseMessagePrefixes)
            .reduce(0) { max($0, $1.utf8.count - 1) }
        private static let previewByteLimit = 8192
        var preview = ""
        var matchTail = ""
        private var previewComplete = false
        private(set) var matched = false

        mutating func append(_ part: Substring) {
            guard !part.isEmpty else { return }
            if !previewComplete {
                // A single grapheme can contain arbitrarily many combining scalars.
                var remaining = Self.previewByteLimit - preview.utf8.count
                for scalar in part.unicodeScalars {
                    remaining -= scalar.utf8.count
                    if remaining < 0 { previewComplete = true; break }
                    preview.unicodeScalars.append(scalar)
                }
                if preview.count > 500 {
                    preview = String(preview.prefix(500))
                    previewComplete = true
                }
            }
            guard !matched else { return }
            let window = matchTail + part
            let lowercase = window.lowercased()
            matched = Self.keywords.contains(where: lowercase.contains) || ProjectStartupCoordinator.containsStartPhaseMessage(window)
            matchTail = matched ? "" : String(decoding: window.utf8.suffix(Self.overlap), as: UTF8.self)
        }

        mutating func finish(into messages: inout [String]) {
            if matched { messages.append(preview) }
            self = LogLine()
        }
    }

    var bufferedByteCount: Int {
        pending.withLock { $0.control.utf8.count + $0.logLine.preview.utf8.count + $0.logLine.matchTail.utf8.count }
    }

    func consume(_ chunk: String) -> Output {
        pending.withLock { state in
            var events = [ProjectStartupEvent]()
            var visible = ""
            var messages: [String] = []
            let marker = ProjectStartupCoordinator.controlSignalPrefix
            let text = state.control + chunk
            var remainder = text[...]
            while let newline = remainder.firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) {
                let line = remainder[..<newline]
                if let range = line.range(of: marker), let event = ProjectStartupCoordinator.event(forControlLine: String(line[range.lowerBound...])) {
                    visible += line[..<range.lowerBound]
                    state.logLine.append(line[..<range.lowerBound])
                    events.append(event)
                } else {
                    visible += remainder[...newline]
                    state.logLine.append(line)
                }
                state.logLine.finish(into: &messages)
                remainder = remainder[remainder.index(after: newline)...]
            }

            // Deliver partial progress lines now. Only a possible control marker must wait.
            if let range = remainder.range(of: marker, options: .backwards),
               remainder[range.lowerBound...].utf8.count <= marker.utf8.count + "install-completed\r".utf8.count {
                visible += remainder[..<range.lowerBound]
                state.logLine.append(remainder[..<range.lowerBound])
                state.control = String(remainder[range.lowerBound...])
            } else {
                let suffix = remainder.suffix(marker.count - 1)
                let prefixStart = suffix.indices.first { marker.hasPrefix(suffix[$0...]) } ?? remainder.endIndex
                visible += remainder[..<prefixStart]
                state.logLine.append(remainder[..<prefixStart])
                state.control = String(remainder[prefixStart...])
            }
            return (events, visible, messages)
        }
    }

    func flush() -> Output {
        pending.withLock { state in
            let event = ProjectStartupCoordinator.event(forControlLine: state.control)
            let visible: String
            if case nil = event { visible = state.control } else { visible = "" }
            state.logLine.append(visible[...])
            var messages: [String] = []
            state.logLine.finish(into: &messages)
            state.control = ""
            return (event.map { [$0] } ?? [], visible, messages)
        }
    }
}
