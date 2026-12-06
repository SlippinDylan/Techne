import SwiftUI
import Testing
@testable import Techne

struct InteractivePathFieldTests {
    @Test
    func manualEditSupersedesPendingDrop() {
        let pending = PendingPathDrop()
        var path = ""
        let field = pending.editableBinding(Binding(get: { path }, set: { path = $0 }))
        let firstDrop = pending.begin()
        field.wrappedValue = "/manual"
        if pending.accept(firstDrop) { path = "/dropped" }
        #expect(path == "/manual")
    }
}
