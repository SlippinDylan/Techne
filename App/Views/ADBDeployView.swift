//
//  ADBDeployView.swift
//  Techne
//
//  Created by SlippinDylan on 2026/03/10.
//

import SwiftUI
import Observation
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
    private let deployControlOuterHeight: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // 1. 设备状态卡片 (顶部固定)
            deviceInfoCard
            
            // 2. APK 部署操作区 + 实时输出
            deployOperationCard

            Spacer(minLength: 0)
        }
        .padding(24)
        .alert(item: $destructiveTarget) { target in
            Alert(title: Text("deploy.erase.action"),
                  message: Text(AppLocalizedFormat("deploy.erase.confirm", target.apk.lastPathComponent, target.serial)),
                  primaryButton: .destructive(Text("deploy.erase.action")) {
                      Task {
                          guard viewModel.selectedSerial == target.serial, viewModel.selectedAPK?.url == target.apk else { return }
                          await viewModel.deploy(clearingData: true)
                      }
                  }, secondaryButton: .cancel(Text("取消")))
        }
        .onAppear { viewModel.startPolling() }
        .onDisappear { viewModel.stopPolling() }
    }

    // MARK: - Device Info Card
    private var deviceInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("设备状态", systemImage: "cable.connector")
                Spacer()
                Button("deploy.refresh_devices", systemImage: "arrow.clockwise") {
                    viewModel.stopPolling()
                    viewModel.startPolling()
                }
                .disabled(viewModel.isDeploying)
            }

            if viewModel.devices.count > 1 {
                Picker("deploy.device.choose", selection: $viewModel.selectedSerial) {
                    Text("deploy.device.choose").tag(nil as String?)
                    ForEach(viewModel.devices, id: \.serial) { device in
                        Text(verbatim: "\(device.model) (\(device.serial))").tag(Optional(device.serial))
                    }
                }
                .disabled(viewModel.isDeploying)
            }
            if let error = viewModel.deviceError { Text(verbatim: error).foregroundStyle(.red) }
            GroupBox {
                HStack(spacing: 20) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 48))
                        .foregroundStyle(viewModel.device != nil ? Color.accentColor : .secondary)
                        .frame(width: 80, height: 80)
                        .background(Color.secondary.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    if let device = viewModel.device {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(device.brand) \(device.model)")
                                .font(.headline)
                            Group {
                                Text(AppLocalizedFormat("Android 版本: %@ (SDK %@)", device.androidVersion, device.sdkVersion))
                                Text(AppLocalizedFormat("序列号: %@", device.serial))
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    } else if viewModel.devices.isEmpty && viewModel.deviceError == nil {
                        Text("未检测到设备，请检查 USB 连接并确保开启开发者模式")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: - Combined Deploy Operation Card
    private var deployOperationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: AppConfig.UI.mediumSpacing) {
                sectionHeader("安装操作", systemImage: "paperplane")
                Spacer()

                if !viewModel.terminalOutput.isEmpty {
                    consoleActions
                }
            }

            VStack(spacing: AppConfig.UI.largePadding) {
                deployControlsSection

                if !viewModel.terminalOutput.isEmpty {
                    consoleSection
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var deployControlsSection: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                InteractivePathField(
                    leadingSystemImage: "doc.badge.plus",
                    text: viewModel.selectedAPK?.url.path,
                    placeholder: AppLocalized("点击选择或拖入 APK 文件..."),
                    height: deployControlOuterHeight,
                    browse: viewModel.selectAPK,
                    onDropStarted: viewModel.beginAPKDrop,
                    onFile: viewModel.receiveAPK
                ) {
                    if let apk = viewModel.selectedAPK {
                        Text(apk.formattedSize)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .disabled(viewModel.isDeploying)

                Button("立即部署", systemImage: "arrow.down.doc.fill") {
                    Task { await viewModel.deploy() }
                }
                .buttonStyle(.glassProminent)
                .disabled(!canDeploy)
            }

            if let error = viewModel.apkSelectionError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }

            Button("deploy.erase.action", role: .destructive) {
                if let serial = viewModel.selectedSerial, let apk = viewModel.selectedAPK {
                    destructiveTarget = DeploymentTarget(serial: serial, apk: apk.url)
                }
            }
            .disabled(!canDeploy)

            if viewModel.status != .idle {
                VStack(spacing: 8) {
                    HStack {
                        Text(deploymentStatusDescription)
                            .foregroundStyle(statusColor)
                            .font(.caption)
                        Spacer()
                    }

                    if let progressValue {
                        ProgressView(value: progressValue).progressViewStyle(.linear).tint(statusColor)
                    }

                }
            }
        }
    }

    // MARK: - Console Section
    private var consoleSection: some View {
        TerminalPanel(
            output: viewModel.terminalOutput,
            emptyText: AppLocalized("等待任务启动...")
        )
    }

    private var consoleActions: some View {
        HStack(spacing: AppConfig.UI.mediumSpacing) {
            Button(AppLocalized(copyFeedback == nil ? "复制日志" : "logs.copied")) {
                NSPasteboard.general.clearContents()
                if NSPasteboard.general.setString(viewModel.terminalOutput, forType: .string) { copyFeedback = UUID() }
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
    }

    // MARK: - Helpers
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
        case .idle:
            AppLocalized("就绪")
        case .parsingAPK:
            AppLocalized("正在解析 APK 包名...")
        case .cleaning:
            AppLocalized("正在强力清除旧版本...")
        case .installing:
            AppLocalized("正在执行深度安装 (-r -d -t)...")
        case .launching:
            AppLocalized("正在强制激活应用...")
        case .success:
            AppLocalized("部署成功 (已校验物理更新)")
        case .failure(let message):
            AppLocalizedFormat("部署失败: %@", message)
        }
    }

    private func sectionHeader(_ title: String, systemImage: String) -> some View {
        Label(AppLocalized(title), systemImage: systemImage)
            .font(.headline)
    }
}

#Preview {
    ADBDeployView(viewModel: ADBDeployViewModel())
}
