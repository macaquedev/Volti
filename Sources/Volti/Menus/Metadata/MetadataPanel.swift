import SwiftUI
import UniformTypeIdentifiers

struct MetadataPanel: View {
    private let sidebarWidth: CGFloat = 320
    private let corners = UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous)
    @Environment(AppModel.self) private var app
    private let library: LibraryModel
    @Environment(ShellModel.self) private var shell
    @State private var editor: MetadataEditor
    @State private var setlistSnapshot: SetlistMembershipEdits
    @State private var removalPlan: LibraryRemovalPlan?
    @State private var tab: MetadataTab
    @State private var midiSegment: MIDISegment
    @State private var fetched: PDFDocumentInfo?
    @AppStorage(SettingsKeys.renamePDFs) private var automaticRename = true
    @State private var renameThisTime = false
    @State private var confirmDiscard = false
    @State private var pendingOpen: MetadataOpenTarget?
    @State private var saving = false

    init(scores: [Score], library: LibraryModel, initialTab: MetadataTab) {
        self.library = library
        _midiSegment = State(initialValue: scores.count == 1 ? .open : .send)
        let membership = library.membership
        _setlistSnapshot = State(initialValue: SetlistMembershipEdits(
            destinations: library.setlists.map(membership.destination(for:)), items: library.setlistItems))
        let editor = MetadataEditor(scores: scores, library: library, libraryScores: membership.scores)
        _editor = State(initialValue: editor)
        // Snapshot all libraries at presentation, including lists outside the active filter.
        _removalPlan = State(initialValue: editor.isSingle && editor.libraries.canEdit
            ? LibraryRemovalPlan(scores: scores, membership: membership, entries: library.allEntries,
                                 lists: library.allSetlists, items: library.allSetlistItems)
            : nil)
        let available = Self.visibleTabs(for: editor, in: library)
        _tab = State(initialValue: available.contains(initialTab) ? initialTab : .properties)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: sidebarWidth)
            VStack(spacing: 0) {
                paneHeader
                switch tab {
                case .properties:
                    PropertiesPane(editor: editor, parent: bookmarkParent) {
                        requestOpen(.preview)
                    }
                    .background {
                        // PanelPrompt clears the binding before invoking its action.
                        let target = pendingOpen
                        PanelPrompt(isPresented: Binding(
                            get: { pendingOpen != nil }, set: { if !$0 { pendingOpen = nil } }
                        ), title: "Unsaved Changes", action: "Save And Continue",
                                    style: .actionSheet, centerInWindow: true, enabled: !Restrictions.preventsMetadataEditing,
                                    alternative: .init(title: "Do Not Save", destructive: true) { _ in
                                        if let target { open(editor.scores.first, in: target) }
                                    }) { _ in
                            if let target { save(.open(target)) }
                        }
                    }
                case .setlists: SetlistMembershipPane(editor: editor)
                case .audio: AudioPane(editor: editor)
                case .midi: MIDIPane(editor: editor, segment: $midiSegment)
                case .libraries: LibraryPane(draft: $editor.libraries)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(corners)
        .background {
            HStack(spacing: 0) {
                Theme.panel.metadataSidebar.frame(width: sidebarWidth)
                Theme.panel.metadataBackground
            }
            .clipShape(corners)
            .ignoresSafeArea(edges: .bottom)
        }
        .disabled(saving)
        .background {
            // The system dismisses the prompt before running the selected action.
            let info = fetched
            PanelPrompt(isPresented: Binding(
                get: { fetched != nil }, set: { if !$0 { fetched = nil } }
            ), title: info?.confirmation ?? "",
                        action: "Fetch", destructive: true, style: .actionSheet, centerInWindow: true) { _ in
                info?.apply(to: &editor.values)
            }
        }
        .onChange(of: library.membership.libraries.isEmpty) { _, empty in
            if empty && tab == .libraries { tab = .properties }
        }
        .onChange(of: tab) {
            shell.panels.lastMetadataTab = tab
        }
    }

    private var subtitle: String {
        editor.isSingle ? editor.scores[0].title : "\(editor.scores.count) Items"
    }

    private static func visibleTabs(for editor: MetadataEditor, in library: LibraryModel) -> [MetadataTab] {
        let hasLibraries = editor.libraries.canEdit && !library.membership.libraries.isEmpty
        return MetadataTab.allCases.filter { $0.isVisible(single: editor.isSingle, hasLibraries: hasLibraries) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                GlassCircleButton(symbol: "xmark", label: "Close", identifier: "menu.metadata.close", size: 44, iconSize: 22) {
                    if editor.hasUnsavedChanges { confirmDiscard = true }
                    else { shell.dismissPanel() }
                }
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
            ForEach(Self.visibleTabs(for: editor, in: library)) { item in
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
                    if editor.isSingle, let score = editor.scores.first {
                        ScoreShareButton(score: score)
                    } else {
                        OriginalPDFShareLink(scores: editor.scores, store: app.store)
                    }
                    if editor.isSingle {
                        Button("Fetch…", systemImage: "doc.viewfinder") { useEmbedded(editor) }
                    }
                    if editor.isSingle && !app.isSecondaryWindow {
                        Divider()
                        Button("New Tab", systemImage: ReaderMenuTarget.tabSymbol) { requestOpen(.newTab) }
                    }
                    if editor.isSingle && !editor.scores[0].isBookmark && !automaticRename {
                        Divider()
                        Toggle("Rename PDF", systemImage: "doc", isOn: $renameThisTime)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 22)).foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44)
                        .glassCircle()
                }
                .tint(Theme.panel.primaryText)
                .accessibilityLabel("More")
                .accessibilityIdentifier("menu.metadata.more")
            } else if tab == .setlists {
                SetlistSortToggle()
            } else if tab == .libraries {
                Menu { LibrarySortOptions() } label: { MembershipSortIcon() }
                    .tint(Theme.panel.primaryText)
                    .accessibilityLabel("Sort libraries")
                    .accessibilityIdentifier("menu.metadata.sortLibraries")
            } else if tab == .audio {
                AudioPaneActions(editor: editor)
            } else if tab == .midi {
                MIDIAddButton(editor: editor, segment: midiSegment)
            }
            FilledCheckButton(label: "Save", isEnabled: !Restrictions.preventsMetadataEditing, weight: .regular) { save(.checkmark) }
                .accessibilityIdentifier("menu.metadata.save")
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(height: 64)
    }

    private func requestOpen(_ target: MetadataOpenTarget) {
        guard editor.isSingle, !saving else { return }
        if editor.hasUnsavedChanges { pendingOpen = target }
        else { open(editor.scores.first, in: target) }
    }

    private func open(_ score: Score?, in target: MetadataOpenTarget) {
        guard editor.isSingle, let score else { return }
        shell.dismissPanel()
        app.open(score, inNewTab: target == .newTab,
                 startPage: target.startPage(for: score, previewIndex: editor.previewIndex))
    }

    private func save(_ action: MetadataSaveAction) {
        guard !saving, !Restrictions.preventsMetadataEditing else { return }
        let updated: [Score]
        do {
            updated = try editor.scoresForSaving(parent: bookmarkParent)
        } catch {
            app.errorMessage = error.localizedDescription
            return
        }
        saving = true
        var setlistEdits = setlistSnapshot
        setlistEdits.changes = editor.membershipChanges
        var libraryEdits = editor.libraries.edits
        if editor.libraries.allowsDetachment(on: action) {
            libraryEdits?.removalPlan = removalPlan
        }
        Task {
            defer { saving = false }
            do {
                let saved = try await app.store.save(updated, originals: editor.scores,
                                                     renamePDFs: !updated.allSatisfy(\.isBookmark) && (automaticRename || renameThisTime),
                                                     libraryEdits: libraryEdits, setlistEdits: setlistEdits)
                switch action {
                case .checkmark: shell.dismissPanel()
                case .open(let target): open(saved.first, in: target)
                }
            } catch {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    private var bookmarkParent: Score? {
        guard editor.isSingle, let id = editor.scores[0].parentScoreID else { return nil }
        return library.scoresByID[id]
    }

    private func useEmbedded(_ editor: MetadataEditor) {
        guard let score = editor.scores.first else { return }
        let document: Score
        do {
            document = try editor.document(for: score, parent: bookmarkParent)
        } catch {
            app.errorMessage = error.localizedDescription
            return
        }
        let url = app.store.fileURL(for: document)
        Task {
            let info = await PDFDocumentInfo.load(url)
            if info.changes.isEmpty {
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
            MembershipSortIcon()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort setlists")
        .accessibilityIdentifier("menu.metadata.sortSetlists")
    }
}

private struct MembershipSortIcon: View {
    var body: some View {
        Image(systemName: "arrow.up.arrow.down.circle")
            .font(.system(size: 24, weight: .regular))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 44, height: 44)
            .background(Theme.panel.ink.opacity(0.12), in: Circle())
    }
}

// MARK: Properties

private struct PropertiesPane: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(AppModel.self) private var app
    @Bindable var editor: MetadataEditor
    let parent: Score?
    let onOpen: () -> Void
    @State private var showingOffset = false
    @State private var inputs = MetadataInputGroup()
    @State private var editingProperty: MetadataField?

    var body: some View {
        let document = itemDocument
        let resolution = document.flatMap { editor.itemPages?.resolve(in: $0.pageCount) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let score = editor.previewScore {
                    preview(score, document: document, range: resolution?.previewRange)
                }
                ForEach(editor.visibleFields) { field in
                    FieldRow(editor: editor, field: field, inputs: inputs) { editingProperty = field }
                    if field == .title, let pages = Binding($editor.itemPages), let resolution {
                        ItemPageRow(page: pages.start, title: "Start Page", symbol: "arrow.left.to.line", id: "startPage",
                                    invalid: resolution.invalidStart)
                        ItemPageRow(page: pages.end, title: "End Page", symbol: "arrow.right.to.line", id: "endPage",
                                    invalid: resolution.invalidEnd)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(item: $editingProperty) { field in
            MetadataPropertyEditor(field: field).panelOverlay()
        }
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

    private var itemDocument: Score? {
        guard editor.isSingle, let score = editor.scores.first, score.isItemBookmark else { return nil }
        return try? editor.document(for: score, parent: parent)
    }

    private func preview(_ score: Score, document: Score?, range: ClosedRange<Int>?) -> some View {
        let numbering = range.map { PageNumbering(first: 1, count: $0.count) } ?? score.numbering
        let count = editor.isSingle ? numbering.count : editor.scores.count
        let relativePage = editor.isSingle ? min(editor.previewIndex, count - 1) : numbering.previewPage
        let page = numbering.label(relativePage)
        let offset = range?.lowerBound ?? 0
        let showsPageControls = editor.isSingle && !score.isBookmark
        let paper = RoundedRectangle(cornerRadius: 6)
        let thumbnail = PageThumbnail(
            score: range == nil ? score : (document ?? score), page: offset + relativePage,
            size: CGSize(width: 190, height: 248), revealOnPaper: true,
            draftZoom: editor.isSingle ? editor.marginZoom : nil, showsAnnotations: !score.isBookmark
        )
        .clipShape(paper)
        .overlay { paper.strokeBorder(Color(white: scheme == .dark ? 169.0 / 255 : 231.0 / 255)) }
        .contentShape(Rectangle())

        return HStack(alignment: .top, spacing: 22) {
            Group {
                if editor.isSingle {
                    thumbnail.rowAction(onOpen).accessibilityLabel("Open Page \(page)")
                } else {
                    thumbnail
                }
            }
            .accessibilityIdentifier("menu.metadata.preview")
            .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { gesture in
                let offset = gesture.translation
                guard abs(offset.width) > abs(offset.height) else { return }
                editor.stepPreview(forward: offset.width < 0, count: count)
            })
            VStack(alignment: .leading, spacing: 4) {
                if editor.isSingle {
                    Text(score.documentFilename).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.panel.primaryText).lineLimit(2)
                } else {
                    Text("\(editor.scores.count) Items").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                }
                Text(ByteCountFormatter.string(fromByteCount: editor.previewBytes, countStyle: .file))
                    .font(.system(size: 12)).foregroundStyle(Theme.panel.primaryText)
                Text(editor.isSingle ? "Page \(page) of \(numbering.lastLabel)" : "Item \(editor.previewIndex + 1) of \(count)")
                    .font(.system(size: 12)).foregroundStyle(Theme.panel.primaryText).padding(.top, 4)
                Spacer(minLength: 20)
                HStack(spacing: 7) {
                    stepButton("chevron.left", enabled: editor.previewIndex > 0) {
                        editor.stepPreview(forward: false, count: count)
                    }
                    stepButton("chevron.right", enabled: editor.previewIndex < count - 1) {
                        editor.stepPreview(forward: true, count: count)
                    }
                    if showsPageControls {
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
                }
                if showsPageControls {
                    MarginZoomSlider(zoom: $editor.marginZoom)
                        .disabled(Restrictions.preventsMetadataEditing)
                        .accessibilityIdentifier("menu.metadata.marginZoom")
                }
            }
            .padding(.top, 12)
            .frame(height: 248)
        }
        .onChange(of: count) { _, count in
            editor.previewIndex = min(editor.previewIndex, count - 1)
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

private struct MetadataApplyMark: View {
    let applied: Bool
    let adding: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Theme.panel.accent, lineWidth: 1.25)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(applied ? Theme.panel.accent : Color.clear))
            .overlay {
                if applied {
                    Image(systemName: adding ? "plus" : "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .scaleEffect(x: 1, y: adding ? 1 : 0.8)
                        .foregroundStyle(Theme.panel.card)
                }
            }
            .frame(width: 20, height: 20)
            .frame(width: 32, height: 44)
            .contentShape(Rectangle())
    }
}

private struct ItemPageRow: View {
    @Binding var page: ItemPageField
    let title: String
    let symbol: String
    let id: String
    let invalid: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 14))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .frame(width: 24)
                Text(title).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.panel.primaryText)
            }
            .padding(.leading, 1.5)
            .frame(width: 114.5, height: 44, alignment: .leading)
            HStack(spacing: 0) {
                Button { page.applied.toggle() } label: {
                    MetadataApplyMark(applied: page.applied, adding: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Apply \(title)")
                .accessibilityValue(page.applied ? "Replace" : "Off")
                .accessibilityIdentifier("menu.metadata.apply.\(id)")
                TextField("", text: $page.text)
                    .focused($focused)
                    .keyboardType(.numberPad)
                    .font(.system(size: 15))
                    .foregroundStyle(page.applied ? Theme.panel.primaryText : Color(uiColor: .secondaryLabel))
                    .padding(.leading, 6)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("menu.metadata.field.\(id)")
                if focused {
                    Button { page.text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.panel.ink.opacity(0.18))
                            .frame(width: 32, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear \(title)")
                    .padding(.trailing, 13.5)
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.panel.ink.opacity(0.125)).frame(height: 1).padding(.leading, 6)
            }
        }
        .padding(.leading, 15)
        .background(invalid ? Color.red.opacity(0.18) : Color.clear)
        .disabled(Restrictions.preventsMetadataEditing)
    }
}

private struct FieldRow: View {
    @Environment(LibraryModel.self) private var library
    @Bindable var editor: MetadataEditor
    let field: MetadataField
    let inputs: MetadataInputGroup
    let editProperty: () -> Void
    @State private var showingKey = false
    @State private var key = MusicalKey()

    private var applied: Bool { editor.applied.contains(field) }
    private var valueColour: Color { applied ? Theme.panel.primaryText : Color(uiColor: .secondaryLabel) }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: editProperty) {
                HStack(spacing: 4) {
                    Image.metadataSymbol(field.symbol, pointSize: 14)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .frame(width: 24)
                    Text(field.label).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.panel.primaryText).lineLimit(1)
                }
                .padding(.leading, 1.5)
                .frame(width: 114.5, height: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(Restrictions.preventsMetadataEditing)
            .accessibilityLabel("Edit \(field.label)")
            .accessibilityIdentifier("menu.metadata.property.\(field.rawValue)")
            HStack(spacing: 0) {
                Button { editor.toggle(field) } label: {
                    MetadataApplyMark(applied: applied, adding: editor.adding.contains(field))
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
        let prompt = field == .title ? "Title" : ""
        return HStack(spacing: 0) {
            MetadataTextField(editor: editor, field: field, prompt: prompt, applied: applied, inputs: inputs,
                              text: text.wrappedValue)
                .onDisappear { editor.endEditing(field) }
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
                if let category = field.category {
                    Menu {
                        let names = category.rows(in: library.scores, empty: .hidden, ignoreArticles: library.ignoreCategoryArticles).map(\.name)
                        ForEach(names, id: \.self) { name in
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
        return library.setlists(for: shell.setlistsMenu.sort).filter { !$0.isFolder && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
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
