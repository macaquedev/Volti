import SwiftUI

/// The seven forScore picker segments: the six score groupings plus Setlists.
private enum PickerSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, tags, labels, setlists

    var id: String { rawValue }

    var scoresSegment: ScoresSegment? { ScoresSegment(rawValue: rawValue) }

    var title: String { scoresSegment?.title ?? "Setlists" }

    var isGrouped: Bool { scoresSegment?.isCategory ?? true }

    static var items: [SegmentItem<PickerSegment>] {
        allCases.map { segment in
            switch segment {
            case .tags: SegmentItem(id: segment, image: .overlappingRings, label: segment.title)
            case .setlists: SegmentItem(id: segment, symbol: "music.note.list", label: segment.title)
            case .allScores: SegmentItem(id: segment, symbol: "doc.richtext", label: segment.title)
            default: SegmentItem(id: segment, symbol: segment.scoresSegment?.symbol ?? "", label: segment.title)
            }
        }
    }
}

/// A drilled-in group: scores sharing one composer/genre/tag/label, or the contents of another setlist.
private enum PickerGroup: Hashable {
    case category(String)
    case setlist(Int64)
}

/// The score picker: a titled, indexed, sortable score list; tapping a row adds that score.
struct ScorePickerPane: View {
    let setlistID: Int64?
    let added: Set<Int64>
    let onAdd: ([Score]) -> Void
    let onDone: () -> Void
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @AppStorage("setlistEditor.pickerSegment") private var segment = PickerSegment.allScores
    @State private var collapsedSections = Set<String>()
    @State private var group: PickerGroup?
    @State private var sort = ScoreSort.title
    @State private var query = ""
    @State private var findRevealed = false
    @State private var derived = ScoreListDerived()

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
        case .setlist(let id): library.scores(in: id)
        case nil: library.scoresByTitle
        }
    }

    private var groupRows: [(key: PickerGroup, title: String, count: Int, symbol: String?)] {
        let rows: [(key: PickerGroup, title: String, count: Int, symbol: String?)]
        if let scoresSegment = segment.scoresSegment {
            var counts: [String: Int] = [:]
            for score in library.scores {
                for value in scoresSegment.values(of: score) { counts[value, default: 0] += 1 }
            }
            rows = counts
                .map { (key: PickerGroup.category($0.key), title: $0.key, count: $0.value, symbol: nil) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        } else {
            rows = library.setlists
                .filter { !$0.isFolder && $0.id != setlistID }
                .compactMap { setlist in
                    setlist.id.map { (key: PickerGroup.setlist($0), title: setlist.title,
                                      count: library.items(in: $0).count, symbol: "music.note.list") }
                }
        }
        return query.isEmpty ? rows : rows.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func sectionHeader(_ title: String) -> some View {
        let collapsible = segment == .recent
        let isCollapsed = collapsedSections.contains(title)
        return HStack {
            PanelSectionHeader(title: title)
            Spacer()
            if collapsible {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .padding(.trailing, 20)
            }
        }
        .padding(.leading, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture {
            guard collapsible else { return }
            if isCollapsed { collapsedSections.remove(title) } else { collapsedSections.insert(title) }
        }
        .listRowInsets(EdgeInsets())
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollViewReader { proxy in
                List {
                    header
                        .listRowSeparator(.hidden)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                    if showsGroupList {
                        ForEach(groupRows, id: \.key) { groupRow($0) }
                    } else if derived.sections.isEmpty {
                        ForEach(derived.visible) { row($0) }
                    } else {
                        ForEach(derived.sections) { section in
                            Section {
                                if !collapsedSections.contains(section.letter) {
                                    ForEach(section.rows) { row($0) }
                                }
                            } header: {
                                sectionHeader(section.letter)
                            }
                            .id(section.letter)
                        }
                    }
                }
                .darkPanelList()
                .revealsFindOnPull($findRevealed)
                .overlay {
                    if !showsGroupList, !derived.sections.isEmpty, query.isEmpty {
                        indexStrip(proxy)
                    }
                }
            }
        }
        .onAppear(perform: recompute)
        .onChange(of: library.scoresByTitle) { recompute() }
        .onChange(of: query) { recompute() }
        .onChange(of: sort) { recompute() }
        .onChange(of: segment) {
            group = nil
            query = ""
            recompute()
        }
        .onChange(of: group) { recompute() }
    }

    /// forScore centres the strip a little below the middle of the pane, with roomy letters.
    private func indexStrip(_ proxy: ScrollViewProxy) -> some View {
        let letterHeight: CGFloat = 24
        let total = letterHeight * CGFloat(derived.sections.count)
        return GeometryReader { geometry in
            AlphabetIndexStrip(
                letters: derived.sections.map(\.letter), letterHeight: letterHeight, fontSize: 13
            ) { proxy.scrollTo($0, anchor: .top) }
            .frame(height: total)
            .position(x: geometry.size.width - 15, y: geometry.size.height * 0.566)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if group != nil {
                CircleIconButton(symbol: "chevron.left", label: "Back", fill: Theme.panel.floatingControl) { group = nil }
                    .accessibilityIdentifier("menu.setlist.editor.back")
            }
            Spacer()
            if !showsGroupList || segment == .setlists {
                PickerCapsule {
                    Button { onAdd(showsGroupList ? [] : derived.visible) } label: { PickerCapsuleIcon(symbol: "checkmark.circle") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add All")
                        .accessibilityIdentifier("menu.setlist.editor.addAll")
                    Menu {
                        Section("Sorting") {
                            Picker("Sorting", selection: $sort) {
                                ForEach(ScoreSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            }
                        }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            SidebarTitle(title: groupTitle)
            if findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "menu.setlist.editor.find")
            }
            if group == nil {
                IconSegmentBar(items: PickerSegment.items, selection: $segment)
            }
        }
        .padding(.top, 4)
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
        .accessibilityIdentifier("menu.setlist.editor.group.\(row.title)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
    }

    private func row(_ score: Score) -> some View {
        HStack {
            Text(score.title)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
            Spacer(minLength: 8)
            if let id = score.id, added.contains(id) {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.panel.accent)
                    .padding(.trailing, -11)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .rowAction { onAdd([score]) }
        .accessibilityIdentifier("menu.setlist.editor.pick.\(score.title)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 30)
    }

    private func recompute() {
        derived = .make(
            scores: sourceScores, sort: sort, recentOnly: segment == .recent, query: showsGroupList ? "" : query,
            filter: ScoreFilter(), groupsByLetter: settings.showSectionHeaders)
    }
}
