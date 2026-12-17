import SwiftUI

/// The seven forScore picker segments: the six score groupings plus Setlists.
enum PickerSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, tags, labels, setlists

    var id: String { rawValue }

    var scoresSegment: ScoresSegment? { ScoresSegment(rawValue: rawValue) }

    var title: String { scoresSegment?.title ?? FilterCategory.setlists.title }

    var isGrouped: Bool { scoresSegment?.isCategory ?? true }

    static var libraryItems: [SegmentItem<PickerSegment>] {
        ScoresSegment.items.compactMap { item in
            PickerSegment(rawValue: item.id.rawValue).map { SegmentItem(id: $0, image: item.image, label: item.label, defaultLabel: item.defaultLabel) }
        }
    }

    static var setlistItem: SegmentItem<PickerSegment> {
        SegmentItem(id: .setlists, descriptor: FilterCategory.setlists.descriptor)
    }

    static var items: [SegmentItem<PickerSegment>] {
        libraryItems.map { item in
            item.id == .allScores ? SegmentItem(id: item.id, symbol: "doc.richtext", label: item.label) : item
        } + [setlistItem]
    }
}

/// A drilled-in group: scores sharing one composer/genre/tag/label, or the contents of another setlist.
private enum PickerGroup: Hashable {
    case category(String)
    case setlist(Int64)
}

/// The score picker: a titled, indexed, sortable score list; tapping a row adds that score.
struct ScorePickerPane: View {
    @Environment(LibraryModel.self) private var library
    let setlistID: Int64?
    let added: Set<Int64>
    let onAdd: ([Score]) -> Void
    let onDone: () -> Void
    @AppStorage("setlistEditor.pickerSegment") private var segment = PickerSegment.allScores
    @State private var sort = ScoreSort.title
    @State private var askingAddAll = false
    @State private var addAllRequest: UUID?

    var body: some View {
        ScorePickerList(context: .setlist(setlistID), segment: $segment, sort: $sort,
                        isSelected: added.contains, select: { onAdd([$0]) }) { _, back, scores in
            topBar(back: back, scores: scores)
        }
    }

    private func addAllButton(_ scores: [Score]?) -> some View {
        Button {
            guard scores != nil, !askingAddAll else { return }
            addAllRequest = UUID()
            askingAddAll = true
        } label: { PickerCapsuleIcon(symbol: "checkmark.circle") }
            .buttonStyle(.plain)
            .accessibilityLabel("Add All")
            .accessibilityIdentifier("menu.setlist.editor.addAll")
            .disabled(scores == nil)
            .background {
                // PanelPrompt clears its presentation binding before invoking submit.
                let request = addAllRequest
                PanelPrompt(isPresented: $askingAddAll, title: "Add All", message: "Are you sure?",
                            action: "Add All", destructive: true, style: .actionSheet, anchor: .controlColumn) { _ in
                    guard let scores, let request, request == addAllRequest else { return }
                    addAllRequest = nil
                    onAdd(scores)
                }
            }
            .onChange(of: scores) { addAllRequest = nil }
            .onDisappear {
                addAllRequest = nil
                askingAddAll = false
            }
    }

    private func topBar(back: (() -> Void)?, scores: [Score]?) -> some View {
        HStack(spacing: 10) {
            if let back {
                CircleIconButton(symbol: "chevron.left", label: "Back", fill: Theme.panel.floatingControl, action: back)
                    .accessibilityIdentifier("menu.setlist.editor.back")
            }
            Spacer()
            if scores != nil || segment == .setlists {
                PickerCapsule {
                    addAllButton(scores)
                    Menu {
                        ScoreSortingSection(selection: $sort)
                    } label: { PickerCapsuleIcon(symbol: "ellipsis.circle") }
                        .menuOrder(.fixed)
                        .tint(Theme.panel.primaryText)
                        .accessibilityLabel("More")
                }
            }
            Button(action: onDone) {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Theme.panel.primaryText)
                    .frame(width: 44, height: 44)
                    .background(Theme.panel.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done")
            .accessibilityIdentifier("menu.setlist.editor.done")
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }
}

/// Both pickers browse the same groups, rows and search results. The caller
/// handles taps, and gets the visible scores (nil while browsing categories).
struct ScorePickerList<TopBar: View>: View {
    enum Context {
        case setlist(Int64?)
        case library
        case destination

        var isLibrary: Bool { if case .setlist = self { false } else { true } }
        var isDestination: Bool { if case .destination = self { true } else { false } }
        var segments: [SegmentItem<PickerSegment>] {
            switch self {
            case .library: PickerSegment.libraryItems
            case .destination: PickerSegment.libraryItems + [PickerSegment.setlistItem]
            case .setlist: PickerSegment.items
            }
        }
        var setlistID: Int64? { if case .setlist(let id) = self { id } else { nil } }
        var identifier: String { isDestination ? "menu.buttons.item" : isLibrary ? "rearrange.insert" : "menu.setlist.editor" }
    }

    let context: Context
    @Binding var segment: PickerSegment
    @Binding var sort: ScoreSort
    var filter = ScoreFilter()
    let isSelected: (Int64) -> Bool
    let select: (Score) -> Void
    @ViewBuilder let topBar: (String, (() -> Void)?, [Score]?) -> TopBar
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @State private var collapsedSections = Set<String>()
    @State private var group: PickerGroup?
    @State private var query = ""
    @State private var findRevealed = false
    @State private var derived = ScoreListDerived()

    private var inset: CGFloat { context.isLibrary ? 16 : 20 }
    private var showsGroupList: Bool { segment.isGrouped && group == nil }

    private var groupTitle: String {
        switch group {
        case .category(let name): name
        case .setlist(let id): library.setlists.first { $0.id == id }?.title ?? "Setlist"
        case nil: segment.title
        }
    }

    private var sourceScores: [Score] {
        switch group {
        case .category(let name):
            library.scoresByTitle.filter { segment.scoresSegment?.values(of: $0).contains(name) == true }
        case .setlist(let id):
            SortKey.ordered(library.scores(in: id), ignoreArticles: library.ignoreArticles)
        case nil: library.scoresByTitle
        }
    }

    private var groupRows: [(key: PickerGroup, title: String, count: Int, symbol: String?)] {
        if let scoresSegment = segment.scoresSegment {
            guard let category = scoresSegment.category else { return [] }
            return category.rows(in: library.scores.lazy.filter(filter.matches), empty: .hidden,
                                 query: query, ignoreArticles: library.ignoreCategoryArticles)
                .map { (key: PickerGroup.category($0.name), title: $0.name, count: $0.count, symbol: nil) }
        }
        return library.flatSetlists(for: sort == .title ? .alphabetical : .manual,
                                    matching: query, excluding: context.setlistID)
            .compactMap { setlist in
                setlist.id.map { (key: PickerGroup.setlist($0), title: setlist.title,
                                  count: library.unsortedItems(in: $0).count, symbol: "music.note.list") }
            }
    }

    private func sectionHeader(_ title: String) -> some View {
        let collapsible = segment == .recent
        let isCollapsed = collapsedSections.contains(title)
        return HStack {
            ScoreSectionHeader(title: title, usesDots: sort.usesDots && !collapsible, size: context.isLibrary ? 17 : 20)
            Spacer()
            if collapsible {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .padding(.trailing, 20)
            }
        }
        .padding(.leading, inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(context.isDestination ? Theme.panel.card : Theme.panel.sidebar)
        .contentShape(Rectangle())
        .onTapGesture {
            guard collapsible else { return }
            if isCollapsed { collapsedSections.remove(title) } else { collapsedSections.insert(title) }
        }
        .listRowInsets(EdgeInsets())
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar(groupTitle, group == nil ? nil : { group = nil }, showsGroupList ? nil : derived.visible)
            ScrollViewReader { proxy in
                List {
                    if !context.isLibrary || group == nil || findRevealed || !query.isEmpty {
                        header
                            .listRowSeparator(.hidden)
                            .panelListRow(insetLeading: inset)
                            .padding(.trailing, inset)
                    }
                    if showsGroupList {
                        ForEach(groupRows, id: \.key) { groupRow($0) }
                    } else if derived.sections.isEmpty {
                        scoreRows(derived.visible)
                    } else {
                        ForEach(derived.sections) { section in
                            Section {
                                if !collapsedSections.contains(section.letter) {
                                    scoreRows(section.rows)
                                }
                            } header: {
                                sectionHeader(section.letter)
                            }
                            .id(section.letter)
                        }
                    }
                    if context.isLibrary && !context.isDestination {
                        Color.clear.frame(height: 86).listRowSeparator(.hidden).panelListRow()
                    }
                }
                .darkPanelList()
                .revealsFindOnPull($findRevealed)
                .overlay {
                    if !showsGroupList, AlphabetIndexLayout.isVisible(sectionCount: derived.sections.count, dots: sort.usesDots, searching: !query.isEmpty),
                       !context.isLibrary || (settings.showIndexStrip && segment != .recent) {
                        indexStrip(proxy)
                    }
                }
            }
        }
        .onAppear { recompute() }
        .onChange(of: library.scoresByTitle) { recompute() }
        .onChange(of: library.setlistItems) {
            if case .setlist = group { recompute() }
        }
        .onChange(of: query) { recompute() }
        .onChange(of: sort) { recompute() }
        .onChange(of: filter) { recompute() }
        .onChange(of: library.ignoreArticles) { recompute() }
        .onChange(of: segment) {
            group = nil
            query = ""
            recompute()
        }
        .onChange(of: group) { recompute() }
    }

    /// forScore centres the strip a little below the middle of the pane, with roomy letters.
    private func indexStrip(_ proxy: ScrollViewProxy) -> some View {
        let letterHeight: CGFloat = sort.usesDots ? 19 : 24
        let total = letterHeight * CGFloat(derived.sections.count)
        return GeometryReader { geometry in
            // The insert card leaves room above and below for the two floating controls.
            let available = min(368, max(0, geometry.size.height - 120))
            AlphabetIndexStrip(
                letters: derived.sections.map(\.letter), letterHeight: context.isLibrary ? 23 : letterHeight,
                fontSize: context.isLibrary ? 11 : 13, abbreviates: context.isLibrary, dots: sort.usesDots
            ) { proxy.scrollTo($0, anchor: .top) }
            .frame(height: context.isLibrary ? available : total)
            .position(x: geometry.size.width - (context.isLibrary ? 8 : 15),
                      y: geometry.size.height * (context.isLibrary ? 0.53 : 0.566))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !context.isLibrary { SidebarTitle(title: groupTitle) }
            if findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "\(context.identifier).find")
            }
            if group == nil {
                IconSegmentBar(items: context.segments, selection: $segment)
            }
        }
        .padding(.top, context.isLibrary ? 10 : 4)
        .padding(.bottom, 10)
    }

    private func groupRow(_ row: (key: PickerGroup, title: String, count: Int, symbol: String?)) -> some View {
        HStack(spacing: 14) {
            if let symbol = row.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Text(row.count == 1 ? "1 Item" : "\(row.count) Items")
                    .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.panel.tertiaryText)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .rowAction {
            query = ""
            group = row.key
        }
        .accessibilityIdentifier("\(context.identifier).group.\(row.title)")
        .panelListRow(insetLeading: inset)
        .padding(.trailing, 20)
    }

    @ViewBuilder
    private func scoreRows(_ scores: [Score]) -> some View {
        if case .setlist = group {
            // A score can appear more than once in the same setlist section.
            ForEach(Array(scores.enumerated()), id: \.offset) { _, score in row(score) }
        } else {
            ForEach(scores) { row($0) }
        }
    }

    // The setlist picker disambiguates Items by their owning score. Keep the
    // original entry for selection, filtering and the left-hand draft.
    private func pickerLabel(_ score: Score, parent: Score?) -> ScoreRowLabel {
        var display = score
        if let parent { display.title += " (\(parent.title))" }
        return ScoreRowLabel(score: display)
    }

    @ViewBuilder
    private func row(_ score: Score) -> some View {
        let showItem = !context.isLibrary && score.isItemBookmark
        HStack {
            pickerLabel(score, parent: showItem ? library.document(for: score) : nil)
            Spacer(minLength: 8)
            if let id = score.id, isSelected(id) {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.panel.accent)
                    .padding(.trailing, context.isLibrary || showItem ? 0 : -11)
            }
            if showItem {
                Image(systemName: score.rowInfoSymbol)
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.panel.inactiveGlyph)
                    .frame(width: 24)
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .rowAction { select(score) }
        .accessibilityIdentifier("\(context.identifier).pick.\(score.title)")
        .panelListRow(insetLeading: inset)
        .padding(.trailing, context.isLibrary ? 20 : (showItem ? 18 : 30))
    }

    private func recompute() {
        // Group roots display counts and offer no Add All target. Derive rows only after drilling in.
        guard !showsGroupList else {
            if !derived.visible.isEmpty { derived = ScoreListDerived() }
            return
        }
        derived = .make(
            scores: sourceScores, sort: sort, recentOnly: segment == .recent, query: query,
            filter: filter, groupsByLetter: settings.showSectionHeaders, ignoreArticles: library.ignoreArticles)
    }
}
