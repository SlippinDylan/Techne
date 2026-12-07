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
    @Namespace private var modeNamespace

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                DiffStatusBadge(status: change.status)
                let path = change.oldPath.map { "\($0) → \(change.path)" } ?? change.path
                Text(verbatim: path).lineLimit(1).truncationMode(.middle).help(path)
                HoverIconButton(titleKey: "diff.copy_path", systemImage: "doc.on.doc") {
                    copyProjectText(url.path)
                }
                HoverIconButton(titleKey: "在访达中打开", systemImage: "folder", action: reveal)
                Spacer(minLength: 0)
                viewModeToggle
                discardMenu
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 40)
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
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
                .font(.callout).padding(8)
            }
            if let error, content == nil {
                ContentUnavailableView {
                    Label("diff.load_failed", systemImage: "exclamationmark.triangle")
                } description: { Text(error).textSelection(.enabled) } actions: {
                    Button("diff.retry", action: retry)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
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
                    } actions: {
                        Button("在访达中打开", action: reveal)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                    }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var viewModeToggle: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                modeTab(titleKey: "diff.side_by_side", target: .sideBySide)
                modeTab(titleKey: "diff.unified", target: .unified)
            }
            .padding(2)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private func modeTab(titleKey: String, target: DiffViewMode) -> some View {
        let selected = mode == target
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { mode = target }
        } label: {
            Text(AppLocalized(titleKey))
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background {
                    if selected {
                        Capsule()
                            .fill(Color.primary.opacity(0.10))
                            .matchedGeometryEffect(id: "diffViewMode", in: modeNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var discardMenu: some View {
        Menu {
            Button("diff.discard_file", systemImage: "doc.badge.minus", role: .destructive, action: discardFile)
                .disabled(!canDiscardFile)
            Button("detail.discard_project_changes", systemImage: "folder.badge.minus", role: .destructive, action: discardWorkspace)
                .disabled(!canDiscardWorkspace)
        } label: {
            Text("放弃更改")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular.tint(.red).interactive(), in: .capsule)
                .opacity(canDiscardFile || canDiscardWorkspace ? 1 : 0.45)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(!canDiscardFile && !canDiscardWorkspace)
        .help(AppLocalized(discardHelp))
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
        } actions: {
            Button("在访达中打开", action: reveal)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
