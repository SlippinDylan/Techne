import SwiftUI

struct ProjectContextStrip: View {
    let runtime: ProjectRuntimeSummary
    let repository: ProjectRepositoryInfo?
    let pathExists: Bool
    let busy: Bool
    let browserLaunchService: BrowserLaunchService
    let showDiff: () -> Void
    let switchMode: (String) -> Void
    let switchBranch: (String) -> Void
    let onError: (String) -> Void

    @State private var branches = BranchPickerViewModel(projectPath: "", currentBranch: "")
    @State private var showingBranches = false
    @State private var showingBrowserPopover = false
    @State private var copyFeedback: UUID?
    private var project: Project { runtime.project }

    var body: some View {
        HStack(spacing: 12) {
            Text(runtime.profile)
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
                .help(runtime.profile)
            if !pathExists {
                Label("路径不存在", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                if !project.availableStartupModes.isEmpty {
                    StartupModePicker(modes: project.availableStartupModes, selectedModeID: project.selectedStartupModeID,
                                      isDisabled: busy, onSelect: switchMode)
                }
                if let repository {
                    branchButton(repository)
                }
            }
            Divider().frame(height: 14)
            Button(runtime.address) {
                if runtime.server != nil { showingBrowserPopover.toggle() }
            }
            .disabled(runtime.server == nil || !pathExists)
            .foregroundStyle(runtime.server == nil || !pathExists ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            .popover(isPresented: $showingBrowserPopover) {
                if let port = runtime.server?.port {
                    ProjectBrowserPickerPopover(
                        port: port,
                        projectPath: project.path,
                        service: browserLaunchService,
                        onDismiss: { showingBrowserPopover = false },
                        onError: onError
                    )
                }
            }

            Button {
                if let pid = runtime.pid, copyProjectText(String(pid)) { copyFeedback = UUID() }
            } label: {
                Text(copyFeedback == nil ? "# " + runtime.pidLabel : AppLocalized("已复制"))
            }
            .disabled(runtime.pid == nil)

            if pathExists, repository != nil {
                Button(action: showDiff) {
                    HStack(spacing: 5) {
                        if project.uncommittedFileCount > 0 { Circle().fill(.orange).frame(width: 5, height: 5) }
                        Text(runtime.workingTree)
                    }
                    .foregroundStyle(project.uncommittedFileCount > 0 ? Color.orange : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(height: 38)
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            copyFeedback = nil
        }
    }

    private func branchButton(_ repository: ProjectRepositoryInfo) -> some View {
        Button {
            branches.updateProjectContext(path: repository.worktreeRoot, currentBranch: project.currentBranch)
            branches.open()
            showingBranches = true
        } label: {
            Label(project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch, systemImage: "arrow.branch")
                .truncationMode(.middle)
        }
        .help("切换分支")
        .disabled(busy)
        .popover(isPresented: $showingBranches) {
            BranchPickerPopover(viewModel: branches) { name in
                showingBranches = false
                switchBranch(name)
            }
        }
        .onChange(of: project.currentBranch) {
            branches.updateProjectContext(path: repository.worktreeRoot, currentBranch: project.currentBranch)
        }
    }
}
