//
//  ClickableBranchLabel.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import SwiftUI

/// 可点击的分支标签
/// 点击后触发分支切换操作
struct ClickableBranchLabel: View {
    let branchName: String
    let onTap: () -> Void
    var body: some View {
        InlineCapsuleChip(title: branchName, icon: "arrow.branch", action: onTap)
    }
}
