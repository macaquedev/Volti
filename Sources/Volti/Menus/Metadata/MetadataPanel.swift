import SwiftUI
import UniformTypeIdentifiers

struct MetadataPanel: View {
    private let sidebarWidth: CGFloat = 320
    private let corners = UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous)
    @Environment(AppModel.self) private var app
    private let library: LibraryModel
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var editor: MetadataEditor
    @State private var tab: MetadataTab
    @State private var fetched: PDFDocumentInfo?
    @State private var confirmDiscard = false
    @State private var confirmOpen = false
    @State private var saving = false

    init(scores: [Score], library: LibraryModel, initialTab: MetadataTab) {
        self.library = library
        _editor = State(initialValue: MetadataEditor(scores: scores, library: library))
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: sidebarWidth)
            VStack(spacing: 0) {
                paneHeader
                switch tab {
                case .properties:
                    PropertiesPane(editor: editor) {
                        if editor.hasUnsavedChanges { confirmOpen = true }
                        else { openPreview(editor.scores.first) }
                    }
                    .background {
                        PanelPrompt(isPresented: $confirmOpen, title: "Unsaved Changes",
                                    action: "Save And Continue", enabled: !Restrictions.preventsMetadataEditing,
                                    alternative: .init(title: "Do Not Save", destructive: true) { _ in
                                        openPreview(editor.scores.first)
                                    }, allowsCancel: false) { _ in save(openAfter: true) }
                    }
                case .setlists: SetlistMembershipPane(editor: editor)
                case .audio: AudioPane(editor: editor)
                case .midi: MIDIPane(editor: editor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(corners)
        .background {
            HStack(spacing: 0) {
                Theme.panel.metadataSidebar.frame(width: sidebarWidth)
                Theme.panel.card
            }
            .clipShape(corners)
            .ignoresSafeArea(edges: .bottom)
        }
        .disabled(saving)
        .confirmationDialog("Fetch PDF Info", isPresented: Binding(
            get: { fetched != nil }, set: { if !$0 { fetched = nil } }
        ), titleVisibility: .visible, presenting: fetched) { info in
            if let title = info.title { Button("Title — \(title)") { editor.values.title = title } }
            if let author = info.author { Button("Composers — \(author)") { editor.values.composers = author } }
            if let subject = info.subject { Button("Genres — \(subject)") { editor.values.genres = subject } }
            if let keywords = info.keywords { Button("Tags — \(keywords)") { editor.values.tags = keywords } }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: tab) {
            if editor.isSingle { shell.panels.lastMetadataTab = tab }
        }
    }

    private var subtitle: String {
        editor.isSingle ? editor.scores[0].title : "\(editor.scores.count) Items"
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.ink.opacity(0.12)) {
                    if editor.hasUnsavedChanges { confirmDiscard = true }
                    else { shell.dismissPanel() }
                }
                .accessibilityIdentifier("menu.metadata.close")
                .background {
                    PanelPrompt(isPresented: $confirmDiscard, title: "Are you sure?", action: "Do Not Save",
                                destructive: true, style: .actionSheet) { _ in shell.dismissPanel() }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Metadata").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.panel.secondaryText).lineLimit(1)
                }
            }
            .padding(.bottom, 10)
            ForEach(MetadataTab.allCases) { item in
                let selected = item == tab
                Button { tab = item } label: {
                    HStack(spacing: 10) {
                        tabIcon(item).foregroundStyle(Theme.panel.accent).frame(width: 30)
                        Text(item.title).font(.system(size: 17, weight: selected ? .medium : .regular))
                        Spacer()
                    }
                    .foregroundStyle(Theme.panel.primaryText)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(selected ? Theme.panel.ink.opacity(0.10) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .padding(.horizontal, 6)
                .buttonStyle(.plain)
                .accessibilityIdentifier("menu.metadata.tab.\(item.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(item != .properties && item != .setlists && !editor.isSingle)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func tabIcon(_ item: MetadataTab) -> some View {
        if item == .midi {
            MIDIConnectorGlyph().frame(width: 22, height: 22)
        } else {
            Image(systemName: item.symbol).font(.system(size: 22))
        }
    }

    private var paneHeader: some View {
        HStack(spacing: 12) {
            Text(tab.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            if tab == .properties {
                Menu {
                    ShareLink(items: editor.scores.map { app.store.fileURL(for: $0) }) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    if editor.isSingle {
                        Button("Fetch…", systemImage: "doc.viewfinder") { useEmbedded(editor) }
                    }
                    Divider()
                    Button("New Tab", systemImage: "plus.square.on.square") { openInNewTab(editor) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44)
                        .background(Theme.panel.ink.opacity(0.12), in: Circle())
                }
                .tint(Theme.panel.primaryText)
                .accessibilityLabel("More")
                .accessibilityIdentifier("menu.metadata.more")
            } else if tab == .setlists {
                SetlistSortToggle()
            }
            FilledCheckButton(label: "Save", isEnabled: !Restrictions.preventsMetadataEditing) { save() }
                .accessibilityIdentifier("menu.metadata.save")
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(height: 64)
    }

    private func openPreview(_ score: Score?) {
        guard editor.isSingle, let score else { return }
        shell.dismissPanel()
        app.open(score, startPage: editor.previewPage)
    }

    private func save(openAfter: Bool = false) {
        guard !saving, !Restrictions.preventsMetadataEditing else { return }
        saving = true
        let updated = editor.updatedScores()
        let changes = editor.membershipChanges
        let ids = editor.scores.compactMap(\.id)
        Task {
            defer { saving = false }
            do {
                try await app.store.save(updated, originals: editor.scores)
                for setlistID in changes.added {
                    let existing = Set(library.items(in: setlistID).compactMap(\.scoreID))
                    try await app.collections.append(scoreIDs: ids.filter { !existing.contains($0) }, to: setlistID)
                }
                for setlistID in changes.removed {
                    try await app.collections.remove(scoreIDs: ids, from: setlistID)
                }
                if openAfter { openPreview(updated.first) }
                else { shell.dismissPanel() }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private func openInNewTab(_ editor: MetadataEditor) {
        guard let score = editor.scores.first else { return }
        tabs.open(score, inNewTab: true)
        shell.dismissPanel()
    }

    private func useEmbedded(_ editor: MetadataEditor) {
        let urls = editor.scores.map { app.store.fileURL(for: $0) }
        guard let url = urls.first else { return }
        Task {
            let info = await PDFDocumentInfo.load(url)
            if [info.title, info.author, info.subject, info.keywords].allSatisfy({ $0 == nil }) {
                app.errorMessage = "No title, author, subject or keywords were found in this PDF."
            } else { fetched = info }
        }
    }
}

private struct SetlistSortToggle: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button {
            shell.setlistsMenu.sort = shell.setlistsMenu.sort == .alphabetical ? .manual : .alphabetical
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.panel.ink.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort setlists")
        .accessibilityIdentifier("menu.metadata.sortSetlists")
    }
}

// MARK: Properties

private struct PropertiesPane: View {
    @Environment(AppModel.self) private var app
    @Bindable var editor: MetadataEditor
    let onOpen: () -> Void
    @State private var showingOffset = false
    @State private var inputs = MetadataInputGroup()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let score = editor.scores.first { preview(score) }
                ForEach(MetadataField.allCases) { field in
                    FieldRow(editor: editor, field: field, inputs: inputs)
                }
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background {
            PanelPrompt(isPresented: $showingOffset, title: "Page number offset",
                        initialValue: String(editor.scores.first?.numbering.first ?? 1), action: "Set",
                        keyboard: .numbersAndPunctuation, allowedCharacters: CharacterSet(charactersIn: "-0123456789")) { value in
                Task {
                    do { try await editor.setPageNumber(value, store: app.store) }
                    catch { app.errorMessage = error.localizedDescription }
                }
            }
            .frame(width: 0, height: 0)
        }
    }

    private func preview(_ score: Score) -> some View {
        let numbering = score.numbering
        let pageCount = numbering.count
        let page = numbering.label(editor.previewPage)
        return HStack(alignment: .top, spacing: 22) {
            PageThumbnail(score: score, page: editor.previewPage, size: CGSize(width: 190, height: 248),
                          revealOnPaper: true, draftZoom: editor.marginZoom, showsAnnotations: true)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .rowAction(onOpen)
                .disabled(!editor.isSingle)
                .accessibilityLabel("Open Page \(page)")
                .accessibilityIdentifier("menu.metadata.preview")
                .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { gesture in
                    let offset = gesture.translation
                    guard editor.isSingle, abs(offset.width) > abs(offset.height) else { return }
                    let delta = offset.width < 0 ? 1 : -1
                    editor.previewPage = min(pageCount - 1, max(0, editor.previewPage + delta))
                })
            VStack(alignment: .leading, spacing: 4) {
                if editor.isSingle {
                    Text(score.filename).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.panel.primaryText).lineLimit(2)
                    Text(score.fileSizeText).font(.system(size: 12)).foregroundStyle(Theme.panel.primaryText)
                } else {
                    Text("\(editor.scores.count) Items").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                }
                Text("Page \(page) of \(numbering.lastLabel)")
                    .font(.system(size: 12)).foregroundStyle(Theme.panel.primaryText).padding(.top, 4)
                Spacer(minLength: 20)
                if editor.isSingle {
                    HStack(spacing: 7) {
                        stepButton("chevron.left", enabled: editor.previewPage > 0) { editor.previewPage -= 1 }
                        stepButton("chevron.right", enabled: editor.previewPage < pageCount - 1) { editor.previewPage += 1 }
                        Button { showingOffset = true } label: {
                            Image(systemName: numbering.first == 1 ? "magazine" : "magazine.fill")
                                .font(.system(size: 24))
                                .frame(width: 44, height: 44)
                                .foregroundStyle(Theme.panel.accent)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(Restrictions.preventsMetadataEditing)
                        .accessibilityLabel("Page number offset")
                        .accessibilityValue(String(numbering.first))
                        .accessibilityIdentifier("menu.metadata.offset")
                    }
                    MarginZoomSlider(zoom: $editor.marginZoom)
                        .disabled(Restrictions.preventsMetadataEditing)
                        .accessibilityIdentifier("menu.metadata.marginZoom")
                }
            }
            .padding(.top, 12)
            .frame(height: 248)
        }
        .padding(.leading, 50)
        .padding(.top, 22)
        .padding(.bottom, 22)
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .frame(width: 44, height: 44)
                .foregroundStyle(enabled ? Theme.panel.accent : Theme.panel.tertiaryText)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

private struct FieldRow: View {
    @Environment(LibraryModel.self) private var library
    @Bindable var editor: MetadataEditor
    let field: MetadataField
    let inputs: MetadataInputGroup
    @State private var showingKey = false
    @State private var key = MusicalKey()

    private var applied: Bool { editor.applied.contains(field) }
    private var valueColour: Color { applied ? Theme.panel.primaryText : Color(uiColor: .secondaryLabel) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                (field == .tags ? Image.overlappingRings : Image(systemName: field.symbol))
                    .font(.system(size: field == .genres ? 12 : 14))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .frame(width: 24)
                Text(field.label).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.panel.primaryText)
            }
            .frame(width: 114.5, alignment: .leading)
            HStack(spacing: 0) {
                Button { editor.toggle(field) } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Theme.panel.accent, lineWidth: 1.25)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(applied ? Theme.panel.accent : Color.clear))
                        .overlay {
                            if applied {
                                Image(systemName: editor.adding.contains(field) ? "plus" : "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Theme.panel.card)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Apply \(field.label)")
                .accessibilityValue(editor.adding.contains(field) ? "Add" : applied ? "Replace" : "Off")
                .accessibilityIdentifier("menu.metadata.apply.\(field.rawValue)")
                .accessibilityAddTraits(applied ? .isSelected : [])
                valueEditor
                    .padding(.leading, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.panel.ink.opacity(0.125)).frame(height: 1).padding(.leading, 6)
            }
        }
        .padding(.leading, 15)
        .frame(height: 44)
    }

    @ViewBuilder
    private var valueEditor: some View {
        if field == .key {
            Button {
                key = MusicalKey(editor.values.key) ?? MusicalKey()
                showingKey = true
            } label: {
                Text(editor.values.key.isEmpty ? "-" : editor.values.key)
                    .font(.system(size: 15))
                    .foregroundStyle(valueColour)
                    .frame(minWidth: 48, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.metadata.key")
            .popover(isPresented: $showingKey, arrowEdge: .bottom) {
                MusicalKeyWheel(selection: $key)
                    .frame(width: 320, height: 216)
                    .presentationCompactAdaptation(.popover)
                    .panelSurface()
            }
            .onChange(of: showingKey) {
                if !showingKey, key != (MusicalKey(editor.values.key) ?? MusicalKey()) { editor.values.key = key.text }
            }
        } else {
            switch field.property {
            case .scale(let path):
                ScaleSelector(value: $editor.values[dynamicMember: path], applied: applied,
                              count: field == .rating ? 5 : 3, symbol: field == .rating ? "star.fill" : "circle.fill",
                              identifier: field.rawValue)
            case .text(let path):
                textField(path)
            }
        }
    }

    private func textField(_ path: WritableKeyPath<MetadataValues, String>) -> some View {
        let text = $editor.values[dynamicMember: path]
        let focused = editor.focusedField == field
        let prompt = field == .title ? (editor.isSingle ? "Title" : "Multiple values") : ""
        return HStack(spacing: 0) {
            MetadataTextField(editor: editor, field: field, prompt: prompt, applied: applied, inputs: inputs,
                              text: text.wrappedValue)
                .onDisappear { if editor.focusedField == field { editor.focus(nil) } }
                .frame(minHeight: 44)
                .accessibilityIdentifier("menu.metadata.field.\(field.rawValue)")
            if focused {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.panel.ink.opacity(0.18))
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(field.label)")
                .accessibilityIdentifier("menu.metadata.clear.\(field.rawValue)")
                if let segment = ScoresSegment(rawValue: field.rawValue), segment.isCategory {
                    Menu {
                        let names = Set(library.scores.flatMap(segment.values(of:)))
                        ForEach(names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { name in
                            Button(name) {
                                let existing = Score.values(in: text.wrappedValue)
                                text.wrappedValue = MetadataLists.adding([name], to: existing) ?? ""
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.circle")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(Theme.panel.accent)
                            .frame(width: 32, height: 44)
                    }
                    .accessibilityLabel("Choose \(field.label)")
                    .accessibilityIdentifier("menu.metadata.choose.\(field.rawValue)")
                }
            }
        }
        .padding(.trailing, 13.5)
    }
}

private struct ScaleSelector: View {
    @Binding var value: Int
    let applied: Bool
    let count: Int
    let symbol: String
    let identifier: String

    var body: some View {
        HStack(spacing: 0) {
            Button { value = 0 } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.panel.ink.opacity(applied ? 0.4 : 0.2))
                    .frame(width: 20, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear")
            ForEach(1...count, id: \.self) { level in
                Button { value = level } label: {
                    Image(systemName: symbol)
                        .font(.system(size: count == 5 ? 16 : 14))
                        .foregroundStyle(Theme.panel.ink.opacity(level <= value ? 0.8 : 0.2))
                        .frame(width: 20, height: 44)
                }
                .buttonStyle(.plain)
                .opacity(applied ? 1 : 0.5)
                .accessibilityLabel("\(level)")
            }
        }
        .accessibilityIdentifier("menu.metadata.\(identifier)")
    }
}

// MARK: Setlists

private struct SetlistMembershipPane: View {
    @Bindable var editor: MetadataEditor
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @State private var query = ""

    private var setlists: [Setlist] {
        let all = library.setlists.filter { !$0.isFolder && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return shell.setlistsMenu.sort == .alphabetical
            ? all.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : all.sorted { $0.position < $1.position }
    }

    var body: some View {
        VStack(spacing: 10) {
            FindField(text: $query, prompt: "Search", identifier: "menu.metadata.setlistSearch")
                .padding(.horizontal, 20)
            List {
                ForEach(setlists) { setlist in
                    let id = setlist.id ?? 0
                    let isMember = editor.setlistMembership[id] ?? false
                    HStack {
                        Text(setlist.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                        Spacer()
                        if isMember {
                            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.accent)
                        }
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                    .rowAction { editor.setlistMembership[id] = !isMember }
                    .accessibilityAddTraits(isMember ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("menu.metadata.setlist.\(setlist.title)")
                    .panelListRow()
                }
            }
            .darkPanelList()
            .contentMargins(.leading, 40, for: .scrollContent)
            .contentMargins(.trailing, 20, for: .scrollContent)
        }
    }
}

// MARK: Audio and MIDI

private struct AudioPane: View {
    @Bindable var editor: MetadataEditor
    @State private var importing = false
    @State private var player = AudioPreviewPlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let name = editor.audioFilename {
                HStack(spacing: 14) {
                    Button { player.toggle(AudioLibrary.url(for: name)) } label: {
                        Image(systemName: player.isPlaying ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(Theme.panel.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("menu.metadata.audioPlay")
                    Text(AudioLibrary.displayName(for: name)).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Spacer()
                    Button("Remove", role: .destructive) {
                        player.stop()
                        editor.audioFilename = nil
                    }
                }
                .padding(16)
                .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            Button {
                importing = true
            } label: {
                Label(editor.audioFilename == nil ? "Link Audio File\u{2026}" : "Replace Audio File\u{2026}", systemImage: "waveform.badge.plus")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.accent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.metadata.audioLink")
            Text("Link a recording to practise along with this score. The file is copied into Volti.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.panel.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 30)
        .padding(.top, 10)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result, let stored = AudioLibrary.store(url) else { return }
            editor.audioFilename = stored
        }
        .onDisappear { player.stop() }
    }
}

private struct MIDIPane: View {
    @Bindable var editor: MetadataEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 0) {
                stepperRow("Program change", value: $editor.midiProgram, range: 0...127)
                Rectangle().fill(Theme.panel.separator).frame(height: 0.5).padding(.leading, 16)
                stepperRow("Channel", value: $editor.midiChannel, range: 1...16)
            }
            .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("Stored with the score and included in backups and CSV exports.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.panel.secondaryText)
            Spacer()
        }
        .padding(.horizontal, 30)
        .padding(.top, 10)
    }

    private func stepperRow(_ title: String, value: Binding<Int?>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            Text(value.wrappedValue.map(String.init) ?? "Off").foregroundStyle(Theme.panel.secondaryText).monospacedDigit()
            Stepper(title, value: Binding(
                get: { value.wrappedValue ?? range.lowerBound - 1 },
                set: { value.wrappedValue = $0 < range.lowerBound ? nil : min($0, range.upperBound) }),
                in: (range.lowerBound - 1)...range.upperBound)
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

private struct MarginZoomSlider: View {
    @Binding var zoom: Double
    @State private var hovering = false
    @GestureState private var dragStart: Double?

    private let travel: CGFloat = 206

    var body: some View {
        let expanded = hovering || dragStart != nil
        let diameter: CGFloat = expanded ? 44 : 12
        ZStack {
            Capsule().fill(Theme.panel.scrubberTrack)
                .frame(width: travel + diameter, height: expanded ? 44 : 10)
            if expanded {
                HStack {
                    Image(systemName: "minus.magnifyingglass")
                    Spacer()
                    Image(systemName: "plus.magnifyingglass")
                }
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Theme.panel.secondaryText.opacity(0.6))
                .frame(width: travel + 18)
            }
            Circle().fill(Theme.panel.primaryText)
                .frame(width: diameter, height: diameter)
                .offset(x: travel * (CGFloat(MarginZoom.fraction(zoom)) - 0.5))
        }
        .animation(Motion.editToggle, value: expanded)
        .frame(width: travel + 12, height: 28)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 3)
            .updating($dragStart) { _, start, _ in
                if start == nil { start = zoom }
            }
            .onChanged { value in
                zoom = MarginZoom.dragged(from: dragStart ?? zoom, translation: value.translation.width, travel: travel)
            })
        .accessibilityElement()
        .accessibilityLabel("Margin zoom")
        .accessibilityValue("\(Int((zoom * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: zoom = MarginZoom.clamped(zoom + 0.05)
            case .decrement: zoom = MarginZoom.clamped(zoom - 0.05)
            @unknown default: break
            }
        }
        .padding(.bottom, -8)
    }
}

private struct MIDIConnectorGlyph: View {
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 1
            let center = CGPoint(x: size.width / 2, y: size.height / 2 + 1)
            let color = GraphicsContext.Shading.foreground
            context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                           with: color, lineWidth: 1.8)
            context.fill(Path(CGRect(x: center.x - radius * 0.16, y: center.y - radius - 1.5, width: radius * 0.32, height: 3.5)), with: color)
            for (dx, dy) in [(-0.62, 0.17), (-0.4, 0.53), (0.0, 0.67), (0.4, 0.53), (0.62, 0.17)] {
                let dot = CGPoint(x: center.x + dx * radius, y: center.y + dy * radius)
                context.fill(Path(ellipseIn: CGRect(x: dot.x - 1.5, y: dot.y - 1.5, width: 3, height: 3)), with: color)
            }
        }
    }
}
