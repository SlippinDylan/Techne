import SwiftUI

struct StatusPill: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct InlineCapsuleChip: View {
    let title: String
    var icon: String?
    var indicator: String? = "chevron.down"
    var isSelected = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
                if let indicator { Image(systemName: indicator).imageScale(.small) }
            }
            .font(.caption)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(hovered || isSelected ? Color.accentColor : .secondary)
            .background(.secondary.opacity(hovered ? 0.14 : 0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}
