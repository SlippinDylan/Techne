//
//  BrowserInstanceRow.swift
//  Techne
//
//  Created by SlippinDylan on 2025/12/15.
//

import SwiftUI

/// 浏览器实例行组件
/// 用于显示单个浏览器实例的信息，可复用于多个地方
struct BrowserInstanceRow: View {
    let instance: ChromeInstance
    let onKill: () -> Void
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 10 : AppConfig.UI.largeSpacing) {
            instanceIcon
            instanceInfo
            Spacer()
            killButton
        }
        .padding(.vertical, compact ? 4 : AppConfig.UI.largePadding)
        .padding(.horizontal, compact ? 0 : AppConfig.UI.largePadding)
    }

    // MARK: - Instance Icon

    private var instanceIcon: some View {
        Group {
            if let appIcon = instance.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: AppConfig.UI.mediumIconSize, height: AppConfig.UI.mediumIconSize)
                    .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
            } else {
                Image(systemName: "globe")
                    .font(.system(size: AppConfig.UI.smallIconSize))
                    .foregroundStyle(.green)
                    .frame(width: AppConfig.UI.mediumIconSize, height: AppConfig.UI.mediumIconSize)
                    .background(.green.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
            }
        }
    }

    // MARK: - Instance Info

    private var instanceInfo: some View {
        VStack(alignment: .leading, spacing: AppConfig.UI.smallSpacing) {
            Text(instance.processName)
                .font(.system(size: AppConfig.UI.mediumFontSize, weight: .medium))

            HStack(spacing: AppConfig.UI.largeSpacing) {
                if !instance.url.isEmpty {
                    Label(instance.url, systemImage: "link")
                        .font(.system(size: AppConfig.UI.smallFontSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let debugPort = instance.debugPort {
                    Label(AppLocalizedFormat("调试端口: %lld", Int64(debugPort)), systemImage: "antenna.radiowaves.left.and.right")
                        .font(.system(size: AppConfig.UI.smallFontSize))
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }

    // MARK: - Kill Button

    private var killButton: some View {
        ActionButton(
            icon: "xmark.circle.fill",
            action: onKill,
            tooltip: AppLocalized("关闭实例"),
            isDestructive: true
        )
    }
}

#Preview {
    VStack {
        BrowserInstanceRow(
            instance: ChromeInstance(record: BrowserInstanceRecord(
                instanceName: "preview", pid: 12345, browserName: "Google Chrome",
                browserBundleID: BrowserType.chrome.bundleId, browserAppPath: "/Applications/Google Chrome.app",
                launchedURL: "http://localhost:3000", debugPort: 9222,
                profileDirectoryPath: "/tmp/preview", startedAt: Date(), launchTarget: nil
            )),
            onKill: {}
        )
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius))
    }
    .padding()
}
