import AppKit
import SwiftUI

struct DiffContentPane: View {
    let change: DiffFileChange
    let root: URL
    let content: DiffFileContent?
    let error: String?
    let hasHEAD: Bool
    let canDiscardFile: Bool
    let canDiscardWorkspace: Bool
    let discardFile: () -> Void
    let discardWorkspace: () -> Void
    let retry: () -> Void
    @AppStorage("diff.viewMode") private var mode = DiffViewMode.sideBySide

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                DiffStatusBadge(status: change.status)
                let path = change.oldPath.map { "\($0) → \(change.path)" } ?? change.path
                Text(verbatim: path).lineLimit(1).truncationMode(.middle).help(path)
                Button("diff.copy_path", systemImage: "doc.on.doc") { copyProjectText(url.path) }
                    .help("diff.copy_path")
                Button("在访达中打开", systemImage: "folder", action: reveal).help("在访达中打开")
                Spacer(minLength: 0)
                Picker("diff.view_mode", selection: $mode) {
                    Text("diff.side_by_side").tag(DiffViewMode.sideBySide)
                    Text("diff.unified").tag(DiffViewMode.unified)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Button("diff.discard_file", systemImage: "arrow.uturn.backward", action: discardFile)
                    .disabled(!canDiscardFile).help(AppLocalized(discardHelp))
                Button("detail.discard_project_changes", systemImage: "arrow.uturn.backward.circle", action: discardWorkspace)
                    .disabled(!canDiscardWorkspace).help("detail.discard_project_changes")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
            .padding(.horizontal, 10).frame(height: 38)
            Divider()
            if !hasHEAD && change.hasStagedChanges {
                Label("diff.unborn_discard", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            if let error, content != nil {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("diff.retry", action: retry)
                }
                .font(.callout).padding(8)
            }
            if let error, content == nil {
                ContentUnavailableView {
                    Label("diff.load_failed", systemImage: "exclamationmark.triangle")
                } description: { Text(error).textSelection(.enabled) } actions: { Button("diff.retry", action: retry) }
            } else {
                switch content {
                case .text(let hunks): DiffCodeViewport(hunks: hunks, mode: mode)
                case .binary: notice("diff.binary", icon: "doc")
                case .oversized(let bytes, let lines):
                    ContentUnavailableView {
                        Label("diff.oversized", systemImage: "doc.text")
                    } description: {
                        VStack {
                            Text("diff.limits")
                            if let bytes { Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
                            if let lines { Text(AppLocalizedFormat("diff.lines_at_least", Int64(lines))) }
                        }
                    } actions: { Button("在访达中打开", action: reveal) }
                case .unsupportedFile: notice("diff.embedded_repository", icon: "folder")
                case let .submodule(pointer, dirty):
                    ContentUnavailableView {
                        Label("diff.submodule", systemImage: "shippingbox")
                    } description: {
                        VStack {
                            if pointer { Text("diff.submodule_pointer") }
                            if dirty { Text("diff.submodule_dirty") }
                        }
                    } actions: { Button("在访达中打开", action: reveal) }
                case .empty: notice("diff.no_text", icon: "doc")
                case nil: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var discardHelp: String {
        if change.readOnlyContent != nil { return "diff.read_only" }
        if change.discard != nil { return "diff.discard_file" }
        return !hasHEAD && change.status != .untracked ? "diff.unborn_discard" : "diff.scope_discard"
    }

    private var url: URL { root.appendingPathComponent(change.path) }
    private func reveal() { DiffFileListPane.reveal(change.path, in: root) }

    private func notice(_ key: String, icon: String) -> some View {
        ContentUnavailableView {
            Label(AppLocalized(key), systemImage: icon)
        } actions: { Button("在访达中打开", action: reveal) }
    }
}
