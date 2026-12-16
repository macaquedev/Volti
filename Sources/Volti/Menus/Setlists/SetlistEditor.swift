import SwiftUI

/// forScore's full-screen setlist editor: the setlist on the left, a score picker on the right.
struct SetlistEditor: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs
    @Environment(\.dismiss) private var dismiss
    @State private var placeholderName = ""
    @State private var askingPlaceholder = false
    @State private var sort = EditorSort.manual
    @State private var shuffleSeed = UInt64.random(in: .min ... .max)

    @State private var draft: [DraftItem] = []
    @State private var original: [DraftItem] = []
    @State private var selected: UUID?
    @State private var confirmingDiscard = false

    private var items: [DraftItem] { draft }
    private var hasChanges: Bool { draft != original }

    private var shownItems: [DraftItem] {
        func title(_ item: DraftItem) -> String {
            library.score(id: item.scoreID)?.title ?? item.placeholderTitle ?? ""
        }
        switch sort {
        case .manual: return items
        case .title: return items.sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
        case .fresh:
            return items.sorted {
                (library.score(id: $0.scoreID)?.lastOpenedAt ?? .distantPast)
                    < (library.score(id: $1.scoreID)?.lastOpenedAt ?? .distantPast)
            }
        case .shuffle:
            return items.sorted { Self.shuffleKey($0.id, shuffleSeed) < Self.shuffleKey($1.id, shuffleSeed) }
        case .tempo:
            return items.sorted {
                switch (library.score(id: $0.scoreID)?.tempo, library.score(id: $1.scoreID)?.tempo) {
                case let (lhs?, rhs?): lhs < rhs
                case (nil, _?): false
                case (_?, nil): true
                case (nil, nil): false
                }
            }
        }
    }

    private static func shuffleKey(_ id: UUID, _ seed: UInt64) -> UInt64 {
        (UInt64(truncatingIfNeeded: id.hashValue) &+ seed) &* 0x9E37_79B9_7F4A_7C15
    }

    var body: some View {
        HStack(spacing: 0) {
            currentPane
            Rectangle().fill(Theme.panel.separator).frame(width: 1).ignoresSafeArea()
            ScorePickerPane(setlistID: setlist.id, added: Set(items.compactMap(\.scoreID)), onAdd: add, onDone: save)
        }
        .background(Color.black.ignoresSafeArea())
        .panelSurface()
        .onAppear {
            guard original.isEmpty, draft.isEmpty else { return }
            original = library.items(in: setlist.id).map(DraftItem.init)
            draft = original
        }
        .onChange(of: sort) { if sort == .shuffle { shuffleSeed = .random(in: .min ... .max) } }
        .alert("Placeholder", isPresented: $askingPlaceholder) {
            TextField("Name", text: $placeholderName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Add") { addPlaceholder() }
        }
    }

    private var currentPane: some View {
        VStack(spacing: 0) {
            HStack {
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.floatingControl, action: close)
                    .accessibilityIdentifier("menu.setlist.editor.close")
                    .confirmationDialog("Unsaved Changes", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                        Button("Keep Working") {}
                        Button("Do Not Save", role: .destructive) { dismiss() }
                    }
                Spacer()
                PickerCapsule {
                    Menu {
                        Button("Add Current Item", systemImage: "arrow.up.circle") { addCurrent() }
                            .disabled(tabs.active == nil)
                        Button("Add Placeholder", systemImage: "circle.dashed") {
                            placeholderName = ""
                            askingPlaceholder = true
                        }
                    } label: { PickerCapsuleIcon(symbol: "plus.circle") }
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("menu.setlist.editor.add")
                    Menu {
                        Section("Sorting") {
                            Picker("Sorting", selection: $sort) {
                                ForEach(EditorSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            }
                        }
                    } label: { PickerCapsuleIcon(symbol: "ellipsis.circle") }
                        .menuOrder(.fixed)
                        .tint(Theme.panel.primaryText)
                        .accessibilityLabel("Sorting")
                        .accessibilityIdentifier("menu.setlist.editor.sort")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            List {
                SidebarTitle(title: setlist.title)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                ForEach(shownItems) { item in
                    let score = library.score(id: item.scoreID)
                    Text(score?.title ?? item.placeholderTitle ?? "Missing score")
                        .font(.system(size: 17))
                        .italic(score == nil)
                        .foregroundStyle(score == nil ? Theme.panel.secondaryText : Theme.panel.primaryText)
                        .frame(minHeight: 56, alignment: .leading)
                        .padding(.leading, 12)
                        .listRowSeparatorTint(Theme.panel.separator)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(selected == item.id ? Theme.panel.accent.opacity(0.25) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { selected = selected == item.id ? nil : item.id }
                        .accessibilityIdentifier("menu.setlist.editor.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
                }
                .onDelete { offsets in
                    let ids = Set(offsets.map { shownItems[$0].id })
                    draft.removeAll { ids.contains($0.id) }
                    if let selected, ids.contains(selected) { self.selected = nil }
                }
                .onMove(perform: sort == .manual ? { source, destination in
                    draft.move(fromOffsets: source, toOffset: destination)
                } : nil)
            }
            .darkPanelList()
            .environment(\.editMode, .constant(.active))
        }
    }

    private func close() {
        if hasChanges { confirmingDiscard = true } else { dismiss() }
    }

    private func save() {
        guard hasChanges, let setlistID = setlist.id else { return dismiss() }
        let entries = draft.map { (scoreID: $0.scoreID, placeholderTitle: $0.placeholderTitle) }
        let collections = app.collections
        Task {
            try? await collections.replaceItems(in: setlistID, with: entries)
            dismiss()
        }
    }

    /// With a setlist item selected, the next library tap replaces it, as in forScore.
    private func add(_ scores: [Score]) {
        let new = scores.map { DraftItem(scoreID: $0.id, placeholderTitle: nil) }
        if let selected, scores.count == 1, let index = draft.firstIndex(where: { $0.id == selected }) {
            draft[index] = new[0]
        } else {
            draft.append(contentsOf: new)
        }
        selected = nil
    }

    private func addCurrent() {
        if let score = tabs.active?.score { add([score]) }
    }

    private func addPlaceholder() {
        let name = placeholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        draft.append(DraftItem(scoreID: nil, placeholderTitle: name))
    }
}

private struct DraftItem: Identifiable, Equatable {
    let id = UUID()
    var scoreID: Int64?
    var placeholderTitle: String?

    init(scoreID: Int64?, placeholderTitle: String?) {
        self.scoreID = scoreID
        self.placeholderTitle = placeholderTitle
    }

    init(_ item: SetlistItem) { self.init(scoreID: item.scoreID, placeholderTitle: item.placeholderTitle) }
}

private enum EditorSort: String, CaseIterable, Identifiable {
    case manual, title, fresh, shuffle, tempo

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .manual: "list.bullet"
        case .title: "a.circle"
        case .fresh: "arrow.up"
        case .shuffle: "shuffle"
        case .tempo: "metronome"
        }
    }
}

struct PickerCapsule<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, 6)
            .background(Theme.panel.floatingControl, in: Capsule())
    }
}

struct PickerCapsuleIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 52, height: 44)
            .contentShape(Rectangle())
    }
}

