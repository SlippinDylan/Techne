import AppKit
import SwiftUI

struct DiffStatusBadge: View {
    let status: DiffFileStatus

    private var statusKey: String { "diff.status." + status.rawValue }

    private var tint: Color {
        switch status {
        case .modified: .orange
        case .added, .untracked: .green
        case .deleted: .red
        case .renamed, .copied: .blue
        case .conflicted: .purple
        }
    }

    var body: some View {
        Text(verbatim: status.rawValue)
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(tint).frame(width: 19, height: 19)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
            .accessibilityLabel(Text(AppLocalized(statusKey)))
    }
}

struct DiffFileListPane: View {
    let files: [DiffFileChange]
    let total: Int
    let root: URL
    @Binding var selection: String?
    @Binding var query: String
    let loading: Bool
    let busy: Bool
    let refresh: () -> Void
    let discard: (DiffFileChange) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(AppLocalizedFormat("diff.file_count", Int64(total))).font(.callout.weight(.medium))
                Spacer()
                if loading { ProgressView().controlSize(.mini) }
                Button("diff.refresh_list", systemImage: "arrow.clockwise", action: refresh)
                    .labelStyle(.iconOnly)
                    .padding(5)
                    .background(.quaternary.opacity(0.6), in: Circle())
                    .help("diff.refresh_list")
            }
            .buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 38)
            Divider()
            if total > 5 || !query.isEmpty {
                TextField("diff.filter", text: $query).textFieldStyle(.roundedBorder).padding(8)
            }
            List(files, selection: $selection) { change in
                HStack(spacing: 7) {
                    DiffStatusBadge(status: change.status)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: (change.path as NSString).lastPathComponent)
                            .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        let parent = (change.path as NSString).deletingLastPathComponent
                        if !parent.isEmpty { Text(verbatim: parent).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    Spacer(minLength: 0)
                    if change.hasStagedChanges {
                        Image(systemName: "circle.inset.filled").font(.system(size: 8)).foregroundStyle(.secondary)
                            .accessibilityLabel(Text("diff.staged")).help("diff.staged")
                    }
                    if !change.binary && change.countsAvailable {
                        HStack(spacing: 3) {
                            Text(verbatim: "+\(change.addedCount)").foregroundStyle(.green)
                            Text(verbatim: "−\(change.deletedCount)").foregroundStyle(.red)
                        }
                        .font(.caption2).monospacedDigit()
                    }
                }
                .padding(.vertical, 3)
                .help(change.path)
                .tag(change.id)
                .contextMenu {
                    Button("在访达中打开") { Self.reveal(change.path, in: root) }
                    Button("diff.copy_path") { copyProjectText(root.appendingPathComponent(change.path).path) }
                    Divider()
                    Button("diff.discard_file", role: .destructive) { discard(change) }.disabled(busy || change.discard == nil)
                }
            }
            .listStyle(.plain)
        }
    }

    static func reveal(_ path: String, in root: URL) {
        var target = root.appendingPathComponent(path)
        // A deleted file can only be located by revealing its closest surviving directory.
        while target.path != root.path && !FileManager.default.fileExists(atPath: target.path) {
            target.deleteLastPathComponent()
        }
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}
