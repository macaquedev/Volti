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

    private var items: [SetlistItem] { library.items(in: setlist.id) }

    private var shownItems: [SetlistItem] {
        func title(_ item: SetlistItem) -> String {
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

    private static func shuffleKey(_ id: Int64?, _ seed: UInt64) -> UInt64 {
        (UInt64(bitPattern: id ?? 0) &+ seed) &* 0x9E37_79B9_7F4A_7C15
    }

    var body: some View {
        HStack(spacing: 0) {
            currentPane
            Rectangle().fill(Theme.panel.separator).frame(width: 1).ignoresSafeArea()
            ScorePickerPane(setlistID: setlist.id, added: Set(items.compactMap(\.scoreID)), onAdd: add, onDone: { dismiss() })
        }
        .background(Color.black.ignoresSafeArea())
        .panelSurface()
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
                        .panelListRow()
                        .accessibilityIdentifier("menu.setlist.editor.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { shownItems[$0].id }
                    let collections = app.collections
                    Task { try? await collections.removeItems(ids: ids) }
                }
                .onMove(perform: sort == .manual ? { source, destination in
                    var ids = items.compactMap(\.id)
                    ids.move(fromOffsets: source, toOffset: destination)
                    let collections = app.collections
                    Task { try? await collections.reorderItems(ids) }
                } : nil)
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

