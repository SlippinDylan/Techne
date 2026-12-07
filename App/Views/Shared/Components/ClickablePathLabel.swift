import AppKit
import SwiftUI

struct ClickablePathLabel: View {
    let path: String

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            Text(ProjectPath.abbreviate(path)).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(path)
    }
}
