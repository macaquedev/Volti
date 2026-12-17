import SwiftUI

struct LibrarySortOptions: View {
    @AppStorage(LibrarySnapshot.titleOrderKey) private var sortByTitle = false

    var body: some View {
        Section("Sorting") {
            Picker("Sorting", selection: $sortByTitle) {
                Label("Manual", systemImage: "list.number").tag(false)
                Label("Title", systemImage: "a.circle").tag(true)
            }
            .pickerStyle(.inline)
        }
    }
}

extension LibraryMembershipDraft {
    var edits: LibraryEdits? {
        changes.map { LibraryEdits(original: $0.original, desired: $0.desired, openingMembers: openingMembers) }
    }
}

struct LibraryPane: View {
    @Environment(LibraryModel.self) private var library
    @Binding var draft: LibraryMembershipDraft
    @State private var query = ""

    var body: some View {
        VStack(spacing: 10) {
            FindField(text: $query, prompt: "Search", identifier: "menu.metadata.librarySearch", glass: true)
                .padding(.horizontal, 20)
            List {
                ForEach(library.orderedLibraries.filter { matches($0.title) }) { item in
                    row(item.title, id: item.id)
                }
                if matches("No Libraries") { row("No Libraries", id: nil) }
            }
            .darkPanelList()
            .contentMargins(.leading, 40, for: .scrollContent)
            .contentMargins(.trailing, 50, for: .scrollContent)
        }
    }

    private func matches(_ title: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query)
    }

    private func row(_ title: String, id: Int64?) -> some View {
        let selection = draft.selection(for: id)
        return HStack(spacing: 16) {
            Image(systemName: id == nil ? "nosign" : "book.closed")
                .font(.system(size: 22))
                .frame(width: 24)
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
                .lineLimit(1)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
            if selection != .none {
                Image(systemName: selection == .mixed ? "minus" : "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 24)
            }
        }
        .foregroundStyle(Theme.panel.accent)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .rowAction { draft.toggle(id) }
        .accessibilityAddTraits(selection == .all ? .isSelected : [])
        .accessibilityValue(selection == .mixed ? "Mixed" : "")
        .accessibilityIdentifier("menu.metadata.library.\(id.map(String.init) ?? "none")")
        .panelListRow()
    }
}
