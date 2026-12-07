import AppKit
import SwiftUI

struct ClickablePathLabel: View {
    let path: String
    @State private var isHovered = false

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.caption2)
                Text(ProjectPath.abbreviate(path))
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(isHovered ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointerStyle(.link)
        .help("\(AppLocalized("打开文件夹")) · \(path)")
    }
}
