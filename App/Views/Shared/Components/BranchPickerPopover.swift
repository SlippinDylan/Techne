import SwiftUI

struct BranchPickerPopover: View {
    let viewModel: BranchPickerViewModel
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            headerView

            if viewModel.visibleBranches.isEmpty {
                emptyStateView
            } else {
                VStack(spacing: 2) {
                    ForEach(viewModel.visibleBranches, id: \.self) { branch in
                        BranchPopoverRow(
                            branch: branch,
                            isCurrentBranch: branch == viewModel.currentBranch,
                            onSelect: { onSelect(branch) }
                        )
                    }
                }
            }

            if viewModel.showsPaginationControls {
                paginationView
                    .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(width: 268, alignment: .leading)
    }

    private var headerView: some View {
        HStack(spacing: 6) {
            Label("切换分支", systemImage: "arrow.branch")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            if viewModel.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
            Text(AppLocalized(viewModel.isLoading ? "正在加载分支..." : "未检测到本地分支"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
    }

    private var paginationView: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    viewModel.goToPreviousPage()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.hasPreviousPage)

                Text(viewModel.pageIndicator)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 42)

                Button {
                    viewModel.goToNextPage()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.hasNextPage)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct BranchPopoverRow: View {
    let branch: String
    let isCurrentBranch: Bool
    let onSelect: () -> Void
    @State private var hovered = false

    var body: some View {
        Button {
            guard !isCurrentBranch else { return }
            onSelect()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.branch")
                    .font(.caption)
                    .foregroundStyle(isCurrentBranch ? Color.accentColor : .secondary)
                    .frame(width: 16, alignment: .center)

                Text(verbatim: branch)
                    .font(.callout.weight(isCurrentBranch ? .semibold : .regular))
                    .foregroundStyle(isCurrentBranch ? Color.accentColor : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if isCurrentBranch {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isCurrentBranch)
        .help(branch)
        .onHover { hovered = $0 }
    }

    private var backgroundColor: Color {
        if isCurrentBranch { return Color.accentColor.opacity(0.14) }
        if hovered { return Color.primary.opacity(0.07) }
        return .clear
    }
}

#Preview {
    let viewModel = BranchPickerViewModel(
        projectPath: "/Users/test/project",
        currentBranch: "main",
        snapshotLoader: { _ in
            BranchPickerSnapshot(currentBranch: "main", branches: ["main", "develop", "feature/a"])
        }
    )
    viewModel.replaceCachedBranches(["main", "develop", "feature/a"])

    return BranchPickerPopover(viewModel: viewModel, onSelect: { _ in })
        .padding()
}
