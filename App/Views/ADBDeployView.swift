//
//  ADBDeployView.swift
//  Techne
//
//  Created by SlippinDylan on 2026/03/10.
//

import AppKit
import Observation
import SwiftUI

struct ADBDeployView: View {
    @Bindable var viewModel: ADBDeployViewModel
    @State private var copyFeedback: UUID?
    @State private var destructiveTarget: DeploymentTarget?
    @State private var consoleExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !viewModel.terminalOutput.isEmpty {
                bottomConsoleDrawer
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    viewModel.stopPolling()
                    viewModel.startPolling()
                } label: {
                    Label("deploy.refresh_devices", systemImage: "arrow.clockwise")
                }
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
        .onChange(of: viewModel.isDeploying) { _, isDeploying in
            if isDeploying {
                withAnimation(.easeInOut(duration: 0.2)) {
                    consoleExpanded = true
                }
            }
        }
        .onAppear { viewModel.startPolling() }
        .onDisappear { viewModel.stopPolling() }
    }

    @ViewBuilder
    private var detailContent: some View {
        if viewModel.devices.isEmpty {
            if let error = viewModel.deviceError {
                adbErrorHero(error: error)
            } else {
                emptyDeviceHero
            }
        } else {
            connectedDeviceHero
        }
    }

    private func adbErrorHero(error: String) -> some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.orange.opacity(0.14))
                .frame(width: 68, height: 68)
                .overlay {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(spacing: 6) {
                Text("ADB 工具异常")
                    .font(.title3.weight(.semibold))

                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .textSelection(.enabled)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyDeviceHero: some View {
        VStack(spacing: 16) {
            AndroidPhoneHeroIcon(connected: false)

            VStack(spacing: 6) {
                Text("未检测到 Android 设备")
                    .font(.title3.weight(.semibold))

                Text("未检测到设备，请检查 USB 连接并确保开启开发者模式")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var connectedDeviceHero: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    deviceHeroHeader
                    apkSelectionBlock
                    deployActionRow

                    if viewModel.status != .idle {
                        deployProgressBlock
                    }
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private var deviceHeroHeader: some View {
        VStack(spacing: 12) {
            AndroidPhoneHeroIcon(connected: viewModel.device != nil)

            VStack(spacing: 5) {
                if let device = viewModel.device {
                    Text("\(device.brand) \(device.model)")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(AppLocalizedFormat("Android 版本: %@ (SDK %@)", device.androidVersion, device.sdkVersion))
                        Text(verbatim: "·")
                            .foregroundStyle(.quaternary)
                        Text(AppLocalizedFormat("序列号: %@", device.serial))
                            .monospacedDigit()
                            .textSelection(.enabled)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                } else {
                    Text("deploy.device.choose")
                        .font(.title3.weight(.semibold))
                }
            }

            if viewModel.devices.count > 1 {
                Picker("deploy.device.choose", selection: $viewModel.selectedSerial) {
                    Text("deploy.device.choose").tag(nil as String?)
                    ForEach(viewModel.devices, id: \.serial) { device in
                        Text(verbatim: "\(device.brand) \(device.model) (\(device.serial))")
                            .tag(Optional(device.serial))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 320)
                .disabled(viewModel.isDeploying)
            }

            if let deviceError = viewModel.deviceError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(deviceError)
                        .textSelection(.enabled)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            }
        }
    }

    private var apkSelectionBlock: some View {
        VStack(spacing: 8) {
            InteractivePathField(
                leadingSystemImage: "doc.badge.plus",
                text: viewModel.selectedAPK?.url.path,
                placeholder: AppLocalized("点击选择或拖入 APK 文件..."),
                height: 42,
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
            .disabled(viewModel.isDeploying)

            if let apkError = viewModel.apkSelectionError {
                Text(apkError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
        }
    }

    private var deployActionRow: some View {
        HStack(spacing: 12) {
            Button("deploy.erase.action", role: .destructive) {
                if let serial = viewModel.selectedSerial, let apk = viewModel.selectedAPK {
                    destructiveTarget = DeploymentTarget(serial: serial, apk: apk.url)
                }
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(.red)
            .disabled(!canDeploy)

            Button("立即部署", systemImage: "arrow.down.doc.fill") {
                Task { await viewModel.deploy() }
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(.accentColor)
            .disabled(!canDeploy)
        }
    }

    private var deployProgressBlock: some View {
        VStack(spacing: 6) {
            ProgressView(value: progressValue)
                .progressViewStyle(.linear)
                .tint(statusColor)

            Text(viewModel.status.description)
                .font(.caption)
                .foregroundStyle(statusColor)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .frame(maxWidth: 380)
    }

    private var bottomConsoleDrawer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        consoleExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("终端")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    copyConsoleOutput()
                } label: {
                    Image(systemName: copyFeedback == nil ? "doc.on.doc" : "checkmark")
                        .font(.caption)
                        .foregroundStyle(copyFeedback == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.green))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(copyFeedback == nil ? "复制日志" : "logs.copied")

                Button {
                    viewModel.clearTerminal()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("清除日志")
                .disabled(viewModel.isDeploying)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        consoleExpanded.toggle()
                    }
                } label: {
                    Image(systemName: consoleExpanded ? "chevron.down" : "chevron.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(consoleExpanded ? "收起终端" : "展开终端")
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(consoleDarkBackground)

            if consoleExpanded {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 1)

                ConsoleTextViewport(
                    text: viewModel.terminalOutput,
                    isPlaceholder: false,
                    padding: 14,
                    useDarkAppearance: true
                )
                .frame(height: 200)
                .background(consoleDarkBackground)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(height: 1)
        }
        .environment(\.colorScheme, .dark)
    }

    private var consoleDarkBackground: Color {
        Color(red: 0.09, green: 0.10, blue: 0.12)
    }

    private var canDeploy: Bool {
        viewModel.device != nil && viewModel.selectedAPK != nil && !viewModel.isDeploying
    }

    private var progressValue: Double {
        switch viewModel.status {
        case .idle:
            0
        case .parsingAPK:
            0.2
        case .cleaning:
            0.45
        case .installing:
            0.75
        case .launching:
            0.92
        case .success, .failure:
            1.0
        }
    }

    private var statusColor: Color {
        switch viewModel.status {
        case .success:
            .green
        case .failure:
            .red
        default:
            .accentColor
        }
    }

    private func copyConsoleOutput() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(viewModel.terminalOutput, forType: .string)
        let token = UUID()
        copyFeedback = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copyFeedback == token {
                copyFeedback = nil
            }
        }
    }
}

private struct DeploymentTarget: Identifiable {
    let id = UUID()
    let serial: String
    let apk: URL
}

private struct AndroidPhoneHeroIcon: View {
    let connected: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: connected
                                ? [Color.accentColor.opacity(0.22), Color.green.opacity(0.14)]
                                : [Color.secondary.opacity(0.12), Color.secondary.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(
                                connected ? Color.primary.opacity(0.28) : Color.secondary.opacity(0.32),
                                lineWidth: 1.5
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                            .padding(3)
                    }

                // Minimal Android punch-hole camera cutout
                Circle()
                    .fill(Color.primary.opacity(connected ? 0.45 : 0.25))
                    .frame(width: 5, height: 5)
                    .padding(.top, 8)
            }
            .frame(width: 52, height: 88)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 15, style: .continuous))

            Circle()
                .fill(connected ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 12, height: 12)
                .overlay {
                    Circle()
                        .strokeBorder(.background, lineWidth: 2)
                }
                .shadow(color: connected ? Color.green.opacity(0.45) : .clear, radius: 5)
                .offset(x: 4, y: 2)
        }
        .accessibilityHidden(true)
    }
}
