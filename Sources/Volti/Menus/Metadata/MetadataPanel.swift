import SwiftUI
import UniformTypeIdentifiers

struct MetadataPanel: View {
    let scoreIDs: [Int64]
    let initialTab: MetadataTab
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var editor: MetadataEditor?
    @State private var tab: MetadataTab = .properties

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 320)
            if let editor {
                VStack(spacing: 0) {
                    paneHeader(editor)
                    switch tab {
                    case .properties: PropertiesPane(editor: editor)
                    case .setlists: SetlistMembershipPane(editor: editor)
                    case .audio: AudioPane(editor: editor)
                    case .midi: MIDIPane(editor: editor)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                Spacer()
            }
        }
        .onAppear {
            tab = initialTab
            let scores = scoreIDs.compactMap { library.score(id: $0) }
            editor = MetadataEditor(scores: scores, library: library)
        }
    }

    private var subtitle: String {
        guard let editor else { return "" }
        return editor.isSingle ? editor.scores[0].title : "\(editor.scores.count) Items"
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 18) {
                Button { shell.dismissPanel() } label: {
                    Image(systemName: "xmark").font(.system(size: 22, weight: .regular)).foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("menu.metadata.close")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Metadata").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText).lineLimit(1)
                }
            }
            .padding(.leading, 6)
            .padding(.bottom, 12)
            ForEach(MetadataTab.allCases) { item in
                let selected = item == tab
                Button { tab = item } label: {
                    HStack(spacing: 16) {
                        tabIcon(item).foregroundStyle(Theme.panel.accent).frame(width: 30)
                        Text(item.title).font(.system(size: 17))
                        Spacer()
                    }
                    .foregroundStyle(Theme.panel.primaryText)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(selected ? Theme.panel.selectedRow : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("menu.metadata.tab.\(item.rawValue)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(item != .properties && item != .setlists && editor?.isSingle == false)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .frame(maxHeight: .infinity)
        .background(Theme.panel.ink.opacity(0.07).ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder
    private func tabIcon(_ item: MetadataTab) -> some View {
        if item == .midi {
            MIDIConnectorGlyph().frame(width: 22, height: 22)
        } else {
            Image(systemName: item.symbol).font(.system(size: 22))
        }
    }

    private func paneHeader(_ editor: MetadataEditor) -> some View {
        HStack(spacing: 12) {
            Text(tab.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            if tab == .properties {
                Menu {
                    ShareLink(items: editor.scores.map { app.store.fileURL(for: $0) }) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    Button("Fetch…", systemImage: "doc.viewfinder") { useEmbedded(editor) }
                    Divider()
                    Button("New Tab", systemImage: "plus.square.on.square") { openInNewTab(editor) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44)
                        .background(Theme.panel.control, in: Circle())
                }
                .tint(Theme.panel.primaryText)
                .accessibilityLabel("More")
                .accessibilityIdentifier("menu.metadata.more")
            } else if tab == .setlists {
                SetlistSortToggle()
            }
            FilledCheckButton(label: "Save", isEnabled: !Restrictions.preventsMetadataEditing) { save(editor) }
                .accessibilityIdentifier("menu.metadata.save")
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.top, 12)
        .frame(height: 68)
    }

    private func save(_ editor: MetadataEditor) {
        let updated = editor.updatedScores()
        let changes = editor.membershipChanges
        let ids = editor.scores.compactMap(\.id)
        let collections = app.collections
        Task {
            await app.save(updated)
            for setlistID in changes.added {
                let existing = Set(library.items(in: setlistID).compactMap(\.scoreID))
                try? await collections.append(scoreIDs: ids.filter { !existing.contains($0) }, to: setlistID)
            }
            for setlistID in changes.removed {
                try? await collections.remove(scoreIDs: ids, from: setlistID)
            }
        }
        shell.dismissPanel()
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
            if let title = info.title, editor.isSingle { editor.values.title = title }
            if let author = info.author { editor.values.composers = author }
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
                .background(Theme.panel.control, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort setlists")
        .accessibilityIdentifier("menu.metadata.sortSetlists")
    }
}

// MARK: Properties

private struct PropertiesPane: View {
    @Bindable var editor: MetadataEditor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let score = editor.scores.first { preview(score) }
                ForEach(MetadataField.allCases) { field in
                    FieldRow(editor: editor, field: field)
                }
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func preview(_ score: Score) -> some View {
        let pageCount = max(score.pageCount, 1)
        return HStack(alignment: .top, spacing: 24) {
            PageThumbnail(score: score, page: editor.previewPage, size: CGSize(width: 188, height: 246))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 4) {
                if editor.isSingle {
                    Text(score.filename).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText).lineLimit(2)
                    Text(score.fileSizeText).font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                } else {
                    Text("\(editor.scores.count) Items").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                }
                Text("Page \(editor.previewPage + 1) of \(pageCount)")
                    .font(.system(size: 13)).foregroundStyle(Theme.panel.primaryText).padding(.top, 8)
                Spacer(minLength: 20)
                if editor.isSingle {
                    HStack(spacing: 34) {
                        stepButton("chevron.left", enabled: editor.previewPage > 0) { editor.previewPage -= 1 }
                        stepButton("chevron.right", enabled: editor.previewPage < pageCount - 1) { editor.previewPage += 1 }
                        Button { editor.coverPage = editor.previewPage } label: {
                            Image(systemName: editor.coverPage == editor.previewPage ? "book.pages.fill" : "book.pages")
                                .font(.system(size: 26))
                                .foregroundStyle(Theme.panel.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Use this page as the thumbnail")
                        .accessibilityIdentifier("menu.metadata.cover")
                    }
                    PageScrubber(page: $editor.previewPage, count: pageCount)
                        .frame(width: 220, height: 44)
                        .accessibilityIdentifier("menu.metadata.scrubber")
                }
            }
            .frame(height: 246)
        }
        .padding(.leading, 40)
        .padding(.top, 8)
        .padding(.bottom, 28)
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(enabled ? Theme.panel.accent : Theme.panel.tertiaryText)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

private struct FieldRow: View {
    @Bindable var editor: MetadataEditor
    let field: MetadataField

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: field.symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .frame(width: 24)
                Text(field.label).font(.system(size: 16)).foregroundStyle(Theme.panel.primaryText)
            }
            .frame(width: 122, alignment: .leading)
            HStack(spacing: 18) {
                Button { editor.toggle(field) } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Theme.panel.accent, lineWidth: 2)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(editor.applied.contains(field) ? Theme.panel.accent : Color.clear))
                        .overlay {
                            if editor.applied.contains(field) {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.panel.primaryText)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Apply \(field.label)")
                .accessibilityIdentifier("menu.metadata.apply.\(field.rawValue)")
                .accessibilityAddTraits(editor.applied.contains(field) ? .isSelected : [])
                valueEditor
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.panel.separator).frame(height: 0.5) }
        }
        .padding(.leading, 8)
        .padding(.vertical, 0)
        .frame(height: 44)
    }

    @ViewBuilder
    private var valueEditor: some View {
        switch field {
        case .title: textField(\.title, prompt: editor.isSingle ? "Title" : "Multiple values")
        case .composers: textField(\.composers, prompt: "")
        case .genres: textField(\.genres, prompt: "")
        case .tags: textField(\.tags, prompt: "")
        case .labels: textField(\.labels, prompt: "")
        case .reference: textField(\.reference, prompt: "")
        case .duration: textField(\.duration, prompt: "", keyboard: .numbersAndPunctuation)
        case .tempo: textField(\.tempo, prompt: "", keyboard: .numberPad)
        case .rating:
            ScaleSelector(value: $editor.values.rating, count: 5, symbol: "star.fill", identifier: "rating")
        case .difficulty:
            ScaleSelector(value: $editor.values.difficulty, count: 3, symbol: "circle.fill", identifier: "difficulty")
        case .key:
            Menu {
                Button("None") { editor.values.key = "" }
                ForEach(MusicalKeys.all, id: \.self) { key in Button(key) { editor.values.key = key } }
            } label: {
                Text(editor.values.key.isEmpty ? "-" : editor.values.key)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .frame(minWidth: 40, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("menu.metadata.key")
        }
    }

    private func textField(_ keyPath: WritableKeyPath<MetadataValues, String>, prompt: String, keyboard: UIKeyboardType = .default) -> some View {
        TextField("", text: Binding(get: { editor.values[keyPath: keyPath] }, set: { editor.values[keyPath: keyPath] = $0 }),
                  prompt: Text(prompt).foregroundStyle(Theme.panel.placeholderText))
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.secondaryText)
            .keyboardType(keyboard)
            .autocorrectionDisabled()
            .frame(minHeight: 44)
            .accessibilityIdentifier("menu.metadata.field.\(field.rawValue)")
    }
}

private struct ScaleSelector: View {
    @Binding var value: Int
    let count: Int
    let symbol: String
    let identifier: String

    var body: some View {
        HStack(spacing: 4) {
            Button { value = 0 } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.panel.tertiaryText)
                    .frame(width: 24, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear")
            ForEach(1...count, id: \.self) { level in
                Button { value = level } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 18))
                        .foregroundStyle(level <= value ? Theme.panel.accent : Theme.panel.emptyScale)
                        .frame(width: 22, height: 44)
                }
                .buttonStyle(.plain)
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
        VStack(spacing: 14) {
            FindField(text: $query, prompt: "Search", identifier: "menu.metadata.setlistSearch")
                .padding(.horizontal, 22)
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
            .contentMargins(.leading, 34, for: .scrollContent)
            .contentMargins(.trailing, 46, for: .scrollContent)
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

private struct PageScrubber: View {
    @Binding var page: Int
    let count: Int
    private let thumb: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let travel = max(proxy.size.width - thumb, 1)
            let steps = max(count - 1, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panel.scrubberTrack).frame(height: 10)
                Circle().fill(Theme.panel.primaryText).frame(width: thumb, height: thumb)
                    .offset(x: travel * CGFloat(page) / CGFloat(steps))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let fraction = min(max((value.location.x - thumb / 2) / travel, 0), 1)
                page = Int((fraction * CGFloat(steps)).rounded())
            })
        }
        .opacity(count < 2 ? 0.5 : 1)
        .allowsHitTesting(count > 1)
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
