import SwiftUI

struct ProjectDiffView: View {
    let project: Project
    let refreshRevision: Int
    let busy: Bool
    let canDiscardWorkspace: Bool
    let discardWorkspace: () -> Void

    @Environment(ProjectService.self) private var service
    private let git = GitDiffService()
    @State private var state = DiffWorkspaceState()
    @State private var actionError: String?
    @State private var query = ""
    @State private var manualRefresh = 0
    @State private var confirmAfterLoad: DiffWorkspaceState.FileRequest?
    private enum Confirmation {
        case file(DiffFile, GitDiffSnapshot)
        case workspace
    }
    @State private var pendingDiscard: Confirmation?

    private typealias Request = DiffWorkspaceState.Request

    private var request: Request {
        .init(path: project.path, status: project.gitStatusRevision, refresh: refreshRevision, manual: manualRefresh)
    }

    private var visible: [DiffFileChange] {
        (state.snapshot?.files ?? []).filter { query.isEmpty || $0.path.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Group {
            if let snapshot = state.snapshot, !snapshot.files.isEmpty {
                VStack(spacing: 0) {
                    if let error = actionError ?? state.error { errorBanner(error) }
                    workspace(snapshot)
                }
            } else if let error = state.error {
                EmptyStateHeroView("diff.load_failed", icon: .warning) {
                    Text(error).textSelection(.enabled)
                } actions: {
                    Button("diff.retry", action: refresh)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
            } else if state.loading {
                ProgressView()
            } else {
                EmptyStateHeroView(
                    title: AppLocalized(state.snapshot == nil ? "diff.not_repo" : "diff.clean"),
                    icon: state.snapshot == nil ? .folder : .cleanWorkspace,
                    actions: {
                        Button("刷新状态", action: refresh)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) { [key = request] in await load(key) }
        .onChange(of: query) { selectVisibleFile() }
        .onChange(of: state.selection) {
            if confirmAfterLoad?.file != state.selection { confirmAfterLoad = nil }
        }
        .alert(AppLocalized(confirmationTitle), isPresented: Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
               presenting: pendingDiscard) { confirmation in
            Button("取消", role: .cancel) {}
            Button(AppLocalized(confirmationTitle), role: .destructive) {
                guard !busy, state.allowsDiscard(for: request) else {
                    actionError = AppLocalized("diff.changed")
                    return
                }
                switch confirmation {
                case let .file(file, snapshot): discard(file, from: snapshot)
                case .workspace: if canDiscardWorkspace { discardWorkspace() }
                }
            }
        } message: { confirmation in
            switch confirmation {
            case .workspace: Text("detail.discard_confirmation")
            case let .file(file, _):
                let paths = file.oldPath.map { "\($0) → \(file.path)" } ?? file.path
                Text(AppLocalizedFormat(file.change.discard == .trash ? "diff.confirm_trash" : "diff.confirm_restore", paths))
            }
        }
    }

    private var confirmationTitle: String {
        if case .workspace = pendingDiscard { return "detail.discard_project_changes" }
        return "diff.discard_file"
    }

    private func workspace(_ snapshot: GitDiffSnapshot) -> some View {
        let safeToDiscard = state.allowsDiscard(for: request) && !busy
        return HSplitView {
            DiffFileListPane(files: visible, total: snapshot.files.count, root: snapshot.root, selection: $state.selection,
                             query: $query, loading: state.loading, busy: !safeToDiscard, refresh: refresh,
                             discard: { confirm($0, in: snapshot) })
                .frame(minWidth: 165, idealWidth: 245, maxWidth: 300)
            if let key = state.fileRequest, let change = visible.first(where: { $0.id == key.file }) {
                DiffContentPane(change: change, root: snapshot.root, content: state.detail,
                                error: state.detailError, hasHEAD: snapshot.head != nil,
                                canDiscardFile: safeToDiscard && state.reviewedFile(for: change) != nil,
                                canDiscardWorkspace: safeToDiscard && canDiscardWorkspace,
                                discardFile: { confirm(change, in: snapshot) },
                                discardWorkspace: { pendingDiscard = .workspace }, retry: refresh)
                    .frame(minWidth: 315, maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: key) { await loadFile(change, snapshot: snapshot, key: key) }
            } else if !query.isEmpty && visible.isEmpty {
                EmptyStateHeroView("project.no_matches", icon: .search, actions: {
                    Button("清除搜索") { query = "" }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                })
            } else {
                EmptyStateHeroView(
                    title: AppLocalized(visible.isEmpty ? "project.no_matches" : "diff.select_file"),
                    icon: visible.isEmpty ? .search : .document
                )
            }
        }
    }

    private func loadFile(_ change: DiffFileChange, snapshot: GitDiffSnapshot, key: DiffWorkspaceState.FileRequest) async {
        func current() -> Bool { !Task.isCancelled && project.path == key.projectPath && state.fileRequest == key }
        guard current() else { return }
        do {
            let file = try await git.file(change, in: snapshot)
            guard current() else { return }
            state.display(file, for: key)
            if confirmAfterLoad == key, state.allowsDiscard(for: request), !busy, file.review != nil {
                pendingDiscard = .file(file, snapshot)
            }
        } catch {
            if current() { state.detailError = error.localizedDescription }
        }
        if confirmAfterLoad == key { confirmAfterLoad = nil }
    }

    private func load(_ key: Request) async {
        guard !Task.isCancelled, request == key else { return }
        state.begin(key)
        confirmAfterLoad = nil
        do {
            let result = try await git.snapshot(at: key.path)
            guard !Task.isCancelled, request == key else { return }
            state.succeed(result, for: key)
            selectVisibleFile()
        } catch {
            guard !Task.isCancelled, request == key else { return }
            state.fail(error.localizedDescription)
        }
    }

    private func selectVisibleFile() {
        let files = visible
        if !files.contains(where: { $0.id == state.selection }) { state.selection = files.first?.id }
    }

    private func refresh() {
        actionError = nil
        manualRefresh += 1
        service.refreshProjectStatusAsync(at: project.path)
    }

    private func confirm(_ file: DiffFileChange, in snapshot: GitDiffSnapshot) {
        guard state.allowsDiscard(for: request), !busy, file.discard != nil else { return }
        state.selection = file.id
        if let reviewed = state.reviewedFile(for: file) {
            pendingDiscard = .file(reviewed, snapshot)
        } else if let error = state.detailError {
            actionError = error
        } else {
            confirmAfterLoad = state.fileRequest
        }
    }

    private func discard(_ file: DiffFile, from snapshot: GitDiffSnapshot) {
        Task {
            let result = await service.discardFile(file, in: snapshot, for: project)
            manualRefresh += 1
            if case .failure(let error) = result { actionError = error.localizedDescription }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack {
            Label(message, systemImage: "exclamationmark.triangle").textSelection(.enabled)
            Spacer()
            Button("diff.retry", action: refresh)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        }
        .font(.callout).padding(8)
    }
}
