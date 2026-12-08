import SwiftUI

struct ProjectRuntimeTelemetryView: View {
    let runtime: ProjectRuntimeSummary
    let pathExists: Bool
    let instances: [ChromeInstance]
    let weChatInstalled: Bool
    let browserLaunchService: BrowserLaunchService
    let closeInstance: (ChromeInstance) -> Void
    let onError: (String) -> Void

    @State private var activePortPopover: Int?
    @State private var copyFeedback: UUID?

    private var project: Project { runtime.project }

    static func hasContent(
        runtime: ProjectRuntimeSummary,
        pathExists: Bool,
        instances: [ChromeInstance],
        weChatInstalled: Bool
    ) -> Bool {
        let showPorts = runtime.showsPortAddress && pathExists && !runtime.allPorts.isEmpty
        let showPID = runtime.showsPID && runtime.pidCopyText != nil
        let showInstances = runtime.project.type == .devServer && !instances.isEmpty
        let showMissingWeChat = runtime.project.type == .miniApp && !weChatInstalled
        return showPorts || showPID || showInstances || showMissingWeChat
    }

    var body: some View {
        let showPorts = runtime.showsPortAddress && pathExists && !runtime.allPorts.isEmpty
        let showPID = runtime.showsPID && runtime.pidCopyText != nil

        HStack(spacing: 8) {
            if showPorts {
                portAddressView
            }

            if showPID, let pidText = runtime.pidCopyText {
                Button {
                    if copyProjectText(pidText) { copyFeedback = UUID() }
                } label: {
                    Text(copyFeedback == nil ? "# " + runtime.pidLabel : AppLocalized("已复制"))
                }
                .buttonStyle(.borderless)
            }

            if project.type == .devServer && !instances.isEmpty {
                HStack(spacing: 4) {
                    ForEach(instances) { instance in
                        BrowserInstanceChip(instance: instance) {
                            closeInstance(instance)
                        }
                    }
                }
            } else if project.type == .miniApp && !weChatInstalled {
                Label("wechat.tools_missing", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            copyFeedback = nil
        }
        .onChange(of: runtime.allPorts) { _, ports in
            if let active = activePortPopover, !ports.contains(active) {
                activePortPopover = nil
            }
        }
        .onChange(of: pathExists) { _, exists in
            if !exists { activePortPopover = nil }
        }
    }

    @ViewBuilder
    private var portAddressView: some View {
        let ports = runtime.allPorts
        if ports.isEmpty || !pathExists {
            Text(runtime.address)
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 0) {
                Text(verbatim: "localhost:")
                    .foregroundStyle(.tint)
                ForEach(Array(ports.enumerated()), id: \.element) { index, port in
                    if index > 0 {
                        Text(verbatim: "/")
                            .foregroundStyle(.secondary)
                    }
                    Button(String(port)) {
                        activePortPopover = (activePortPopover == port ? nil : port)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .pointerStyle(.link)
                    .popover(
                        isPresented: Binding(
                            get: { activePortPopover == port },
                            set: { isPresented in
                                if !isPresented && activePortPopover == port {
                                    activePortPopover = nil
                                }
                            }
                        ),
                        arrowEdge: .bottom
                    ) {
                        ProjectBrowserPickerPopover(
                            target: .project(port: port, projectPath: project.path),
                            service: browserLaunchService,
                            onDismiss: {
                                if activePortPopover == port {
                                    activePortPopover = nil
                                }
                            },
                            onError: onError
                        )
                    }
                }
            }
        }
    }
}

struct ProjectBranchToolbarButton: View {
    let project: Project
    let repository: ProjectRepositoryInfo
    let busy: Bool
    let switchBranch: (String) -> Void

    @State private var branches = BranchPickerViewModel(projectPath: "", currentBranch: "")
    @State private var showingBranches = false

    private var branchName: String {
        project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch
    }

    var body: some View {
        Button {
            branches.updateProjectContext(path: repository.worktreeRoot, currentBranch: project.currentBranch)
            branches.open()
            showingBranches.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.branch")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(branchName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 4)
        }
        .help("切换分支")
        .disabled(busy)
        .popover(isPresented: $showingBranches, arrowEdge: .bottom) {
            BranchPickerPopover(viewModel: branches) { name in
                showingBranches = false
                switchBranch(name)
            }
        }
        .onChange(of: project.currentBranch) {
            branches.updateProjectContext(path: repository.worktreeRoot, currentBranch: project.currentBranch)
        }
    }
}

private struct BrowserInstanceChip: View {
    let instance: ChromeInstance
    let onKill: () -> Void
    @State private var hovered = false

    private var helpText: String {
        var parts = [instance.processName]
        if !instance.url.isEmpty { parts.append(instance.url) }
        if let port = instance.debugPort { parts.append(AppLocalizedFormat("调试端口: %lld", Int64(port))) }
        return "\(parts.joined(separator: " · ")) (\(AppLocalized("关闭实例")))"
    }

    var body: some View {
        Button(action: onKill) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let appIcon = instance.appIcon {
                        Image(nsImage: appIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "globe")
                            .foregroundStyle(.blue)
                    }
                }
                .frame(width: 18, height: 18)

                if hovered {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white, .red)
                        .offset(x: 4, y: -4)
                }
            }
            .padding(3)
            .background(hovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
        .accessibilityLabel(Text(helpText))
    }
}
