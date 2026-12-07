import SwiftUI

struct StartupModePicker: View {
    let modes: [ProjectStartupMode]
    let selectedModeID: String?
    let isDisabled: Bool
    let onSelect: (String) -> Void

    var body: some View {
        Picker("当前启动模式", selection: Binding(get: { selectedModeID }, set: { id in
            if let id, id != selectedModeID { onSelect(id) }
        })) {
            ForEach(modes) { mode in
                Text(mode.displayTitle).tag(Optional(mode.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .disabled(isDisabled || modes.count < 2)
        .help("当前启动模式")
    }
}
