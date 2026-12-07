import SwiftUI
import UniformTypeIdentifiers

private struct ProjectInputFieldSurfaceModifier: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, AppConfig.UI.mediumPadding)
            .frame(height: height)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: AppConfig.UI.mediumCornerRadius)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
    }
}

extension View {
    func projectInputFieldSurface(height: CGFloat = 44) -> some View {
        modifier(ProjectInputFieldSurfaceModifier(height: height))
    }
}

struct InteractivePathField<TrailingContent: View>: View {
    let leadingSystemImage: String
    var editablePath: Binding<String>?
    var text: String?
    let placeholder: String
    var height: CGFloat = 44
    let browse: () -> Void
    var onDropStarted: () -> Void = {}
    let onFile: (Result<URL, Error>) -> Void
    @ViewBuilder let trailingContent: () -> TrailingContent
    @State private var pendingDrop = PendingPathDrop()

    var body: some View {
        HStack(spacing: AppConfig.UI.mediumSpacing) {
            Image(systemName: leadingSystemImage).foregroundStyle(Color.accentColor)
            if let editablePath {
                TextField(placeholder, text: pendingDrop.editableBinding(editablePath))
                    .textFieldStyle(.plain)
            } else {
                Button(action: choose) {
                    Text(text ?? placeholder)
                        .foregroundStyle(text == nil ? Color.secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            trailingContent()
            Button("浏览", action: choose)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        }
        .projectInputFieldSurface(height: height)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            let id = pendingDrop.begin()
            onDropStarted()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    guard pendingDrop.accept(id) else { return }
                    if let url, url.isFileURL { onFile(.success(url)) }
                    else { onFile(.failure(error ?? CocoaError(.fileReadUnknown))) }
                }
            }
            return true
        }
    }

    private func choose() {
        pendingDrop.cancel()
        browse()
    }
}

final class PendingPathDrop {
    private var current: UUID?

    func editableBinding(_ path: Binding<String>) -> Binding<String> {
        Binding(get: { path.wrappedValue }, set: { value in
            self.cancel()
            path.wrappedValue = value
        })
    }

    func begin() -> UUID {
        let id = UUID()
        current = id
        return id
    }

    func cancel() { current = nil }

    func accept(_ id: UUID) -> Bool {
        guard current == id else { return false }
        current = nil
        return true
    }
}
