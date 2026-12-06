//
//  StatCard.swift
//  Techne
//
//  统计卡片组件
//  用于显示单个统计项，独立卡片样式
//

import SwiftUI

struct StatCardsRow<Trailing: View>: View {
    let cards: [StatCardData]
    let joinsCards: Bool
    @ViewBuilder let trailing: () -> Trailing

    init(cards: [StatCardData], joinsCards: Bool = false,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.cards = cards
        self.joinsCards = joinsCards
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: joinsCards ? 0 : AppConfig.UI.largeSpacing) {
            ForEach(cards) { card in
                if joinsCards, card.id != cards.first?.id { Divider().frame(height: 32) }
                if joinsCards { StatCard(data: card) }
                else { AppPanelCard { StatCard(data: card) } }
            }
            if Trailing.self != EmptyView.self {
                if joinsCards { Divider().frame(height: 32) }
                trailing()
            }
        }
        .background(.blue.opacity(joinsCards ? 0.06 : 0), in: RoundedRectangle(cornerRadius: AppConfig.UI.largeCornerRadius))
    }
}

struct StatCard: View {
    let data: StatCardData

    var body: some View {
        if let action = data.action {
            Button(action: action) { content.contentShape(Rectangle()) }.buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: AppConfig.UI.largeSpacing) {
            Image(systemName: data.icon)
                .font(.system(size: AppConfig.UI.iconSize))
                .foregroundStyle(data.iconColor)

            VStack(alignment: .leading, spacing: AppConfig.UI.smallSpacing) {
                Text(AppLocalized(data.labelKey))
                    .font(.system(size: AppConfig.UI.smallFontSize))
                    .foregroundStyle(.secondary)

                Text(data.value)
                    .font(.system(size: AppConfig.UI.mediumFontSize + 1, weight: .medium))
                    .foregroundStyle(.primary)
            }

            Spacer(minLength: 0)
        }
        .padding(AppConfig.UI.largePadding)
        .frame(maxWidth: .infinity)
    }
}

/// 统计卡片数据模型
struct StatCardData: Identifiable {
    var id: String { labelKey }
    let icon: String
    let labelKey: String
    let value: String
    var iconColor: Color = .blue
    var action: (() -> Void)?
}

#Preview {
    VStack {
        StatCardsRow(cards: [
            StatCardData(icon: "folder.badge.plus", labelKey: "已添加项目", value: "5"),
            StatCardData(icon: "play.circle.fill", labelKey: "运行中项目", value: "3"),
            StatCardData(icon: "doc.badge.ellipsis", labelKey: "未提交变更", value: "12"),
            StatCardData(icon: "globe", labelKey: "运行中的实例", value: "8", action: {})
        ])
    }
    .padding()
}
