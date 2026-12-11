import SwiftUI

struct EditModeButton: View {
    @Binding var editMode: EditMode

    var body: some View {
        Button {
            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
        } label: {
            if editMode.isEditing {
                Text("Done").fontWeight(.semibold)
            } else {
                Image(systemName: "list.bullet")
            }
        }
        .accessibilityLabel(editMode.isEditing ? "Done" : "Edit")
        .accessibilityIdentifier("menu.editMode")
    }
}

extension EditMode {
    var isEditing: Bool { self != .inactive }
}
