import SwiftUI

/// forScore's full-screen setlist editor: the setlist on the left, a score picker on the right.
struct SetlistEditor: View {
    let destination: SetlistDestination
    private var setlist: Setlist { destination.list }
    let replacingItemID: Int64?
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @Environment(TabsModel.self) private var tabs
    @Environment(\.dismiss) private var dismiss
    @State private var askingPlaceholder = false
    @State private var sort = SetlistItemSort.manual
    @State private var shuffleSeed = UInt64.random(in: .min ... .max)

    @State private var draft: [DraftItem] = []
    @State private var original: [DraftItem] = []
    @State private var selected: UUID?
    @State private var confirmingDiscard = false
    @State private var saving = false
    @State private var saveError: String?

    private var hasChanges: Bool { draft != original }

    private var shownItems: SetlistItemSort.Order<DraftItem> {
        sort.arrange(draft, library: library, seed: shuffleSeed,
                     scoreID: \.scoreID, placeholder: \.placeholderTitle, identity: { $0.id.hashValue })
    }

    var body: some View {
        HStack(spacing: 0) {
            currentPane
            Rectangle().fill(Theme.panel.separator).frame(width: 1).ignoresSafeArea()
            ScorePickerPane(setlistID: setlist.id, added: Set(draft.compactMap(\.scoreID)), onAdd: { [draft, selected] scores in
                // An Add All confirmation belongs to the exact draft and occurrence that opened it.
                guard self.draft == draft, self.selected == selected else { return }
                add(scores)
            }, onDone: save)
        }
        .background(Theme.panel.sidebar.ignoresSafeArea())
        .panelSurface()
        .panelPresentation()
        .disabled(saving)
        .alert("Could Not Save Setlist", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .onAppear {
            guard original.isEmpty, draft.isEmpty else { return }
            original = library.items(in: setlist.id).map(DraftItem.init)
            draft = original
            // The list may have been reordered in another window since Replace was tapped.
            if let replacingItemID {
                selected = draft.first { $0.record.id == replacingItemID }?.id
            }
        }
        .onChange(of: sort) { if sort == .shuffle { shuffleSeed = .random(in: .min ... .max) } }
        .background {
            PanelPrompt(isPresented: $askingPlaceholder, title: "Add Placeholder",
                        initialValue: "", action: "OK", configureField: { $0.placeholder = "Name" },
                        submit: addPlaceholder)
                .frame(width: 0, height: 0)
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
                PickerCapsule(inset: 0) {
                    Menu {
                        Button("Add Current Item", systemImage: "mappin.circle") { addCurrent() }
                            .disabled(tabs.active == nil)
                        Button("Add Placeholder", systemImage: "circle.dashed") { askingPlaceholder = true }
                    } label: { PickerCapsuleIcon(symbol: "plus.circle") }
                        .menuOrder(.fixed)
                        .tint(Theme.panel.primaryText)
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("menu.setlist.editor.add")
                    Menu {
                        Section("Sorting") {
                            Picker("Sorting", selection: $sort) {
                                ForEach(sort.choices(in: library.scoreSorts)) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            }
                        }
                    } label: { PickerCapsuleIcon(symbol: "ellipsis.circle") }
                        .menuOrder(.fixed)
                        .tint(Theme.panel.primaryText)
                        .accessibilityLabel("Sorting")
                        .accessibilityIdentifier("menu.setlist.editor.sort")
                }
                .overlay(Capsule().strokeBorder(Theme.panel.controlOutline).allowsHitTesting(false))
            }
            .padding(.horizontal, 10)
            .frame(height: 52, alignment: .top)
            List {
                SidebarTitle(title: setlist.title)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                shownItems.listRows(showHeaders: settings.showSectionHeaders) { displayed in
                    ForEach(displayed) { item in
                        let score = library.score(id: item.scoreID)
                        ScoreRowLabel(score: score, placeholder: item.placeholderTitle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 16)
                            .listRowSeparatorTint(Theme.panel.separator)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
                            .listRowBackground(selected == item.id ? Theme.panel.accent.opacity(0.12) : Color.clear)
                            .contentShape(Rectangle())
                            .rowAction { selected = selected == item.id ? nil : item.id }
                            .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                            .accessibilityIdentifier("menu.setlist.editor.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
                    }
                    .onDelete { offsets in
                        let ids = Set(offsets.map { displayed[$0].id })
                        draft.removeAll { ids.contains($0.id) }
                        if let selected, ids.contains(selected) { self.selected = nil }
                    }
                    .onMove(perform: sort == .manual ? { source, destination in
                        draft.move(fromOffsets: source, toOffset: destination)
                    } : nil)
                }
            }
            .darkPanelList()
            // The system reorder grip sits outside listRowInsets.
            .padding(.trailing, 12)
            .setlistRefresh(sort, seed: $shuffleSeed)
            .environment(\.editMode, .constant(.active))
        }
    }

    private func close() {
        if hasChanges { confirmingDiscard = true } else { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        guard hasChanges else { return dismiss() }
        let baseline = original.map(\.record)
        let rows = draft.map(\.record)
        saving = true
        Task {
            defer { saving = false }
            do {
                try await app.collections.saveItems(in: destination, replacing: baseline, with: rows)
                dismiss()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    private func add(_ scores: [Score]) {
        guard !saving, let id = setlist.id else { return }
        DraftItem.add(scores, in: id, to: &draft, replacing: &selected)
    }

    private func addCurrent() {
        if let score = tabs.active?.score { add([score]) }
    }

    private func addPlaceholder(_ placeholderName: String) {
        let name = placeholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let id = setlist.id else { return }
        draft.append(DraftItem(SetlistItem(setlistID: id, placeholderTitle: name, position: 0)))
    }
}

private struct DraftItem: Identifiable, Equatable {
    let id = UUID()
    let record: SetlistItem
    var scoreID: Int64? { record.scoreID }
    var placeholderTitle: String? { record.placeholderTitle }

    init(_ record: SetlistItem) { self.record = record }

    /// Replace exactly one occurrence in manual order. Confirming zero matches removes it.
    static func add(_ scores: [Score], in setlistID: Int64, to draft: inout [Self], replacing selected: inout UUID?) {
        guard scores.allSatisfy({ $0.id != nil }) else { return }
        let additions = scores.map { Self(SetlistItem(setlistID: setlistID, scoreID: $0.id, position: 0)) }
        if let target = selected {
            guard let index = draft.firstIndex(where: { $0.id == target }) else { return }
            draft.replaceSubrange(index...index, with: additions)
            selected = nil
        } else {
            draft.append(contentsOf: additions)
        }
    }
}

enum SetlistItemSort: Hashable, CaseIterable, Identifiable {
    case manual, title, fresh, shuffle, metadata(ScoreSort)

    var id: Self { self }
    static let allCases: [Self] = [.manual, .title, .fresh, .shuffle]
        + ScoreSort.allCases.filter { $0 != .title && $0 != .newest }.map(Self.metadata)

    func choices(in available: Set<ScoreSort>) -> [Self] {
        Self.allCases.filter { mode in
            guard case .metadata(let field) = mode else { return true }
            return self == mode || available.contains(field)
        }
    }

    var title: String {
        switch self {
        case .manual: "Manual"
        case .title: ScoreSort.title.title
        case .fresh: "Fresh"
        case .shuffle: "Shuffle"
        case .metadata(let field): field.title
        }
    }

    var usesDots: Bool {
        if case .metadata(let field) = self { return field.usesDots }
        return false
    }

    struct Order<Row: Identifiable> {
        let rows: [Row]
        let sections: [IndexedSection<Row>]
    }

    /// Keep the actual occurrences, including the UUIDs of unsaved rows. Playback
    /// and views with hidden headings must follow the same order as the sections.
    @MainActor func arrange<Row: Identifiable>(
        _ items: [Row], library: LibraryModel, seed: UInt64,
        scoreID: (Row) -> Int64?, placeholder: (Row) -> String?, identity: (Row) -> Int
    ) -> Order<Row> {
        func score(_ item: Row) -> Score? { library.score(id: scoreID(item)) }
        func title(_ item: Row) -> String { score(item)?.title ?? placeholder(item) ?? "" }
        let ordered: [Row]
        switch self {
        case .manual: ordered = items
        case .title: ordered = SortKey.ordered(items, ignoreArticles: library.ignoreArticles, by: title)
        case .fresh:
            ordered = items.sorted {
                (score($0)?.lastOpenedAt ?? .distantPast) < (score($1)?.lastOpenedAt ?? .distantPast)
            }
        case .shuffle:
            ordered = items.sorted { Self.shuffleKey(identity($0), seed) < Self.shuffleKey(identity($1), seed) }
        case .metadata(let column):
            if column.groupsMetadata {
                // Ties use title order. Unrated scores precede placeholders in the missing group.
                let pairs = items.map { (row: $0, score: score($0)) }
                let scores = SortKey.ordered(pairs.filter { $0.score != nil }, ignoreArticles: library.ignoreArticles,
                                             by: { $0.score?.title ?? "" })
                ordered = column.ordered(scores, score: { $0.score }).map { $0.row }
                    + pairs.filter { $0.score == nil }.map { $0.row }
            } else {
                ordered = column.ordered(items, score: score)
            }
        }
        let sections: [IndexedSection<Row>]
        switch self {
        case .title:
            sections = SectionBuilder.orderedGroups(ordered) {
                SortKey.sectionLetter(title($0), ignoreArticles: library.ignoreArticles)
            }
        case .metadata(let column):
            sections = column.sections(for: ordered, score: score)
        default:
            sections = []
        }
        guard !sections.isEmpty else { return Order(rows: ordered, sections: []) }
        return Order(rows: sections.flatMap(\.rows), sections: sections)
    }

    private static func shuffleKey(_ identity: Int, _ seed: UInt64) -> UInt64 {
        // Mix each identity with the seed. Adding a constant only rotates the old order.
        var hasher = Hasher()
        hasher.combine(seed)
        hasher.combine(identity)
        return UInt64(truncatingIfNeeded: hasher.finalize())
    }

    var symbol: String {
        switch self {
        case .manual: "list.bullet"
        case .fresh: "arrow.up"
        case .shuffle: "shuffle"
        case .title: ScoreSort.title.symbol
        case .metadata(let field): field.symbol
        }
    }
}

extension SetlistItemSort.Order {
    @MainActor @ViewBuilder
    func listRows<Content: View>(showHeaders: Bool, @ViewBuilder content: @escaping ([Row]) -> Content) -> some View {
        if !showHeaders || sections.isEmpty {
            content(rows)
        } else {
            ForEach(sections) { section in
                Section {
                    content(section.rows)
                } header: {
                    PanelSectionHeader(title: section.letter, size: 17)
                        .panelSectionHeader(leading: 20, background: Theme.panel.sidebar)
                }
                .id(section.letter)
            }
        }
    }
}

struct PickerCapsule<Content: View>: View {
    var inset: CGFloat = 6
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, inset)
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


extension View {
    @ViewBuilder
    func setlistRefresh(_ sort: SetlistItemSort, seed: Binding<UInt64>) -> some View {
        if sort == .shuffle {
            refreshable {
                await MainActor.run { seed.wrappedValue = .random(in: .min ... .max) }
            }
        } else { self }
    }
}
