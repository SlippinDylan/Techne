import SwiftUI

enum BrowserLaunchMode: Hashable {
    case manual
    case project(port: Int, path: String)
}

private enum BrowserLaunchLayout {
    static let cardMinHeight: CGFloat = 108
    static let cardIconSize: CGFloat = 36
    static let maxColumns = 4
}

struct BrowserLaunchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(BrowserDetectionService.self) private var detection
    let target: BrowserLaunchMode
    let service: BrowserLaunchService
    @State private var selectedBrowserID: Browser.ID?
    @State private var launchingBrowserID: Browser.ID?
    @State private var launchErrorMessage: String?
    @State private var loading = true
    @State private var urlText = ""

    private var browsers: [Browser] { detection.installedBrowsers }
    private var selectedBrowser: Browser? { browsers.first { $0.id == selectedBrowserID } }

    var body: some View {
        AppSheetContainer(
            title: AppLocalized(target == .manual ? "新建浏览器实例" : "选择浏览器"),
            primaryTitle: target == .manual ? AppLocalized("启动") : nil,
            primaryAction: { if let selectedBrowser { launch(selectedBrowser) } },
            primaryDisabled: selectedBrowser == nil, isBusy: isLaunching
        ) {
            if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if browsers.isEmpty {
                emptyStateView
            } else {
                browserGridView
                if target == .manual {
                    TextField("可选地址，例如 http://localhost:5173", text: $urlText)
                        .textFieldStyle(.roundedBorder)
                        .disabled(isLaunching)
                }
            }
            if let launchErrorMessage { errorBanner(message: launchErrorMessage) }
        }
        .frame(width: 680)
        .task {
            detection.refresh()
            selectedBrowserID = browsers.first(where: \.isDefault)?.id ?? browsers.first?.id
            loading = false
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: AppConfig.UI.mediumSpacing) {
            Image(systemName: "globe.badge.chevron.backward")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)

            Text("当前 Mac 上未检测到可启动的受支持浏览器")
                .font(.system(size: AppConfig.UI.mediumFontSize))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
    }

    // MARK: - Browser Grid View

    private var browserGridView: some View {
        let columnCount = min(max(browsers.count, 1), BrowserLaunchLayout.maxColumns)
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: AppConfig.UI.largeSpacing),
            count: columnCount
        )

        return LazyVGrid(columns: columns, spacing: AppConfig.UI.mediumSpacing) {
            ForEach(browsers) { browser in
                BrowserCardButton(
                    browser: browser,
                    isDisabled: isLaunching,
                    showsLaunchingOverlay: launchingBrowserID == browser.id
                ) {
                    if target == .manual { selectedBrowserID = browser.id } else { launch(browser) }
                }
                .overlay(RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius)
                    .stroke(target == .manual && selectedBrowserID == browser.id ? Color.accentColor : .clear, lineWidth: 2)
                    .allowsHitTesting(false))
                .keyboardShortcut(target != .manual && browser.id == selectedBrowserID ? .defaultAction : nil)
                .accessibilityAddTraits(target == .manual && selectedBrowserID == browser.id ? .isSelected : [])
            }
        }
    }

    private func errorBanner(message: String) -> some View {
        Text(message)
            .font(.system(size: AppConfig.UI.smallFontSize))
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppConfig.UI.mediumPadding)
            .background(Color.red.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
    }

    private func launch(_ browser: Browser) {
        guard !isLaunching else { return }
        launchingBrowserID = browser.id
        launchErrorMessage = nil
        let request: BrowserLaunchRequest
        switch target {
        case .manual:
            let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            request = .manual(browser: browser, url: url.isEmpty ? nil : url, launchSource: "dev-environment-manual")
        case .project(let port, let path):
            request = .devServer(browser: browser, port: port, projectPath: path, shouldOpenURL: true, launchSource: "project-card")
        }
        Task {
            switch await service.launchBrowser(request) {
            case .success(let pid):
                LogService.shared.success(AppLocalizedFormat("成功启动浏览器实例 (PID: %lld)", Int64(pid)), category: AppLocalized("浏览器"))
                dismiss()
            case .failure(let error):
                LogService.shared.error(AppLocalizedFormat("启动浏览器失败: %@", error.localizedDescription), category: AppLocalized("浏览器"))
                launchingBrowserID = nil
                launchErrorMessage = error.localizedDescription
            }
        }
    }

    private var isLaunching: Bool {
        launchingBrowserID != nil
    }
}

// MARK: - Browser Card Button

private struct BrowserCardButton: View {
    let browser: Browser
    let isDisabled: Bool
    let showsLaunchingOverlay: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: AppConfig.UI.mediumSpacing) {
                browserIcon

                VStack(spacing: 4) {
                    Text(browser.displayName)
                        .font(.system(size: AppConfig.UI.mediumFontSize))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if browser.isDefault {
                        Text("默认浏览器")
                            .font(.system(size: AppConfig.UI.smallFontSize))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: BrowserLaunchLayout.cardMinHeight)
            .padding(AppConfig.UI.mediumPadding)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius))
            .overlay {
                if showsLaunchingOverlay {
                    RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius)
                        .fill(Color.black.opacity(0.38))
                        .overlay {
                            VStack(spacing: AppConfig.UI.mediumSpacing) {
                                ProgressView()
                                    .controlSize(.regular)
                                Text("正在启动…")
                                    .font(.system(size: AppConfig.UI.smallFontSize, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                }
            }
            .opacity(isDisabled && showsLaunchingOverlay == false ? 0.58 : 1)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(isDisabled)
    }

    private var browserIcon: some View {
        Group {
            if let appIcon = browser.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        width: BrowserLaunchLayout.cardIconSize,
                        height: BrowserLaunchLayout.cardIconSize
                    )
            } else {
                Image(systemName: "app.fill")
                    .font(.system(size: BrowserLaunchLayout.cardIconSize))
                    .foregroundStyle(.blue)
            }
        }
    }
}
