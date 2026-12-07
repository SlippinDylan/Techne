import AppKit
import SwiftUI

struct DiffCodeViewport: View {
    let hunks: [DiffHunk]
    let mode: DiffViewMode
    @AppStorage("diff.splitRatio") private var splitRatio: Double = 0.5

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                if mode == .sideBySide {
                    DiffSideBySideTable(hunks: hunks, width: geometry.size.width, splitRatio: $splitRatio)
                } else {
                    DiffUnifiedTable(hunks: hunks, width: geometry.size.width)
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
                Text(AppLocalized(hunk.comparison == .staged ? "diff.staged" : "diff.unstaged"))
                    .font(.caption.weight(.medium))
            }
            Text(verbatim: hunk.header)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 24)
        .foregroundStyle(.secondary)
        .background(.quaternary.opacity(0.55))
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct DiffCodeCell: View {
    let line: DiffLine?
    let showOldNumber: Bool
    let showNewNumber: Bool

    private var tint: Color {
        switch line?.kind {
        case .addition: .green
        case .deletion: .red
        default: .clear
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if showOldNumber { gutter(line?.oldLineNumber) }
            if showNewNumber { gutter(line?.newLineNumber) }
            Text(verbatim: marker)
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .center)
            if let line {
                Text(attributed(line))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
                if line.noFinalNewline {
                    Image(systemName: "return")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .help("diff.no_newline")
                }
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 20)
            }
        }
        .padding(.trailing, 6)
        .frame(minHeight: 20, alignment: .topLeading)
        .background(tint.opacity(0.11))
    }

    private var marker: String {
        switch line?.kind {
        case .addition: "+"
        case .deletion: "−"
        default: " "
        }
    }

    private func gutter(_ number: Int?) -> some View {
        Text(verbatim: number.map(String.init) ?? "")
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(minWidth: 40, alignment: .trailing)
            .padding(.vertical, 2)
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
    let width: CGFloat

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(hunks) { hunk in
                DiffHunkHeader(hunk: hunk)
                ForEach(hunk.lines) { line in
                    DiffCodeCell(line: line, showOldNumber: true, showNewNumber: true)
                }
            }
        }
        .frame(width: max(width, 1), alignment: .leading)
    }
}

enum DiffVisualSegment: Identifiable {
    static let maxChangeBlockLines = 80

    struct SegmentID: Hashable {
        let base: Int
        let chunk: Int
    }

    case context(id: Int, line: DiffLine)
    case change(id: Int, chunk: Int, deletions: [DiffLine], additions: [DiffLine])

    var id: SegmentID {
        switch self {
        case .context(let id, _): SegmentID(base: id, chunk: 0)
        case .change(let id, let chunk, _, _): SegmentID(base: id, chunk: chunk)
        }
    }

    static func segments(for rows: [DiffSideBySideRow]) -> [Self] {
        var result: [Self] = []
        var index = 0
        while index < rows.count {
            let row = rows[index]
            if row.left?.kind == .context, let contextLine = row.left {
                result.append(.context(id: row.id, line: contextLine))
                index += 1
                continue
            }
            let blockID = row.id
            var deletions: [DiffLine] = []
            var additions: [DiffLine] = []
            while index < rows.count, rows[index].left?.kind != .context {
                if let left = rows[index].left { deletions.append(left) }
                if let right = rows[index].right { additions.append(right) }
                index += 1
            }
            if !deletions.isEmpty || !additions.isEmpty {
                let total = max(deletions.count, additions.count)
                if total <= maxChangeBlockLines {
                    result.append(.change(id: blockID, chunk: 0, deletions: deletions, additions: additions))
                } else {
                    for (chunkIndex, offset) in stride(from: 0, to: total, by: maxChangeBlockLines).enumerated() {
                        let delEnd = min(offset + maxChangeBlockLines, deletions.count)
                        let addEnd = min(offset + maxChangeBlockLines, additions.count)
                        let delSlice = offset < deletions.count ? Array(deletions[offset..<delEnd]) : []
                        let addSlice = offset < additions.count ? Array(additions[offset..<addEnd]) : []
                        result.append(.change(id: blockID, chunk: chunkIndex, deletions: delSlice, additions: addSlice))
                    }
                }
            }
        }
        return result
    }
}

struct DiffSideBySideTable: View {
    let hunks: [DiffHunk]
    let width: CGFloat
    @Binding var splitRatio: Double

    private let connectorWidth: CGFloat = 28
    @State private var dragStartRatio: Double?

    private var metrics: (left: CGFloat, right: CGFloat, usable: CGFloat) {
        let usable = max(width - connectorWidth, 2)
        let minSide = min(180, usable * 0.42)
        let minRatio = Double(minSide / usable)
        let clamped = min(max(splitRatio, minRatio), 1 - minRatio)
        let left = floor(usable * clamped)
        let right = max(usable - left, 1)
        return (left, right, usable)
    }

    var body: some View {
        let sizes = metrics
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(hunks) { hunk in
                DiffHunkHeader(hunk: hunk)
                ForEach(DiffVisualSegment.segments(for: hunk.rows)) { segment in
                    switch segment {
                    case .context(_, let line):
                        contextRow(line: line, leftWidth: sizes.left, rightWidth: sizes.right)
                    case let .change(_, _, deletions, additions):
                        DiffChangeBlockRow(
                            deletions: deletions,
                            additions: additions,
                            leftWidth: sizes.left,
                            connectorWidth: connectorWidth,
                            rightWidth: sizes.right,
                            onDragChanged: { delta in
                                let origin = dragStartRatio ?? splitRatio
                                if dragStartRatio == nil { dragStartRatio = origin }
                                let next = origin + Double(delta / sizes.usable)
                                splitRatio = min(max(next, 0.25), 0.75)
                            },
                            onDragEnded: { dragStartRatio = nil },
                            onResetSplit: {
                                withAnimation(.easeInOut(duration: 0.16)) { splitRatio = 0.5 }
                            }
                        )
                    }
                }
            }
        }
        .frame(width: max(width, 1), alignment: .leading)
    }

    private func contextRow(line: DiffLine, leftWidth: CGFloat, rightWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            DiffCodeCell(line: line, showOldNumber: true, showNewNumber: false)
                .frame(width: leftWidth, alignment: .topLeading)
            connectorStrip
            DiffCodeCell(line: line, showOldNumber: false, showNewNumber: true)
                .frame(width: rightWidth, alignment: .topLeading)
        }
    }

    private var connectorStrip: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.02))
            .frame(width: connectorWidth)
            .overlay(alignment: .leading) { hairline }
            .overlay(alignment: .trailing) { hairline }
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        let origin = dragStartRatio ?? splitRatio
                        if dragStartRatio == nil { dragStartRatio = origin }
                        let next = origin + Double(value.translation.width / metrics.usable)
                        splitRatio = min(max(next, 0.25), 0.75)
                    }
                    .onEnded { _ in dragStartRatio = nil }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeInOut(duration: 0.16)) { splitRatio = 0.5 }
            }
    }

    private var hairline: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
    }
}

private struct DiffChangeBlockRow: View {
    let deletions: [DiffLine]
    let additions: [DiffLine]
    let leftWidth: CGFloat
    let connectorWidth: CGFloat
    let rightWidth: CGFloat
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onResetSplit: () -> Void

    @State private var leftHeight: CGFloat = 0
    @State private var rightHeight: CGFloat = 0

    private var ribbonColor: Color {
        if deletions.isEmpty { return .green }
        if additions.isEmpty { return .red }
        return .blue
    }

    var body: some View {
        let blockHeight = max(max(leftHeight, rightHeight), 2)
        HStack(alignment: .top, spacing: 0) {
            sideColumn(lines: deletions, width: leftWidth, showOld: true, showNew: false) { leftHeight = $0 }

            DiffCurveRibbon(
                leftHeight: leftHeight,
                rightHeight: rightHeight,
                color: ribbonColor
            )
            .frame(width: connectorWidth, height: blockHeight)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { onDragChanged($0.translation.width) }
                    .onEnded { _ in onDragEnded() }
            )
            .onTapGesture(count: 2, perform: onResetSplit)

            sideColumn(lines: additions, width: rightWidth, showOld: false, showNew: true) { rightHeight = $0 }
        }
    }

    @ViewBuilder
    private func sideColumn(
        lines: [DiffLine],
        width: CGFloat,
        showOld: Bool,
        showNew: Bool,
        onHeight: @escaping (CGFloat) -> Void
    ) -> some View {
        if lines.isEmpty {
            Rectangle()
                .fill(ribbonColor.opacity(0.6))
                .frame(width: width, height: 1.5, alignment: .topLeading)
                .onChange(of: lines.isEmpty, initial: true) {
                    if lines.isEmpty { onHeight(0) }
                }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    DiffCodeCell(line: line, showOldNumber: showOld, showNewNumber: showNew)
                }
            }
            .frame(width: width, alignment: .topLeading)
            .overlay(alignment: .top) { Rectangle().fill(ribbonColor.opacity(0.45)).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(ribbonColor.opacity(0.45)).frame(height: 1) }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        }
    }
}

private struct DiffCurveRibbon: View {
    let leftHeight: CGFloat
    let rightHeight: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let guide = Color.primary.opacity(0.08)
            var leftGuide = Path()
            leftGuide.move(to: CGPoint(x: 0.5, y: 0))
            leftGuide.addLine(to: CGPoint(x: 0.5, y: size.height))
            context.stroke(leftGuide, with: .color(guide), lineWidth: 1)

            var rightGuide = Path()
            rightGuide.move(to: CGPoint(x: w - 0.5, y: 0))
            rightGuide.addLine(to: CGPoint(x: w - 0.5, y: size.height))
            context.stroke(rightGuide, with: .color(guide), lineWidth: 1)

            let lBottom = max(leftHeight, 1.5)
            let rBottom = max(rightHeight, 1.5)
            let midX = w * 0.5

            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 0, y: 0.5))
            ribbon.addCurve(to: CGPoint(x: w, y: 0.5),
                            control1: CGPoint(x: midX, y: 0.5),
                            control2: CGPoint(x: midX, y: 0.5))
            ribbon.addLine(to: CGPoint(x: w, y: rBottom))
            ribbon.addCurve(to: CGPoint(x: 0, y: lBottom),
                            control1: CGPoint(x: midX, y: rBottom),
                            control2: CGPoint(x: midX, y: lBottom))
            ribbon.closeSubpath()
            context.fill(ribbon, with: .color(color.opacity(0.16)))

            var topEdge = Path()
            topEdge.move(to: CGPoint(x: 0, y: 0.5))
            topEdge.addCurve(to: CGPoint(x: w, y: 0.5),
                             control1: CGPoint(x: midX, y: 0.5),
                             control2: CGPoint(x: midX, y: 0.5))
            context.stroke(topEdge, with: .color(color.opacity(0.5)), lineWidth: 1)

            var bottomEdge = Path()
            bottomEdge.move(to: CGPoint(x: 0, y: lBottom))
            bottomEdge.addCurve(to: CGPoint(x: w, y: rBottom),
                                control1: CGPoint(x: midX, y: lBottom),
                                control2: CGPoint(x: midX, y: rBottom))
            context.stroke(bottomEdge, with: .color(color.opacity(0.5)), lineWidth: 1)
        }
    }
}
