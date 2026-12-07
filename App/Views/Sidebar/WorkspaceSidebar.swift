import SwiftUI

struct WorkspaceSidebar: View {
    let projects: [Project]
    let servers: [UUID: DevServer]
    let pending: Set<UUID>
    let standaloneInstances: [ChromeInstance]
    let hasBrowser: (Project) -> Bool
    let selection: WorkspaceDestination
    @Binding var query: String
    @Binding var devExpanded: Bool
    @Binding var miniExpanded: Bool
    let loading: Bool
    let select: (WorkspaceDestination) -> Void
    let add: () -> Void
    let refresh: () -> Void
    let newBrowser: () -> Void
    let onError: (String) -> Void

    @Environment(ChromeDetectionService.self) private var browsers
    @State private var showingBrowsers = false
    @State private var sidebarWidth: CGFloat = 260

    private var compactToolbar: Bool { sidebarWidth < 235 }

    var body: some View {
        VStack(spacing: 0) {
            searchField
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    group(.devServer, icon: "macwindow", expanded: $devExpanded)
                    group(.miniApp, icon: "bubble.left.and.text.bubble.right", expanded: $miniExpanded)
                    Divider().padding(.vertical, 6).padding(.horizontal, 6)
                    pageRow(.adbDeploy)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SidebarItem.utilityItems) { pageRow($0) }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sidebarWidth = $0 }
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItemGroup {
                sidebarToolbarActions
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 340)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.callout)
                .foregroundStyle(.secondary)
            TextField("搜索项目…", text: $query)
                .textFieldStyle(.plain)
            if !query.isEmpty {
                Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var sidebarToolbarActions: some View {
        if compactToolbar {
            Menu {
                Button("添加项目", systemImage: "plus", action: add)
                Button(browserButtonLabel, systemImage: "globe") { showingBrowsers = true }
                Button("刷新状态", systemImage: "arrow.clockwise", action: refresh).disabled(loading)
            } label: {
                Label("项目操作", systemImage: "line.3.horizontal.decrease")
            }
            .menuIndicator(.hidden)
            .menuIndicator(.hidden)
            .help("项目操作")
            .popover(isPresented: $showingBrowsers, arrowEdge: .bottom) { browserInstancesPopover }
        } else {
            Button("添加项目", systemImage: "plus", action: add).help("添加项目")
            Button { showingBrowsers.toggle() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "globe")
                    if !standaloneInstances.isEmpty {
                        Text(verbatim: String(standaloneInstances.count)).font(.caption2).monospacedDigit()
                    }
                }
            }
            .accessibilityLabel(Text("运行中的浏览器实例"))
            .help("运行中的浏览器实例")
            .popover(isPresented: $showingBrowsers, arrowEdge: .bottom) { browserInstancesPopover }
            Button(action: refresh) {
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Label("刷新状态", systemImage: "arrow.clockwise")
                }
            }
            .accessibilityLabel(Text("刷新状态"))
            .disabled(loading)
            .help("刷新状态 (Cmd+R)")
            .keyboardShortcut("r")
        }
    }

    private var browserInstancesPopover: some View {
        BrowserInstancesPopover(instances: standaloneInstances, onKill: { instance in
            Task {
                do { try await browsers.killInstance(instance) }
                catch { showingBrowsers = false; onError(error.localizedDescription) }
            }
        }, onAdd: { showingBrowsers = false; newBrowser() })
    }

    private var browserButtonLabel: String {
        if standaloneInstances.isEmpty { return AppLocalized("运行中的浏览器实例") }
        return "\(AppLocalized("运行中的浏览器实例")) (\(standaloneInstances.count))"
    }

    @ViewBuilder
    private func group(_ type: ProjectType, icon: String, expanded: Binding<Bool>) -> some View {
        SidebarGroupHeader(title: type.groupTitle, icon: icon, expanded: expanded)
        if expanded.wrappedValue {
            ForEach(projects.filter { $0.type == type }) { project in
                let destination = WorkspaceDestination.project(project.id, type)
                SidebarProjectRow(
                    project: project,
                    type: type,
                    isRunning: project.isRunning || servers[project.id] != nil,
                    hasBrowser: hasBrowser(project),
                    isTransitioning: project.transitionState != .idle || pending.contains(project.id),
                    selected: selection == destination,
                    action: { select(destination) }
                )
            }
        }
    }

    private func pageRow(_ item: SidebarItem) -> some View {
        let target = WorkspaceDestination.page(item)
        let selected = selection == target
        return SidebarSelectableRow(selected: selected, leadingInset: 8) {
            select(target)
        } content: {
            Image(systemName: item.icon)
                .frame(width: 18, alignment: .center)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(item.title)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarGroupHeader: View {
    let title: String
    let icon: String
    @Binding var expanded: Bool
    @State private var hovered = false

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 18, alignment: .center)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .opacity(hovered ? 1 : 0)
                    .animation(.easeInOut(duration: 0.12), value: hovered)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(hovered ? Color.primary.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct SidebarProjectRow: View {
    let project: Project
    let type: ProjectType
    let isRunning: Bool
    let hasBrowser: Bool
    let isTransitioning: Bool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        SidebarSelectableRow(selected: selected, leadingInset: 26, action: action) {
            Image(systemName: type == .devServer ? "macwindow" : "bubble.left.and.text.bubble.right")
                .frame(width: 16, alignment: .center)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(project.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if hasBrowser {
                Image(systemName: "globe")
                    .font(.caption)
                    .foregroundStyle(.blue)
                    .accessibilityLabel(Text("浏览器实例"))
            }
            if isTransitioning {
                ProgressView().controlSize(.mini)
            } else if isRunning {
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel(Text("运行中"))
            }
        }
        .help(project.path)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarSelectableRow<Content: View>: View {
    let selected: Bool
    let leadingInset: CGFloat
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                content()
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(backgroundStyle, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private var backgroundStyle: Color {
        if selected { return Color.accentColor.opacity(0.16) }
        if hovered { return Color.primary.opacity(0.05) }
        return .clear
    }
}
