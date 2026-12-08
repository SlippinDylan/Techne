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

struct DarkDrawerIconButton: View {
    let titleKey: String
    let systemImage: String
    var tint: Color = .white.opacity(0.78)
    var disabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(AppLocalized(titleKey), systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(disabled ? tint.opacity(0.36) : (isHovered ? Color.white : tint))
                .frame(width: 26, height: 26)
                .background {
                    if isHovered && !disabled {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .pointerStyle(disabled ? .default : .link)
        .help(AppLocalized(titleKey))
    }
}
