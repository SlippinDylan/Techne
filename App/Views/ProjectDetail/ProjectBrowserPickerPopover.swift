import SwiftUI

struct ProjectBrowserPickerPopover: View {
    enum Target: Hashable {
        case project(port: Int, projectPath: String)
        case standalone
    }

    let target: Target
    let service: BrowserLaunchService
    let onDismiss: () -> Void
    let onError: (String) -> Void

    @Environment(BrowserDetectionService.self) private var detection
    @State private var launchingID: Browser.ID?
    @State private var loaded = false

    private var browsers: [Browser] { detection.installedBrowsers }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("选择浏览器")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if case .project(let port, _) = target {
                    Text(verbatim: "localhost:\(port)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)

            if !loaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else if browsers.isEmpty {
                Text("当前 Mac 上未检测到可启动的受支持浏览器")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                ForEach(browsers) { browser in
                    BrowserPopoverRow(
                        browser: browser,
                        launching: launchingID == browser.id,
                        disabled: launchingID != nil,
                        action: { launch(browser) }
                    )
                }
            }
        }
        .padding(10)
        .frame(width: 248, alignment: .leading)
        .presentationBackground(.thickMaterial)
        .task {
            detection.refresh()
            loaded = true
        }
    }

    private func launch(_ browser: Browser) {
        guard launchingID == nil else { return }
        launchingID = browser.id
        let request: BrowserLaunchRequest
        switch target {
        case .project(let port, let projectPath):
            request = .devServer(
                browser: browser,
                port: port,
                projectPath: projectPath,
                shouldOpenURL: true,
                launchSource: "project-detail"
            )
        case .standalone:
            request = .manual(
                browser: browser,
                url: nil,
                launchSource: "sidebar-standalone"
            )
        }
        Task {
            switch await service.launchBrowser(request) {
            case .success(let pid):
                LogService.shared.success(
                    AppLocalizedFormat("成功启动浏览器实例 (PID: %lld)", Int64(pid)),
                    category: AppLocalized("浏览器")
                )
                onDismiss()
            case .failure(let error):
                LogService.shared.error(
                    AppLocalizedFormat("启动浏览器失败: %@", error.localizedDescription),
                    category: AppLocalized("浏览器")
                )
                launchingID = nil
                onDismiss()
                onError(error.localizedDescription)
            }
        }
    }
}

private struct BrowserPopoverRow: View {
    let browser: Browser
    let launching: Bool
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon = browser.appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: "globe")
                        .frame(width: 22, height: 22)
                }
                Text(browser.displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if launching {
                    ProgressView().controlSize(.mini)
                } else if browser.isDefault {
                    Text("默认")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 }
    }
}
