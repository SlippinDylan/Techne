//
//  ClickablePathLabel.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import SwiftUI

/// 可点击的路径标签
/// 点击后在 Finder 中显示该路径
struct ClickablePathLabel: View {
    let path: String
    @State private var isHovered = false

    var body: some View {
        Button(action: {
            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
        }) {
            HStack(spacing: AppConfig.UI.smallSpacing) {
                Image(systemName: "folder.fill")
                    .font(.system(size: AppConfig.UI.smallFontSize))
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: AppConfig.UI.smallFontSize))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(isHovered ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(path)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
