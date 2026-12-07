import SwiftUI

struct BrowserInstancesPopover: View {
    @Environment(ChromeDetectionService.self) private var chromeService
    let onKill: (ChromeInstance) -> Void

    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            Text("运行中的浏览器实例").font(.headline)
            if chromeService.instances.isEmpty {
                Text("没有运行中的浏览器实例").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack {
                        ForEach(chromeService.instances) { instance in
                            BrowserInstanceRow(instance: instance) { onKill(instance) }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            Divider()
            Button("新增浏览器实例", systemImage: "plus", action: onAdd)
                .buttonStyle(.borderless)
        }
        .padding()
        .frame(width: 380, alignment: .leading)
    }
}
