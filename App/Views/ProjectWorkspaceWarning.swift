import SwiftUI

struct ProjectWorkspaceWarning: View {
    let fileCount: Int

    var body: some View {
        Label(AppLocalizedFormat("工作目录有 %lld 个未提交的文件", Int64(fileCount)),
              systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.orange)
    }
}
