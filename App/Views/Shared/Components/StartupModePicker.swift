import SwiftUI

struct StartupModePicker: View {
    let modes: [ProjectStartupMode]
    let selectedModeID: String?
    let isDisabled: Bool
    let onSelect: (String) -> Void

    @State private var showingPopover = false

    private var selectedTitle: String {
        modes.first(where: { $0.id == selectedModeID })?.displayTitle
            ?? modes.first?.displayTitle
            ?? AppLocalized("startup_mode.default")
    }

    var body: some View {
        Button {
            showingPopover.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(selectedTitle)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 4)
        }
        .disabled(isDisabled || modes.count < 2)
        .help("当前启动模式")
        .popover(isPresented: $showingPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(modes) { mode in
                    StartupModePopoverRow(
                        title: mode.displayTitle,
                        isSelected: mode.id == selectedModeID
                    ) {
                        showingPopover = false
                        if mode.id != selectedModeID { onSelect(mode.id) }
                    }
                }
            }
            .padding(8)
            .frame(minWidth: 148, alignment: .leading)
            .presentationBackground(.thickMaterial)
        }
    }
}

private struct StartupModePopoverRow: View {
    let title: String
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }

    private var backgroundColor: Color {
        if isSelected { return Color.primary.opacity(0.12) }
        if hovered { return Color.primary.opacity(0.07) }
        return .clear
    }
}
