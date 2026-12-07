import SwiftUI

struct BrowserInstancesPopover: View {
    let instances: [ChromeInstance]
    let onKill: (ChromeInstance) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("运行中的浏览器实例")
                .font(.headline)

            if instances.isEmpty {
                Text("暂无独立的浏览器实例")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(instances) { instance in
                            BrowserInstanceRow(instance: instance) { onKill(instance) }
                                .background(
                                    Color(nsColor: .controlBackgroundColor).opacity(0.75),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(Color.primary.opacity(0.08))
                                )
                        }
                    }
                }
                .frame(maxHeight: 320)
            }

            Divider()

            Button("新增浏览器实例", systemImage: "plus", action: onAdd)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(14)
        .frame(width: 400, alignment: .leading)
    }
}
