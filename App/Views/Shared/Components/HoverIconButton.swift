import SwiftUI

struct HoverIconButton: View {
    let titleKey: String
    let systemImage: String
    var font: Font = .body
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(AppLocalized(titleKey), systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(font)
            .foregroundStyle(foregroundColor)
            .disabled(disabled)
            .onHover { isHovered = $0 }
            .pointerStyle(disabled ? .default : .link)
            .help(AppLocalized(titleKey))
    }

    private var foregroundColor: Color {
        if disabled { return .secondary.opacity(0.45) }
        return isHovered ? Color.accentColor : .secondary
    }
}
