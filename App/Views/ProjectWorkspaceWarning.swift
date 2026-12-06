import SwiftUI

struct ProjectWorkspaceWarning: View {
    let fileCount: Int
    let onDiscardChanges: () -> Void
    @State private var showingDiscardAlert = false
    @State private var isDiscardHovered = false

    var body: some View {
        HStack(spacing: AppConfig.UI.largeSpacing) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: AppConfig.UI.largePadding))
                .foregroundStyle(.orange)

            Text(AppLocalizedFormat("工作目录有 %lld 个未提交的文件", Int64(fileCount)))
                .font(.system(size: AppConfig.UI.mediumFontSize))
                .foregroundStyle(.secondary)

            Spacer()

            Button(action: { showingDiscardAlert = true }) {
                Text("放弃更改")
                    .font(.system(size: AppConfig.UI.smallFontSize, weight: .medium))
                    .foregroundStyle(Color.red)
                    .padding(.horizontal, AppConfig.UI.mediumPadding)
                    .padding(.vertical, AppConfig.UI.smallSpacing)
                    .background(
                        Color.red.opacity(isDiscardHovered ? 0.12 : 0),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isDiscardHovered = hovering
            }
        }
        .padding(AppConfig.UI.mediumPadding)
        .background(
            Color.orange.opacity(0.06),
            in: RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius)
        )
        .alert("确认放弃更改", isPresented: $showingDiscardAlert) {
            Button("取消", role: .cancel) { }
            Button("放弃更改", role: .destructive) {
                onDiscardChanges()
            }
        } message: {
            Text("确定要放弃所有未提交的更改吗？此操作不可撤销。")
        }
    }
}
