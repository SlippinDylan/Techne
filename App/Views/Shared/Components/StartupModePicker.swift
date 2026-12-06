import SwiftUI

struct StartupModePicker: View {
    let modes: [ProjectStartupMode]
    let selectedModeID: String?
    let isDisabled: Bool
    let onSelect: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading) {
            ForEach(modes) { mode in
                let selected = mode.id == selectedModeID
                InlineCapsuleChip(title: mode.displayName, indicator: selected ? "checkmark" : nil, isSelected: selected) {
                    if !selected { onSelect(mode.id) }
                }
            }
        }
        .disabled(isDisabled)
    }
}
