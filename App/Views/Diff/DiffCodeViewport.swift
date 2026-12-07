import SwiftUI

struct DiffCodeViewport: View {
    let hunks: [DiffHunk]
    let mode: DiffViewMode

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                if mode == .sideBySide {
                    DiffSideBySideTable(hunks: hunks, width: geometry.size.width)
                } else {
                    ScrollView(.horizontal) {
                        DiffUnifiedTable(hunks: hunks, minWidth: geometry.size.width)
                    }
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .background(.background)
        .textSelection(.enabled)
    }
}

private struct DiffHunkHeader: View {
    let hunk: DiffHunk

    var body: some View {
        HStack(spacing: 8) {
            if hunk.comparison != .workingTree {
                Text(AppLocalized(hunk.comparison == .staged ? "diff.staged" : "diff.unstaged")).font(.caption.weight(.medium))
            }
            Text(verbatim: hunk.header).fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
        .foregroundStyle(.secondary)
        .background(.quaternary.opacity(0.6))
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct DiffCodeRow: View {
    let line: DiffLine?
    let old: Bool
    let new: Bool

    private var tint: Color {
        switch line?.kind {
        case .addition: .green
        case .deletion: .red
        default: .clear
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if old { gutter(line?.oldLineNumber) }
            if new { gutter(line?.newLineNumber) }
            Text(verbatim: line?.kind == .addition ? "+" : (line?.kind == .deletion ? "−" : " "))
                .foregroundStyle(.secondary).frame(width: 18)
            if let line {
                Text(attributed(line)).fixedSize(horizontal: true, vertical: false)
                if line.noFinalNewline {
                    Image(systemName: "return").imageScale(.small).foregroundStyle(.secondary)
                        .padding(.leading, 4).help("diff.no_newline")
                }
            }
            Spacer(minLength: 8)
        }
        .frame(height: 20).background(tint.opacity(0.10))
    }

    private func gutter(_ number: Int?) -> some View {
        Text(verbatim: number.map(String.init) ?? "").monospacedDigit().foregroundStyle(.secondary)
            .frame(minWidth: 41, alignment: .trailing)
    }

    private func attributed(_ line: DiffLine) -> AttributedString {
        if line.segments.isEmpty { return AttributedString(line.text) }
        var text = AttributedString()
        for segment in line.segments {
            var span = AttributedString(segment.text)
            if segment.isEmphasized { span.backgroundColor = tint.opacity(0.32) }
            text.append(span)
        }
        return text
    }
}

struct DiffUnifiedTable: View {
    let hunks: [DiffHunk]
    let minWidth: CGFloat

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(hunks) { hunk in
                DiffHunkHeader(hunk: hunk)
                ForEach(hunk.lines) { line in DiffCodeRow(line: line, old: true, new: true) }
            }
        }
        .frame(minWidth: minWidth, alignment: .leading)
    }
}

struct DiffSideBySideTable: View {
    let hunks: [DiffHunk]
    let width: CGFloat

    var body: some View {
        // One vertical viewport and one alignment plan keep rows locked. Each half can pan horizontally.
        HStack(alignment: .top, spacing: 0) {
            column(left: true)
            Divider()
            column(left: false)
        }
    }

    private func column(left: Bool) -> some View {
        let half = max(0, (width - 1) / 2)
        return ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(hunks) { hunk in
                    DiffHunkHeader(hunk: hunk)
                    ForEach(hunk.rows) { row in
                        DiffCodeRow(line: left ? row.left : row.right, old: left, new: !left)
                    }
                }
            }
            .frame(minWidth: half, alignment: .leading)
        }
        .frame(width: half)
    }
}
