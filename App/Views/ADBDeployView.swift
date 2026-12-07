//
//  ADBDeployView.swift
//  Techne
//
//  Created by SlippinDylan on 2026/03/10.
//

import Observation
import SwiftUI
import UniformTypeIdentifiers

struct ADBDeployView: View {
    @Bindable var viewModel: ADBDeployViewModel
    @State private var copyFeedback: UUID?
    @State private var destructiveTarget: DeploymentTarget?

    private struct DeploymentTarget: Identifiable {
        let id = UUID()
        let serial: String
        let apk: URL
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                deviceCard
                deployCard
                if !viewModel.terminalOutput.isEmpty {
                    consoleCard
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("deploy.refresh_devices", systemImage: "arrow.clockwise") {
                    viewModel.stopPolling()
                    viewModel.startPolling()
                }
                .labelStyle(.iconOnly)
                .help("deploy.refresh_devices")
                .disabled(viewModel.isDeploying)
            }
        }
        .alert(item: $destructiveTarget) { target in
            Alert(
                title: Text("deploy.erase.action"),
                message: Text(AppLocalizedFormat("deploy.erase.confirm", target.apk.lastPathComponent, target.serial)),
                primaryButton: .destructive(Text("deploy.erase.action")) {
                    Task {
                        guard viewModel.selectedSerial == target.serial, viewModel.selectedAPK?.url == target.apk else { return }
                        await viewModel.deploy(clearingData: true)
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .onAppear { viewModel.startPolling() }
        .onDisappear { viewModel.stopPolling() }
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("设备状态")
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 0) {
                if viewModel.devices.count > 1 {
                    HStack {
                        Text("deploy.device.choose")
                            .foregroundStyle(.secondary)
                            .frame(width: 112, alignment: .trailing)
                        Picker("deploy.device.choose", selection: $viewModel.selectedSerial) {
                            Text("deploy.device.choose").tag(nil as String?)
                            ForEach(viewModel.devices, id: \.serial) { device in
                                Text(verbatim: "\(device.model) (\(device.serial))").tag(Optional(device.serial))
                            }
                        }
                        .labelsHidden()
                        .disabled(viewModel.isDeploying)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    Divider().padding(.leading, 14)
                }

                HStack(spacing: 14) {
                    Image(systemName: deviceSymbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(deviceSymbolColor)
                        .frame(width: 42, height: 42)
                        .background(deviceSymbolColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 3) {
                        if let device = viewModel.device {
                            Text("\(device.brand) \(device.model)")
                                .font(.callout.weight(.semibold))
                            Text("\(AppLocalizedFormat("Android 版本: %@ (SDK %@)", device.androidVersion, device.sdkVersion)) · \(AppLocalizedFormat("序列号: %@", device.serial))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let error = viewModel.deviceError {
                            Text("ADB 工具异常")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(verbatim: error)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("未检测到 Android 设备")
                                .font(.callout.weight(.semibold))
                            Text("未检测到设备，请检查 USB 连接并确保开启开发者模式")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
        }
    }

    private var deployCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("安装操作")
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 14) {
                InteractivePathField(
                    leadingSystemImage: "doc.badge.plus",
                    text: viewModel.selectedAPK?.url.path,
                    placeholder: AppLocalized("点击选择或拖入 APK 文件..."),
                    height: 40,
                    browse: viewModel.selectAPK,
                    onDropStarted: viewModel.beginAPKDrop,
                    onFile: viewModel.receiveAPK
                ) {
                    if let apk = viewModel.selectedAPK {
                        Text(apk.formattedSize)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(maxWidth: .infinity)
                .disabled(viewModel.isDeploying)

                if let error = viewModel.apkSelectionError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    if viewModel.status != .idle {
                        Text(deploymentStatusDescription)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                    }
                    Spacer(minLength: 0)
                    Button("deploy.erase.action", role: .destructive) {
                        if let serial = viewModel.selectedSerial, let apk = viewModel.selectedAPK {
                            destructiveTarget = DeploymentTarget(serial: serial, apk: apk.url)
                        }
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .tint(.red)
                    .foregroundStyle(canDeploy ? Color.red : Color.red.opacity(0.45))
                    .disabled(!canDeploy)

                    Button("立即部署", systemImage: "arrow.down.doc.fill") {
                        Task { await viewModel.deploy() }
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(!canDeploy)
                }

                if viewModel.status != .idle, let progressValue {
                    ProgressView(value: progressValue)
                        .progressViewStyle(.linear)
                        .tint(statusColor)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06)))
        }
    }

    private var consoleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("终端")
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(AppLocalized(copyFeedback == nil ? "复制日志" : "logs.copied")) {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(viewModel.terminalOutput, forType: .string) {
                        copyFeedback = UUID()
                    }
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .task(id: copyFeedback) {
                    guard copyFeedback != nil else { return }
                    do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                    copyFeedback = nil
                }

                Button("清除日志") { viewModel.clearTerminal() }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }

            ConsoleTextViewport(
                text: viewModel.terminalOutput,
                isPlaceholder: false,
                padding: 14,
                useDarkAppearance: true
            )
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .background(Color(red: 0.09, green: 0.10, blue: 0.12), in: RoundedRectangle(cornerRadius: 10))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var deviceSymbol: String {
        if viewModel.device != nil { return "iphone.gen3" }
        return viewModel.deviceError == nil ? "externaldrive.connected.to.line.below" : "exclamationmark.triangle"
    }

    private var deviceSymbolColor: Color {
        if viewModel.device != nil { return .green }
        return viewModel.deviceError == nil ? .secondary : .orange
    }

    private var progressValue: Double? {
        switch viewModel.status {
        case .idle: return 0
        case .parsingAPK: return 0.1
        case .cleaning: return 0.3
        case .installing: return 0.6
        case .launching: return 0.9
        case .success: return 1.0
        case .failure: return nil
        }
    }

    private var statusColor: Color {
        switch viewModel.status {
        case .success: return .green
        case .failure: return .red
        default: return .accentColor
        }
    }

    private var canDeploy: Bool {
        viewModel.device != nil &&
        viewModel.selectedAPK != nil &&
        !viewModel.isDeploying
    }

    private var deploymentStatusDescription: String {
        switch viewModel.status {
        case .idle: AppLocalized("就绪")
        case .parsingAPK: AppLocalized("正在解析 APK 包名...")
        case .cleaning: AppLocalized("正在强力清除旧版本...")
        case .installing: AppLocalized("正在执行深度安装 (-r -d -t)...")
        case .launching: AppLocalized("正在强制激活应用...")
        case .success: AppLocalized("部署成功 (已校验物理更新)")
        case .failure(let message): AppLocalizedFormat("部署失败: %@", message)
        }
    }
}

#Preview {
    ADBDeployView(viewModel: ADBDeployViewModel())
}
