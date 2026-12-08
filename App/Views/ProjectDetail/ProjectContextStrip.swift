import SwiftUI

struct ProjectContextStrip: View {
    let runtime: ProjectRuntimeSummary
    let workspaceRoot: String?
    let repository: ProjectRepositoryInfo?
    let pathExists: Bool
    let busy: Bool
    let instances: [ChromeInstance]
    let weChatInstalled: Bool
    let browserLaunchService: BrowserLaunchService
    let switchMode: (String) -> Void
    let switchBranch: (String) -> Void
    let closeInstance: (ChromeInstance) -> Void
    let onError: (String) -> Void

    @State private var branches = BranchPickerViewModel(projectPath: "", currentBranch: "")
    @State private var showingCommands = false
    @State private var showingBranches = false
    @State private var activePortPopover: Int?
    @State private var showingNewInstancePopover = false
    @State private var copyFeedback: UUID?
    @State private var originCopyFeedback: UUID?
    @State private var profileHovered = false
    private var project: Project { runtime.project }

    var body: some View {
        HStack(spacing: 10) {
            profilePill

            if !pathExists {
                Label("路径不存在", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                if !project.availableStartupModes.isEmpty {
                    StartupModePicker(modes: project.availableStartupModes, selectedModeID: project.selectedStartupModeID,
                                      isDisabled: busy, onSelect: switchMode)
                }
                if let repository {
                    branchButton(repository)
                    if let origin = repository.origin {
                        HoverIconButton(
                            titleKey: originCopyFeedback == nil ? "复制远程地址" : "已复制",
                            systemImage: originCopyFeedback == nil ? "link" : "checkmark",
                            font: .caption
                        ) {
                            if copyProjectText(origin) { originCopyFeedback = UUID() }
                        }
                        .help(origin)
                        .task(id: originCopyFeedback) {
                            guard originCopyFeedback != nil else { return }
                            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                            originCopyFeedback = nil
                        }
                    }
                }
            }

            Divider().frame(height: 14)

            portAddressView

            Button {
                if let pidText = runtime.pidCopyText, copyProjectText(pidText) { copyFeedback = UUID() }
            } label: {
                Text(copyFeedback == nil ? "# " + runtime.pidLabel : AppLocalized("已复制"))
            }
            .disabled(runtime.pidCopyText == nil)

            Spacer(minLength: 8)

            trailingAccessory
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .frame(height: 38)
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

    private var profilePill: some View {
        Button {
            showingCommands.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(runtime.profile)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(profileHovered ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.08), in: Capsule())
            .foregroundStyle(profileHovered ? Color.accentColor : .primary)
        }
        .onHover { profileHovered = $0 }
        .pointerStyle(.link)
        .help(AppLocalized("detail.commands"))
        .popover(isPresented: $showingCommands, arrowEdge: .bottom) {
            ProjectCommandsPopover(project: project, workspaceRoot: workspaceRoot, profileDisplayName: runtime.profile)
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

    @ViewBuilder
    private var trailingAccessory: some View {
        if project.type == .devServer {
            HStack(spacing: 6) {
                ForEach(instances) { instance in
                    BrowserInstanceChip(instance: instance) {
                        closeInstance(instance)
                    }
                }
                HoverIconButton(
                    titleKey: "新建实例",
                    systemImage: "plus",
                    font: .callout.weight(.medium),
                    disabled: runtime.server == nil || !pathExists
                ) {
                    showingNewInstancePopover.toggle()
                }
                .popover(isPresented: $showingNewInstancePopover, arrowEdge: .bottom) {
                    if let port = runtime.server?.port {
                        ProjectBrowserPickerPopover(
                            target: .project(port: port, projectPath: project.path),
                            service: browserLaunchService,
                            onDismiss: { showingNewInstancePopover = false },
                            onError: onError
                        )
                    }
                }
            }
        } else {
            Text(AppLocalized(weChatInstalled ? "wechat.tools_detected" : "wechat.tools_missing"))
                .foregroundStyle(.secondary)
        }
    }

    private func branchButton(_ repository: ProjectRepositoryInfo) -> some View {
        Button {
            branches.updateProjectContext(path: repository.worktreeRoot, currentBranch: project.currentBranch)
            branches.open()
            showingBranches = true
        } label: {
            Label(project.currentBranch.isEmpty ? AppLocalized("未知分支") : project.currentBranch, systemImage: "arrow.branch")
                .truncationMode(.middle)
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
