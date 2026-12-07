import AppKit
import SwiftUI

struct ClickablePathLabel: View {
    let path: String
    var pathExists: Bool = true
    @State private var isHovered = false

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            HStack(spacing: 4) {
                Image(systemName: pathExists ? "folder" : "exclamationmark.triangle")
                    .font(.caption2)
                Text(ProjectPath.abbreviate(path))
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(labelColor)
        }
        .buttonStyle(.plain)
        .disabled(!pathExists)
        .onHover { isHovered = $0 }
        .pointerStyle(pathExists ? .link : .default)
        .help(pathExists ? "\(AppLocalized("打开文件夹")) · \(path)" : "\(AppLocalized("路径不存在")) · \(path)")
    }

    private var labelColor: Color {
        if !pathExists { return .orange }
        return isHovered ? Color.accentColor : .secondary
    }
}
