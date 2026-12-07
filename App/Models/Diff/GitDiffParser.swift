import Foundation

nonisolated enum GitDiffParser {
    static let byteLimit = 512 * 1024
    static let lineLimit = 5_000

    // Paths come from NUL-delimited status/numstat, never from the quoted patch headers.
    static func parse(_ data: Data, comparison: DiffHunk.Comparison = .workingTree,
                      startingID: Int = 0, rename: (from: String, to: String)? = nil) throws -> DiffFileContent {
        guard data.count <= byteLimit else { return .oversized(byteCount: data.count, lineCount: nil) }
        var hunks: [DiffHunk] = []
        var lines: [DiffLine] = []
        var header: String?
        var old = 0, new = 0, count = 0

        func finish() {
            guard let header else { return }
            hunks.append(DiffLineAlignment.hunk(id: startingID + hunks.count, header: header,
                                                comparison: comparison, lines: lines))
            lines.removeAll(keepingCapacity: true)
        }

        var records = data.split(separator: 10, omittingEmptySubsequences: false)
        if data.last == 10 { records.removeLast() }
        for raw in records {
            let line = String(decoding: raw, as: UTF8.self)
            if line.hasPrefix("diff --git ") {
                finish()
                header = nil
            } else if header == nil, let rename, line.hasPrefix("rename from ") || line.hasPrefix("rename to ") {
                let from = line.hasPrefix("rename from ")
                let name = try metadataPath(raw.dropFirst(from ? 12 : 10))
                guard name == (from ? rename.from : rename.to) else { throw GitDiffError.changed }
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                return .binary
            } else if line.hasPrefix("@@ ") {
                finish()
                let ranges = line.split(separator: " ", maxSplits: 3)
                guard ranges.count == 4, let a = start(ranges[1], prefix: "-"),
                      let b = start(ranges[2], prefix: "+"), ranges[3].hasPrefix("@@") else { throw GitDiffError.invalidOutput }
                old = a
                new = b
                header = line
            } else if header != nil {
                if line.hasPrefix("\\ No newline at end of file") {
                    if !lines.isEmpty { lines[lines.count - 1].noFinalNewline = true }
                    continue
                }
                let kind: DiffLine.Kind
                switch raw.first {
                case nil, 32: kind = .context
                case 43: kind = .addition
                case 45: kind = .deletion
                default: throw GitDiffError.invalidOutput
                }
                count += 1
                guard count <= lineLimit else { return .oversized(byteCount: data.count, lineCount: count) }
                lines.append(.init(id: lines.count, kind: kind, oldLineNumber: kind == .addition ? nil : old,
                                   newLineNumber: kind == .deletion ? nil : new, text: String(decoding: raw.dropFirst(), as: UTF8.self)))
                if kind != .addition { old += 1 }
                if kind != .deletion { new += 1 }
            }
        }
        finish()
        return hunks.isEmpty ? .empty : .text(hunks)
    }

    // Git quotes control characters and non-ASCII bytes in extended rename headers.
    private static func metadataPath(_ field: Data.SubSequence) throws -> String {
        if field.first != 34 { return String(decoding: field, as: UTF8.self) }
        guard field.count >= 2, field.last == 34 else { throw GitDiffError.invalidOutput }
        let escapes: [UInt8: UInt8] = [97: 7, 98: 8, 116: 9, 110: 10, 118: 11, 102: 12, 114: 13, 34: 34, 92: 92]
        var bytes: [UInt8] = []
        var it = field.dropFirst().dropLast().makeIterator()
        while let byte = it.next() {
            if byte != 92 { bytes.append(byte); continue }
            guard let escaped = it.next() else { throw GitDiffError.invalidOutput }
            if let value = escapes[escaped] { bytes.append(value); continue }
            guard (48...51).contains(escaped), let b = it.next(), let c = it.next(),
                  (48...55).contains(b), (48...55).contains(c) else { throw GitDiffError.invalidOutput }
            bytes.append((escaped - 48) * 64 + (b - 48) * 8 + (c - 48))
        }
        guard let path = String(bytes: bytes, encoding: .utf8) else { throw GitDiffError.invalidOutput }
        return path
    }

    private static func start(_ field: Substring, prefix: Character) -> Int? {
        guard field.first == prefix else { return nil }
        return Int(field.dropFirst().prefix(while: { $0 != "," }))
    }

    static func untracked(_ data: Data) -> DiffFileContent {
        if data.prefix(8192).contains(0) { return .binary }
        guard data.count <= byteLimit else { return .oversized(byteCount: data.count, lineCount: nil) }
        guard !data.isEmpty else { return .empty }
        var parts = data.split(separator: 10, omittingEmptySubsequences: false)
        if data.last == 10 { parts.removeLast() }
        guard parts.count <= lineLimit else { return .oversized(byteCount: data.count, lineCount: parts.count) }
        var lines = parts.enumerated().map { index, part in
            DiffLine(id: index, kind: .addition, oldLineNumber: nil, newLineNumber: index + 1,
                     text: String(decoding: part, as: UTF8.self))
        }
        lines[lines.count - 1].noFinalNewline = data.last != 10
        return .text([DiffLineAlignment.hunk(id: 0, header: "@@ -0,0 +1,\(lines.count) @@", comparison: .workingTree, lines: lines)])
    }
}
