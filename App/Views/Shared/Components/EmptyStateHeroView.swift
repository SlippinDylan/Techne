//
//  EmptyStateHeroView.swift
//  Techne
//
//  Created by SlippinDylan on 2026/12/09.
//

import SwiftUI

enum EmptyStateHeroStyle {
    case cleanWorkspace
    case binaryFile
    case document
    case folder
    case submodule
    case search
    case warning
}

struct EmptyStateHeroIcon: View {
    let style: EmptyStateHeroStyle

    var body: some View {
        Group {
            switch style {
            case .cleanWorkspace:
                cleanWorkspaceIcon
            case .binaryFile:
                binaryFileIcon
            case .document:
                documentIcon
            case .folder:
                folderIcon
            case .submodule:
                glassSquircleIcon(
                    systemName: "shippingbox.fill",
                    symbolSize: 26,
                    symbolWeight: .medium,
                    symbolColor: Color.purple.opacity(0.85),
                    gradientColors: [Color.purple.opacity(0.16), Color.indigo.opacity(0.06)],
                    strokeColor: Color.primary.opacity(0.22)
                )
            case .search:
                glassSquircleIcon(
                    systemName: "magnifyingglass",
                    symbolSize: 26,
                    symbolWeight: .semibold,
                    symbolColor: .secondary,
                    gradientColors: [Color.secondary.opacity(0.14), Color.secondary.opacity(0.05)],
                    strokeColor: Color.secondary.opacity(0.30)
                )
            case .warning:
                glassSquircleIcon(
                    systemName: "exclamationmark.triangle.fill",
                    symbolSize: 26,
                    symbolWeight: .semibold,
                    symbolColor: .orange,
                    gradientColors: [Color.orange.opacity(0.18), Color.orange.opacity(0.07)],
                    strokeColor: Color.orange.opacity(0.35)
                )
            }
        }
        .accessibilityHidden(true)
    }

    private var cleanWorkspaceIcon: some View {
        ZStack(alignment: .bottomTrailing) {
            glassPage(
                gradientColors: [Color.green.opacity(0.18), Color.mint.opacity(0.06)],
                strokeColor: Color.primary.opacity(0.24)
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    codeLine(width: 22, opacity: 0.42)
                    codeLine(width: 30, opacity: 0.28)
                    codeLine(width: 18, opacity: 0.28)
                        .padding(.leading, 6)
                    codeLine(width: 26, opacity: 0.22)
                }
                .padding(.horizontal, 12)
            }

            ZStack {
                Circle()
                    .fill(Color.green)
                    .frame(width: 22, height: 22)
                    .overlay {
                        Circle()
                            .strokeBorder(.background, lineWidth: 2)
                    }
                    .shadow(color: Color.green.opacity(0.45), radius: 6)

                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
            .offset(x: 6, y: 5)
        }
    }

    private var binaryFileIcon: some View {
        ZStack(alignment: .bottomTrailing) {
            glassPage(
                gradientColors: [Color.indigo.opacity(0.18), Color.secondary.opacity(0.06)],
                strokeColor: Color.primary.opacity(0.22)
            ) {
                VStack(spacing: 2) {
                    Text(verbatim: "01")
                    Text(verbatim: "10")
                }
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.primary.opacity(0.42))
            }

            Circle()
                .fill(Color.indigo)
                .frame(width: 12, height: 12)
                .overlay {
                    Circle()
                        .strokeBorder(.background, lineWidth: 2)
                }
                .shadow(color: Color.indigo.opacity(0.45), radius: 5)
                .offset(x: 4, y: 3)
        }
    }

    private var documentIcon: some View {
        glassPage(
            gradientColors: [Color.secondary.opacity(0.14), Color.secondary.opacity(0.05)],
            strokeColor: Color.secondary.opacity(0.32)
        ) {
            VStack(alignment: .leading, spacing: 6) {
                codeLine(width: 24, opacity: 0.35)
                codeLine(width: 32, opacity: 0.28)
                codeLine(width: 28, opacity: 0.24)
                codeLine(width: 18, opacity: 0.20)
            }
            .padding(.horizontal, 12)
        }
    }

    private var folderIcon: some View {
        let bodyShape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.22), Color.secondary.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.20), lineWidth: 1.25)
                }
                .frame(width: 26, height: 12)
                .offset(x: 4, y: 0)

            bodyShape
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.15), Color.secondary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    bodyShape
                        .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1.5)
                }
                .overlay {
                    innerShape
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        .padding(3)
                }
                .frame(width: 68, height: 48)
                .glassEffect(.regular, in: bodyShape)
                .offset(y: 7)
        }
        .frame(width: 68, height: 56)
    }

    private func glassPage<Content: View>(
        gradientColors: [Color],
        strokeColor: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    shape.strokeBorder(strokeColor, lineWidth: 1.5)
                }
                .overlay {
                    innerShape
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        .padding(3)
                }

            content()
        }
        .frame(width: 58, height: 72)
        .glassEffect(.regular, in: shape)
    }

    private func glassSquircleIcon(
        systemName: String,
        symbolSize: CGFloat,
        symbolWeight: Font.Weight,
        symbolColor: Color,
        gradientColors: [Color],
        strokeColor: Color
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        return shape
            .fill(
                LinearGradient(
                    colors: gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: 1.5)
            }
            .overlay {
                innerShape
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    .padding(3)
            }
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: symbolSize, weight: symbolWeight))
                    .foregroundStyle(symbolColor)
            }
            .frame(width: 64, height: 64)
            .glassEffect(.regular, in: shape)
    }

    private func codeLine(width: CGFloat, opacity: Double) -> some View {
        Capsule()
            .fill(Color.primary.opacity(opacity))
            .frame(width: width, height: 3.5)
    }
}

struct EmptyStateHeroView<Description: View, Actions: View>: View {
    private let titleText: Text
    private let icon: EmptyStateHeroStyle
    private let description: Description
    private let actions: Actions

    init(
        _ titleKey: LocalizedStringKey,
        icon: EmptyStateHeroStyle,
        @ViewBuilder description: () -> Description,
        @ViewBuilder actions: () -> Actions
    ) {
        self.titleText = Text(titleKey)
        self.icon = icon
        self.description = description()
        self.actions = actions()
    }

    init(
        title: String,
        icon: EmptyStateHeroStyle,
        @ViewBuilder description: () -> Description,
        @ViewBuilder actions: () -> Actions
    ) {
        self.titleText = Text(verbatim: title)
        self.icon = icon
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            EmptyStateHeroIcon(style: icon)
                .padding(.bottom, 16)

            VStack(spacing: 6) {
                titleText
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)

                if Description.self != EmptyView.self {
                    description
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
            }

            if Actions.self != EmptyView.self {
                actions
                    .padding(.top, 16)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyStateHeroView where Description == EmptyView, Actions == EmptyView {
    init(_ titleKey: LocalizedStringKey, icon: EmptyStateHeroStyle) {
        self.init(titleKey, icon: icon, description: { EmptyView() }, actions: { EmptyView() })
    }

    init(title: String, icon: EmptyStateHeroStyle) {
        self.init(title: title, icon: icon, description: { EmptyView() }, actions: { EmptyView() })
    }
}

extension EmptyStateHeroView where Actions == EmptyView {
    init(
        _ titleKey: LocalizedStringKey,
        icon: EmptyStateHeroStyle,
        @ViewBuilder description: () -> Description
    ) {
        self.init(titleKey, icon: icon, description: description, actions: { EmptyView() })
    }

    init(
        title: String,
        icon: EmptyStateHeroStyle,
        @ViewBuilder description: () -> Description
    ) {
        self.init(title: title, icon: icon, description: description, actions: { EmptyView() })
    }
}

extension EmptyStateHeroView where Description == EmptyView {
    init(
        _ titleKey: LocalizedStringKey,
        icon: EmptyStateHeroStyle,
        @ViewBuilder actions: () -> Actions
    ) {
        self.init(titleKey, icon: icon, description: { EmptyView() }, actions: actions)
    }

    init(
        title: String,
        icon: EmptyStateHeroStyle,
        @ViewBuilder actions: () -> Actions
    ) {
        self.init(title: title, icon: icon, description: { EmptyView() }, actions: actions)
    }
}
