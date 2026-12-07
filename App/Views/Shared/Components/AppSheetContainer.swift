import SwiftUI

struct AppSheetContainer<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var primaryTitle: String?
    var primaryAction: (() -> Void)?
    var primaryDisabled = false
    var isBusy = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("关闭"))
                    .help("关闭")
                    .disabled(isBusy)
            }
            Divider()
            content()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isBusy)
                if let primaryTitle, let primaryAction {
                    Button(primaryTitle, action: primaryAction)
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .tint(.accentColor)
                        .keyboardShortcut(.defaultAction)
                        .disabled(primaryDisabled || isBusy)
                }
            }
        }
        .padding(AppConfig.UI.extraLargePadding)
        .interactiveDismissDisabled(isBusy)
    }
}
