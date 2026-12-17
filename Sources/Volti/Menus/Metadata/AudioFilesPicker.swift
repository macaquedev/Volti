import Foundation

/// Linking is a draft until the blue check. Changes to the files themselves are immediate.
struct AudioFileSelection {
    private(set) var linked: [ScoreTrack]
    private(set) var files: [AudioFileItem] = []
    private(set) var picked = Set<ScoreTrack>()
    var marked = Set<ScoreTrack>()

    init(_ linked: [ScoreTrack]) { self.linked = linked }

    var result: [ScoreTrack] { linked + files.map(\.id).filter(picked.contains) }

    mutating func load(_ items: [AudioFileItem]) {
        files = SortKey.ordered(items, ignoreArticles: false, by: \.name)
    }

    mutating func toggle(_ id: ScoreTrack, editing: Bool) {
        if editing {
            if !marked.insert(id).inserted { marked.remove(id) }
        } else if !linked.contains(id) {
            if !picked.insert(id).inserted { picked.remove(id) }
        }
    }

    mutating func replace(_ old: AudioFileItem, with new: AudioFileItem) {
        // Another window may have removed the destination since this list
        // loaded. Its stale selection must not follow an unrelated file.
        if new.id != old.id {
            files.removeAll { $0.id == new.id }
            picked.remove(new.id)
            marked.remove(new.id)
        }
        linked = linked.replacingTrack(old.id, with: new.id)
        if picked.remove(old.id) != nil, !linked.contains(new.id) { picked.insert(new.id) }
        if marked.remove(old.id) != nil { marked.insert(new.id) }
        load(files.map { $0.id == old.id ? new : $0 })
    }

    mutating func remove(_ ids: Set<ScoreTrack>) {
        linked.removeAll(where: ids.contains)
        files.removeAll { ids.contains($0.id) }
        picked.subtract(ids)
        marked.subtract(ids)
    }
}

extension AudioFileItem {
    var coverLabel: (album: String, artist: String)? {
        guard let album, !album.isEmpty, let artist, !artist.isEmpty else { return nil }
        return (album, artist)
    }

    var artistAndAlbum: String {
        [artist, album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
    }
}

enum AudioFileCategory: String, CaseIterable {
    case files = "Audio Files", artists = "Artists", albums = "Albums", recordings = "Recordings"

    var browsesFiles: Bool { self == .files || self == .recordings }

    var symbol: String {
        switch self {
        case .files: "doc"
        case .artists: "person"
        case .albums: "square.on.square"
        case .recordings: "mic"
        }
    }
}

struct AudioFileFolder: Hashable {
    var artist: String?
    var album: String?

    var title: String? { album ?? artist }
    var initialCategory: AudioFileCategory { artist != nil && album == nil ? .albums : .files }
    var categories: [AudioFileCategory] {
        if album != nil { return [] }
        return artist == nil ? AudioFileCategory.allCases : [.files, .albums]
    }

    struct Row: Identifiable {
        enum ID: Hashable { case file(ScoreTrack), folder(AudioFileFolder) }
        let id: ID
        let title: String
        let detail: String
        var file: AudioFileItem?
    }

    func rows(in files: [AudioFileItem], category: AudioFileCategory, query: String) -> [Row] {
        func matches(_ value: String) -> Bool { query.isEmpty || value.localizedStandardContains(query) }
        let scoped = files.filter { file in
            (artist == nil || artist == file.artist) && (album == nil || album == file.album)
                && (category != .recordings || file.isRecording)
        }
        if category.browsesFiles {
            return scoped.compactMap { file in
                let detail = file.artistAndAlbum
                guard matches(file.name) || matches(detail) else { return nil }
                return Row(id: .file(file.id), title: file.name, detail: detail, file: file)
            }
        }
        let artists = category == .artists
        let groups = Dictionary(grouping: scoped) { artists ? $0.artist : $0.album }
        let rows = groups.compactMap { name, items -> Row? in
            guard let name, !name.isEmpty, matches(name) else { return nil }
            let folder = artists ? Self(artist: name) : Self(artist: artist, album: name)
            let count = artists ? Set(items.compactMap(\.album)).count : items.count
            let unit = artists ? "album" : "track"
            return Row(id: .folder(folder), title: name, detail: "\(count) \(unit)\(count == 1 ? "" : "s")")
        }
        return SortKey.ordered(rows, ignoreArticles: false, by: \.title)
    }
}

import SwiftUI

struct AudioFilesPicker: View {
    let close: () -> Void
    let apply: ([ScoreTrack]) -> Void
    let filesChanged: ([ScoreTrack: ScoreTrack], Set<ScoreTrack>) -> Void

    @State private var selection: AudioFileSelection
    @State private var working = false
    @State private var failure: String?
    @State private var path: [AudioFileFolder] = []

    init(selected: [ScoreTrack], close: @escaping () -> Void, apply: @escaping ([ScoreTrack]) -> Void,
         filesChanged: @escaping ([ScoreTrack: ScoreTrack], Set<ScoreTrack>) -> Void = { _, _ in }) {
        self.close = close
        self.apply = apply
        self.filesChanged = filesChanged
        _selection = State(initialValue: AudioFileSelection(selected))
    }

    var body: some View {
        CenteredCard(width: 580, height: 640) {
            NavigationStack(path: $path) {
                page(AudioFileFolder())
                    .navigationDestination(for: AudioFileFolder.self) { page($0) }
            }
            .disabled(working)
            .overlay { if working { ProgressView() } }
            .task {
                working = true
                defer { working = false }
                do { selection.load(try await AudioFileItem.library()) }
                catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
            .alert("Audio Files", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(failure ?? "") }
        }
        .ignoresSafeArea(.container)
        .background {
            Theme.panel.scrim.ignoresSafeArea().contentShape(Rectangle())
                .onTapGesture { if !working { close() } }
        }
        .interactiveDismissDisabled(working)
    }

    private func page(_ folder: AudioFileFolder) -> some View {
        AudioFilesPage(folder: folder, selection: $selection, working: $working, failure: $failure,
                       close: close, apply: apply, filesChanged: filesChanged) { path.append($0) }
            .toolbar(.hidden, for: .navigationBar)
    }
}

private struct AudioFilesPage: View {
    let folder: AudioFileFolder
    @Binding var selection: AudioFileSelection
    @Binding var working: Bool
    @Binding var failure: String?
    let close: () -> Void
    let apply: ([ScoreTrack]) -> Void
    let filesChanged: ([ScoreTrack: ScoreTrack], Set<ScoreTrack>) -> Void
    let open: (AudioFileFolder) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var back
    @State private var chosenCategory: AudioFileCategory?
    private var category: AudioFileCategory { chosenCategory ?? folder.initialCategory }
    @State private var query = ""
    @State private var findRevealed = false
    @State private var editing = false
    @State private var renaming: AudioFileItem?
    @State private var pendingDelete: [AudioFileItem] = []

    var body: some View {
        let rows = folder.rows(in: selection.files, category: category, query: query)
        VStack(spacing: 0) {
            header
            if findRevealed || !query.isEmpty {
                FindField(text: $query, prompt: "Search", identifier: "metadata.audio.search")
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            if !folder.categories.isEmpty {
                IconSegmentBar(items: folder.categories.map {
                    SegmentItem(id: $0, symbol: $0.symbol, label: $0.rawValue)
                }, selection: Binding(get: { category }, set: { chosenCategory = $0 }))
                .padding(.vertical, 7)
            }
            list(rows)
        }
        .background(Theme.panel.metadataBackground)
        .overlay(alignment: .bottomTrailing) {
            if editing { actions(rows.compactMap(\.file)) }
        }
        .background { if let item = renaming { renamePrompt(for: item) } }
        .onAppear {
            if folder.title == nil && selection.linked.isEmpty { findRevealed = true }
        }
        .onChange(of: category) { endEditing() }
        .onChange(of: query) { selection.marked.removeAll() }
        .animation(Motion.editToggle, value: editing)
    }

    private var header: some View {
        CardHeader(title: folder.title ?? category.rawValue, topInset: 10, height: 64) {
            if folder.title == nil {
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.selectedRow, action: close)
            } else {
                CircleIconButton(symbol: "chevron.left", label: "Back", fill: Theme.panel.selectedRow) {
                    endEditing()
                    back()
                }
            }
        } trailing: {
            if editing {
                CircleIconButton(symbol: "checkmark", label: "Done", iconSize: 22,
                                 tint: .white, fill: Theme.status.destructive, action: endEditing)
            } else {
                PillTextButton(title: "Edit", isEnabled: category.browsesFiles) { editing = true }
                FilledCheckButton(label: "Add") { apply(selection.result) }
            }
        }
        .padding(.horizontal, -6)
        .background(Theme.panel.control.opacity(0.6))
    }

    private func list(_ rows: [AudioFileFolder.Row]) -> some View {
        let groups = Dictionary(grouping: rows) { SortKey.sectionLetter($0.title, ignoreArticles: false) }
        return List {
            ForEach(groups.keys.sorted(), id: \.self) { letter in
                Section {
                    ForEach(groups[letter] ?? []) { row in
                        entry(row)
                    }
                } header: {
                    PanelSectionHeader(title: letter, size: 17)
                        .frame(height: 40)
                        .panelSectionHeader(leading: 16, background: Theme.panel.metadataBackground)
                }
            }
        }
        .darkPanelList()
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, editing ? 64 : 0, for: .scrollContent)
        .revealsFindOnPull($findRevealed)
    }

    private func entry(_ row: AudioFileFolder.Row) -> some View {
        let marked = editing && row.file.map { selection.marked.contains($0.id) } == true
        return HStack(spacing: 10) {
            if editing { SelectionCircle(isSelected: marked) }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                if !row.detail.isEmpty {
                    Text(row.detail).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            switch row.id {
            case .folder:
                Image(systemName: "chevron.right").foregroundStyle(Theme.panel.disabledText)
            case .file(let id):
                let locked = selection.linked.contains(id)
                if locked || selection.picked.contains(id) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(locked ? Theme.panel.disabledText : Theme.panel.accent)
                        .accessibilityLabel(locked ? "Already added" : "Selected")
                }
            }
        }
        .padding(.trailing, 16)
        .frame(height: 68)
        .contentShape(Rectangle())
        .rowAction {
            switch row.id {
            case .folder(let folder): open(folder)
            case .file(let id): selection.toggle(id, editing: editing)
            }
        }
        .panelListRow(insetLeading: 16, highlight: marked ? Theme.panel.selectedRow : Theme.panel.metadataBackground)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let file = row.file, !editing {
                DeleteSwipeButton { delete([file]) }
                .disabled(Restrictions.preventsDeleting)
                Button("Rename", systemImage: "character.cursor.ibeam") { renaming = file }
                    .tint(Theme.panel.removeAction)
                share([file]).tint(Theme.panel.shareAction)
            }
        }
    }

    private func actions(_ visible: [AudioFileItem]) -> some View {
        let chosen = visible.filter { selection.marked.contains($0.id) }
        return HStack(spacing: 12) {
            HStack(spacing: 12) {
                share(chosen).frame(width: 44, height: 44)
                Button("Rename", systemImage: "character.cursor.ibeam") { renaming = chosen.first }
                    .frame(width: 44, height: 44).disabled(chosen.count != 1)
                Button("Delete", systemImage: "trash") { pendingDelete = chosen }
                    .frame(width: 44, height: 44)
                    .disabled(chosen.isEmpty || Restrictions.preventsDeleting)
                    .confirmationDialog("Delete Audio Files?", isPresented: Binding(
                        get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }
                    ), presenting: pendingDelete) { items in
                        Button("Delete", role: .destructive) { delete(items) }
                    }
            }
            .labelStyle(.iconOnly)
            .glassCapsule()
            Menu {
                Button("Select All", systemImage: "checkmark.circle") {
                    selection.marked = Set(visible.map(\.id))
                }
                Button("Select None", systemImage: "circle") { selection.marked.removeAll() }
            } label: {
                Image(systemName: "chevron.up.circle").frame(width: 44, height: 44).glassCircle()
            }
            .accessibilityLabel("Selection")
        }
        .font(.system(size: 21))
        .tint(Theme.panel.primaryText)
        .padding(10)
    }

    private func share(_ files: [AudioFileItem]) -> some View {
        ShareLink(items: files.map(\.url)) {
            PanelActionLabel("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(files.isEmpty)
    }

    private func endEditing() {
        editing = false
        selection.marked.removeAll()
    }

    private func renamePrompt(for item: AudioFileItem) -> some View {
        let name = (item.name as NSString).deletingPathExtension
        return PanelPrompt(isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                           title: "Rename", initialValue: name, action: "Rename", isValid: {
            let title = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !title.isEmpty && title != name && !title.contains("/")
        }) { title in
            perform {
                let updated = try await app.store.renameAudioFile(item, to: title)
                selection.replace(item, with: updated)
                filesChanged([item.id: updated.id], [])
            }
        }
    }

    private func delete(_ items: [AudioFileItem]) {
        guard !items.isEmpty, !Restrictions.preventsDeleting else { return }
        guard !items.contains(where: { selection.linked.contains($0.id) }) else {
            failure = "Remove the track from the score before deleting its audio file."
            return
        }
        perform {
            try await app.store.deleteAudioFiles(items)
            let ids = Set(items.map(\.id))
            selection.remove(ids)
            filesChanged([:], ids)
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do { try await operation() }
            catch { failure = error.localizedDescription }
        }
    }
}
