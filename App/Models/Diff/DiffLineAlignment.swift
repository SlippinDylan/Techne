import Foundation

nonisolated enum DiffLineAlignment {
    static func hunk(id: Int, header: String, comparison: DiffHunk.Comparison, lines input: [DiffLine]) -> DiffHunk {
        var lines = input
        var rows: [DiffSideBySideRow] = []
        var index = 0
        while index < lines.count {
            if lines[index].kind == .context {
                rows.append(.init(id: rows.count, left: lines[index], right: lines[index]))
                index += 1
                continue
            }
            let start = index
            while index < lines.count && lines[index].kind == .deletion { index += 1 }
            let middle = index
            while index < lines.count && lines[index].kind == .addition { index += 1 }
            for offset in 0..<max(middle - start, index - middle) {
                let left = start + offset
                let right = middle + offset
                if left < middle, right < index, index - start <= 40 {
                    let segments = highlights(old: lines[left].text, new: lines[right].text)
                    lines[left].segments = segments.old
                    lines[right].segments = segments.new
                }
                rows.append(.init(id: rows.count, left: left < middle ? lines[left] : nil,
                                  right: right < index ? lines[right] : nil))
            }
        }
        return .init(id: id, header: header, comparison: comparison, lines: lines, rows: rows)
    }

    private static func highlights(old: String, new: String) -> (old: [DiffInlineSegment], new: [DiffInlineSegment]) {
        guard old.prefix(501).count <= 500, new.prefix(501).count <= 500 else { return ([], []) }
        let before = Array(old), after = Array(new)
        let edits = after.difference(from: before)
        var removed = Set<Int>(), inserted = Set<Int>()
        for edit in edits {
            switch edit {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return (segments(before, marked: removed), segments(after, marked: inserted))
    }

    private static func segments(_ characters: [Character], marked: Set<Int>) -> [DiffInlineSegment] {
        var result: [DiffInlineSegment] = []
        var start = 0
        while start < characters.count {
            let emphasized = marked.contains(start)
            var end = start + 1
            while end < characters.count && marked.contains(end) == emphasized { end += 1 }
            result.append(.init(text: String(characters[start..<end]), isEmphasized: emphasized))
            start = end
        }
        return result
    }
}
