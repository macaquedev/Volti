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

    private var items: [SetlistItem] { library.items(in: setlist.id) }

    var body: some View {
        HStack(spacing: 0) {
            currentPane
            Rectangle().fill(Theme.panel.separator).frame(width: 1).ignoresSafeArea()
            ScorePickerPane(onAdd: add, onDone: { dismiss() })
        }
        .background(Color.black.ignoresSafeArea())
        .panelSurface()
        .alert("Placeholder", isPresented: $askingPlaceholder) {
            TextField("Name", text: $placeholderName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Add") { addPlaceholder() }
        }
    }

    private var currentPane: some View {
        VStack(spacing: 0) {
            HStack {
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.floatingControl) { dismiss() }
                    .accessibilityIdentifier("menu.setlist.editor.close")
                Spacer()
                PickerCapsule {
                    Menu {
                        Button("Add Current Item", systemImage: "arrow.up.circle") { addCurrent() }
                            .disabled(tabs.active == nil)
                        Button("Add Placeholder", systemImage: "circle.dashed") {
                            placeholderName = ""
                            askingPlaceholder = true
                        }
                    } label: { PickerCapsuleIcon(symbol: "plus") }
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("menu.setlist.editor.add")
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
                ForEach(items) { item in
                    let score = library.score(id: item.scoreID)
                    Text(score?.title ?? item.placeholderTitle ?? "Missing score")
                        .font(.system(size: 17))
                        .italic(score == nil)
                        .foregroundStyle(score == nil ? Theme.panel.secondaryText : Theme.panel.primaryText)
                        .frame(minHeight: 56, alignment: .leading)
                        .padding(.leading, 12)
                        .panelListRow()
                        .accessibilityIdentifier("menu.setlist.editor.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { items[$0].id }
                    let collections = app.collections
                    Task { try? await collections.removeItems(ids: ids) }
                }
                .onMove { source, destination in
                    var ids = items.compactMap(\.id)
                    ids.move(fromOffsets: source, toOffset: destination)
                    let collections = app.collections
                    Task { try? await collections.reorderItems(ids) }
                }
            }
            .darkPanelList()
            .environment(\.editMode, .constant(.active))
        }
    }

    private func add(_ scores: [Score]) {
        guard let setlistID = setlist.id else { return }
        let ids = scores.compactMap(\.id)
        let collections = app.collections
        Task { try? await collections.append(scoreIDs: ids, to: setlistID) }
    }

    private func addCurrent() {
        if let score = tabs.active?.score { add([score]) }
    }

    private func addPlaceholder() {
        let name = placeholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let setlistID = setlist.id else { return }
        let collections = app.collections
        Task { try? await collections.appendPlaceholder(name, to: setlistID) }
    }
}

private struct PickerCapsule<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, 6)
            .background(Theme.panel.floatingControl, in: Capsule())
    }
}

private struct PickerCapsuleIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 52, height: 44)
            .contentShape(Rectangle())
    }
}

/// The score picker: a titled, indexed, sortable score list; tapping a row adds that score.
struct ScorePickerPane: View {
    let onAdd: ([Score]) -> Void
    let onDone: () -> Void
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @State private var segment = ScoresSegment.allScores
    @State private var sort = ScoreSort.title
    @State private var query = ""
    @State private var findRevealed = false
    @State private var derived = ScoreListDerived()

    private static let segments: [SegmentItem<ScoresSegment>] = ScoresSegment.items.filter { !$0.id.isCategory }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollViewReader { proxy in
                List {
                    header
                        .listRowSeparator(.hidden)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                    if derived.sections.isEmpty {
                        ForEach(derived.visible) { row($0) }
                    } else {
                        ForEach(derived.sections) { section in
                            Section {
                                ForEach(section.rows) { row($0) }
                            } header: {
                                PanelSectionHeader(title: section.letter)
                                    .padding(.leading, 20)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.black)
                                    .listRowInsets(EdgeInsets())
                            }
                            .id(section.letter)
                        }
                    }
                }
                .darkPanelList()
                .revealsFindOnPull($findRevealed)
                .overlay(alignment: .trailing) {
                    if !derived.sections.isEmpty, query.isEmpty {
                        AlphabetIndexStrip(letters: derived.sections.map(\.letter)) { proxy.scrollTo($0, anchor: .top) }
                            .padding(.trailing, 4)
                            .padding(.vertical, 120)
                    }
                }
            }
        }
        .onAppear(perform: recompute)
        .onChange(of: library.scoresByTitle) { recompute() }
        .onChange(of: query) { recompute() }
        .onChange(of: sort) { recompute() }
        .onChange(of: segment) { recompute() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Spacer()
            PickerCapsule {
                Button { onAdd(derived.visible) } label: { PickerCapsuleIcon(symbol: "checkmark.circle") }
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
            SidebarTitle(title: segment.title)
            if findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "menu.setlist.editor.find")
            }
            IconSegmentBar(items: Self.segments, selection: $segment)
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private func row(_ score: Score) -> some View {
        Text(score.title)
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
            .rowAction { onAdd([score]) }
            .accessibilityIdentifier("menu.setlist.editor.pick.\(score.title)")
            .panelListRow(insetLeading: 20)
            .padding(.trailing, 30)
    }

    private func recompute() {
        derived = .make(
            scores: library.scoresByTitle, sort: sort, recentOnly: segment == .recent, query: query,
            filter: ScoreFilter(), groupsByLetter: settings.showSectionHeaders)
    }
}
