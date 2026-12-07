import Foundation

nonisolated enum GitDiffIndex {
    static let renameOptions = ["-c", "status.renames=true", "-c", "diff.renames=true"]
    static let statusArguments = renameOptions + [
        "status", "--porcelain=v2", "-z", "-uall", "-M", "--ignore-submodules=none"
    ]

    static func changes(_ data: Data) throws -> [DiffFileChange] {
        var fields = data.split(separator: 0).makeIterator()
        var result: [DiffFileChange] = []
        var indices: [String: Int] = [:]
        while let record = fields.next() {
            // The final field is the raw pathname, including any leading spaces.
            let recordType = record.first
            let fieldCount: Int
            switch recordType {
            case UInt8(ascii: "1"): fieldCount = 8  // ordinary
            case UInt8(ascii: "2"): fieldCount = 9  // renamed or copied
            case UInt8(ascii: "u"): fieldCount = 10 // unmerged
            case UInt8(ascii: "?"): fieldCount = 1  // untracked
            default: throw GitDiffError.invalidOutput
            }
            let parts = record.split(separator: 32, maxSplits: fieldCount, omittingEmptySubsequences: false)
            guard parts.count == fieldCount + 1 else { throw GitDiffError.invalidOutput }
            let path = try pathString(parts[fieldCount])
            let xy = recordType == UInt8(ascii: "?") ? ".?" : String(decoding: parts[1], as: UTF8.self)
            let status: DiffFileStatus
            if recordType == UInt8(ascii: "?") { status = .untracked }
            else if recordType == UInt8(ascii: "u") { status = .conflicted }
            else if xy.contains("R") { status = .renamed }
            else if xy.contains("C") { status = .copied }
            else if xy.contains("D") { status = .deleted }
            else if xy.contains("A") { status = .added }
            else { status = .modified }
            var oldPath: String?
            if recordType == UInt8(ascii: "2") {
                guard let source = fields.next() else { throw GitDiffError.invalidOutput }
                oldPath = try pathString(source)
            }
            if let i = indices[path] {
                // A staged deletion and a new untracked file can occupy the same path.
                guard status == .untracked, result[i].status == .deleted else { throw GitDiffError.invalidOutput }
                result[i].recreatedAfterDeletion = true
                result[i].hasUnstagedChanges = true
            } else {
                indices[path] = result.count
                var file = DiffFileChange(path: path, oldPath: oldPath, status: status,
                                          hasStagedChanges: xy.first != ".", hasUnstagedChanges: xy.last != ".")
                if status == .untracked && path.hasSuffix("/") {
                    file.readOnlyContent = .unsupportedFile
                } else if status != .untracked {
                    let sub = parts[2]
                    if sub.first == UInt8(ascii: "S") || parts[3..<6].contains(where: { $0.elementsEqual("160000".utf8) }) {
                        let pointer = file.hasStagedChanges || status == .deleted || xy.contains("T") || sub.dropFirst().first == UInt8(ascii: "C")
                        let dirty = sub.suffix(2).contains(UInt8(ascii: "M")) || sub.last == UInt8(ascii: "U")
                        file.readOnlyContent = .submodule(pointerChanged: pointer, dirty: dirty)
                    }
                }
                file.countsAvailable = file.readOnlyContent == nil
                result.append(file)
            }
        }
        return result
    }

    struct Counts {
        var added = 0
        var deleted = 0
        var binary = false
    }

    static func counts(_ data: Data) throws -> [String: Counts] {
        var fields = data.split(separator: 0).makeIterator()
        var counts: [String: Counts] = [:]
        while let row = fields.next() {
            let parts = row.split(separator: 9, maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { throw GitDiffError.invalidOutput }
            let path: String
            if parts[2].isEmpty {
                guard fields.next() != nil, let new = fields.next() else { throw GitDiffError.invalidOutput }
                path = try pathString(new)
            } else { path = try pathString(parts[2]) }
            if parts[0].elementsEqual("-".utf8), parts[1].elementsEqual("-".utf8) {
                counts[path] = Counts(binary: true)
            } else {
                guard let a = Int(String(decoding: parts[0], as: UTF8.self)),
                      let d = Int(String(decoding: parts[1], as: UTF8.self)) else { throw GitDiffError.invalidOutput }
                counts[path] = Counts(added: a, deleted: d)
            }
        }
        return counts
    }

    private static func pathString(_ data: Data.SubSequence) throws -> String {
        guard let value = String(data: data, encoding: .utf8), !value.isEmpty else { throw GitDiffError.invalidOutput }
        return value
    }
}
