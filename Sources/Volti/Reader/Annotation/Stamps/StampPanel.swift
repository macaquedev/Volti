import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct StampPanel: View {
    let panel: PanelPreset
    @State private var newStampID: String?
    @State private var confirmingDeletion = false
    @State private var dragSession = UUID()
    @State private var page: Int
    @State private var indicatorFrame = CGRect.null
    @State private var custom = CustomStamps.shared
    @State private var editMode: EditMode = .none
    @State private var chosen = Set<String>()
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsBrowser = false
    @State private var browserSelection: String?
    @State private var drawing: Drawing?
    @State private var showsSymbolPrompt = false
    @State private var symbolName = ""
    @State private var photo: PhotosPickerItem?

    private enum EditMode { case none, select, rearrange }

    private struct Drawing: Identifiable {
        let id = UUID()
        let selection: String
        var source: String?
        var artwork: UIImage?
    }

    private var columns: [GridItem] {
        panel.tiled ? [GridItem(.adaptive(minimum: 58), spacing: 0)]
                    : Array(repeating: GridItem(.flexible(), spacing: 0), count: 5)
    }

    private static let musicIDs = StampLibrary.musicStamps.map(\.id)

    init(panel: PanelPreset) {
        self.panel = panel
        let initial = StampLibrary.set(containing: panel.value.stamp)
        _page = State(initialValue: Self.pageIndex(for: initial))
    }

    private static func pageIndex(for option: StampSet) -> Int {
        StampLibrary.sets.firstIndex { $0.id == option.id } ?? 0
    }

    private var current: StampSet { StampLibrary.sets[page] }
    private var selectedID: String { StampLibrary.stamp(id: panel.value.stamp).id }

    private var pages: [[Stamp]] {
        // One vertically scrolling grid per category. Only the first category is editable.
        let personal = custom.orderedIDs(including: Self.musicIDs).map { StampLibrary.stamp(id: $0) }
        return editMode == .none ? [personal] + StampLibrary.sets.dropFirst().map(\.stamps) : [personal]
    }

    private var canDelete: Bool {
        !chosen.isEmpty && chosen.isSubset(of: custom.ids) && chosen.isDisjoint(with: Self.musicIDs)
    }

    var body: some View {
        let pages = self.pages
        VStack(spacing: 0) {
            Group {
                if editMode == .none { header } else { editHeader }
            }
            .padding(.horizontal, 2)
            .padding(.top, panel.tiled ? 0 : 5)
            .padding(.bottom, 9)
            .background {
                if panel.tiled && editMode == .none {
                    Theme.annotationBar.toolRow.padding(.horizontal, -8).ignoresSafeArea(edges: .top)
                }
            }
            Divider().padding(.horizontal, -8)
            ZStack(alignment: .bottom) {
                // Keep the personal grid mounted when the other categories go
                // away during editing. Rebuilding a TabView loses its offset.
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { index, stamps in
                            grid(stamps, index: index)
                                .containerRelativeFrame(.horizontal)
                                .id(index)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: Binding<Int?>(get: { page }, set: { if let value = $0 { page = value } }))
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollIndicators(.hidden, axes: .horizontal)
                .padding(.horizontal, -8)
                if editMode == .none {
                    VStack(spacing: 8) {
                        pageDots(count: pages.count).padding(.bottom, 16)
                        controls
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .background {
            if editMode != .none {
                Color(uiColor: .systemBackground).padding(.vertical, panel.tiled ? 0 : -28)
            }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .nestedCard(isPresented: $showsBrowser, height: 660, backdrop: Theme.panel.scrim) {
            StampImageBrowser(onAdd: importImages)
        }
        .fullScreenCover(item: $drawing) { draft in
            StampDrawingSheet(original: draft.artwork) { data in
                guard panel.current?.stamp == draft.selection else { return false }
                if let source = draft.source { return publish(data, from: source, replacing: true) }
                return use(custom.addImage(data), size: 40)
            }
            .panelOverlay()
        }
        .onChange(of: photo) { _, item in importPhoto(item) }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { importFile($0) }
        .alert("Add Symbol", isPresented: $showsSymbolPrompt) {
            TextField("SF Symbol name", text: $symbolName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add") { addSymbol() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func grid(_ stamps: [Stamp], index: Int) -> some View {
        let selectedID = self.selectedID
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(stamps) { stamp in cell(stamp, index: index, selectedID: selectedID) }
                }
                .padding(.horizontal, panel.tiled ? 0 : -4)
                .padding(.bottom, editMode == .none ? 94 : 0)
            }
            .onChange(of: newStampID) { _, id in
                // Centre a new drawing above the bottom controls.
                if index == 0, let id { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.44)) }
            }
        }
    }

    private func pageDots(count: Int) -> some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(Theme.annotationBar.icon.opacity(index == page ? 0.84 : 0.2))
                    .frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 9)
        .background(.thinMaterial, in: Capsule())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { indicatorFrame = $0 }
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack {
            Menu {
                Section("Add Stamp") {
                    Button("Draw", systemImage: "scribble") { drawing = Drawing(selection: panel.value.stamp) }
                    Button("Photo Library", systemImage: "photo") { showsPhotos = true }
                    Button("Files", systemImage: "folder") { showsFiles = true }
                    Button("Browse Images", systemImage: "doc") {
                        browserSelection = panel.current?.stamp
                        showsBrowser = browserSelection != nil
                    }
                    Button("Symbol", systemImage: "sparkles") { symbolName = ""; showsSymbolPrompt = true }
                }
                Section("Edit") {
                    Button("Rearrange...", systemImage: "arrow.up.right.square") { editMode = .rearrange }
                    Button("Select...", systemImage: "square.grid.2x2") { editMode = .select }
                }
            } label: {
                circleLabel("ellipsis", enabled: page == 0)
            }
            .tint(.primary)
            .disabled(page != 0)
            .accessibilityIdentifier("annotation.stampPanel.menu")
            Spacer()
            Menu {
                Section {
                    setButton(StampLibrary.sets[0])
                }
                ForEach(StampLibrary.sets.dropFirst()) { option in
                    setButton(option)
                }
            } label: {
                HStack(spacing: 8) {
                    Text(current.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                    Image(systemName: "chevron.down.circle.fill").font(.system(size: 17)).symbolRenderingMode(.hierarchical).foregroundStyle(.secondary)
                }
            }
            .tint(.primary)
            .accessibilityIdentifier("annotation.stampSet.menu")
            Spacer()
            if panel.tiled {
                Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
            } else {
                Button { panel.annotations.showsToolPanel = false } label: { circleLabel("xmark") }
                    .buttonStyle(.plain)
                    .tint(.primary)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("annotation.stampPanel.close")
            }
        }
    }

    private func setButton(_ option: StampSet) -> some View {
        let symbol = switch option.id {
        case "music": "person"
        case "pro": "checkmark.seal"
        case "symbols": "paperclip"
        case "people": "figure.wave"
        case "arrows": "arrow.up.left.arrow.down.right"
        case "alphanumeric": "a.circle"
        case "media": "playpause.circle"
        default: "square.grid.2x2"
        }
        return Button(option.title, systemImage: symbol) { show(option) }
            .accessibilityIdentifier("annotation.stampSet.\(option.id)")
    }

    private func circleLabel(_ symbol: String, enabled: Bool = true) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 22))
            .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.3))
            .frame(width: 44)
            .stampControl()
    }

    @ViewBuilder
    private func cell(_ stamp: Stamp, index: Int, selectedID: String) -> some View {
        let selected = editMode == .select ? chosen.contains(stamp.id) :
            editMode == .none && selectedID == stamp.id
        let tint = editMode == .none && selected ? panel.value.stampTint?.color : nil
        let tile = StampGlyph(stamp: stamp, tint: tint, inPicker: true)
            .frame(width: 38, height: 38)
            .frame(width: 48, height: 48)
            .background(selected ? Color.primary.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        Group {
            if editMode == .rearrange {
                tile.draggable(dragSession.uuidString + stamp.id)
                    .dropDestination(for: String.self) { values, _ in
                        let prefix = dragSession.uuidString
                        guard values.count == 1, let value = values.first, value.hasPrefix(prefix) else { return false }
                        return custom.place(String(value.dropFirst(prefix.count)), relativeTo: stamp.id, including: Self.musicIDs)
                    }
            } else if editMode == .none && selected {
                Menu { actions(stamp, index: index) } label: { tile }
                    .menuOrder(.fixed)
                    .tint(.primary)
                    .buttonStyle(.plain)
            } else {
                // iPadOS expands tap targets inside nested scroll views. Even
                // a tap on the indicator can be routed to the tile below it.
                tile.onTapGesture(coordinateSpace: .global) { location in
                    guard editMode != .none || !indicatorFrame.contains(location) else { return }
                    tap(stamp)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { tap(stamp) }
                .contextMenu { if editMode == .none { actions(stamp, index: index) } }
                .tint(.primary)
            }
        }
        .frame(height: 58)
        .accessibilityLabel(stamp.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("annotation.stamp.\(stamp.id)")
    }

    @ViewBuilder
    private func actions(_ stamp: Stamp, index: Int) -> some View {
        if index == 0 {
            Button("Edit", systemImage: "scribble") {
                guard let selection = panel.current?.stamp, isPersonal(stamp.id),
                      let artwork = stamp.editableArtwork else { return }
                drawing = Drawing(selection: selection, source: stamp.id, artwork: artwork)
            }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                guard let data = stamp.editableArtwork?.pngData() else { return }
                publish(data, from: stamp.id, replacing: false)
            }
            PanelDeleteMenu { if isPersonal(stamp.id) { remove([stamp.id]) } }
        } else {
            Button("Copy", systemImage: "doc.on.doc") {
                guard editMode == .none, page == index, current.stamps.contains(stamp),
                      let data = stamp.editableArtwork?.pngData() else { return }
                use(custom.storePNG(data), size: 20, afterSelection: false)
            }
        }
    }

    private func isPersonal(_ id: String) -> Bool {
        editMode == .none && page == 0 && custom.orderedIDs(including: Self.musicIDs).contains(id)
    }

    // A drawing can outlive the stamp or preset that opened it. Preserve prior
    // artwork for existing marks and publish only into a current palette.
    @discardableResult
    private func publish(_ data: Data, from source: String, replacing: Bool) -> Bool {
        guard var original = panel.current, isPersonal(source) else { return false }
        original.stamp = source
        return use(custom.publish(data, source: source, replacing: replacing, including: Self.musicIDs),
                   size: original.stampSize, afterSelection: false, scroll: false)
    }

    private func remove(_ ids: Set<String>) {
        let order = custom.orderedIDs(including: Self.musicIDs)
        let remaining = order.filter { !ids.contains($0) }
        guard let current = panel.current, !remaining.isEmpty,
              custom.remove(ids, including: Self.musicIDs) else { return }
        let selected = StampLibrary.stamp(id: current.stamp).id
        if ids.contains(selected), let index = order.firstIndex(of: selected) {
            let previous = order[..<index].last { !ids.contains($0) }
            panel.update { $0.stamp = previous ?? remaining[0] }
        }
        show(StampLibrary.sets[0])
    }

    private var editHeader: some View {
        ZStack {
            Text(editMode == .select ? "Edit" : "Rearranging...").font(.system(size: 17, weight: .semibold))
            HStack {
                if editMode == .select {
                    CircleIconButton(symbol: "trash", label: "Delete", iconSize: 22, tint: .white, fill: .red) {
                        confirmingDeletion = true
                    }
                    .disabled(!canDelete)
                    .confirmationDialog(chosen.count == 1 ? "Are you sure you want to delete this item?" :
                        "Are you sure you want to delete these items?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            if canDelete { remove(chosen) }
                        }
                    }
                }
                Spacer()
                FilledCheckButton(label: "Done") { show(StampLibrary.sets[0]) }
            }
        }
        .accessibilityIdentifier("annotation.stampPanel.editBar")
    }

    private func show(_ option: StampSet) {
        page = Self.pageIndex(for: option)
        editMode = .none
        chosen = []
    }

    private func tap(_ stamp: Stamp) {
        if editMode == .select {
            if !chosen.insert(stamp.id).inserted { chosen.remove(stamp.id) }
        } else if editMode == .none {
            panel.update(activate: true) { $0.stamp = stamp.id }
        }
    }

    @discardableResult
    private func use(_ makeID: @autoclosure () -> String?, size: Double? = nil,
                     afterSelection: Bool = true, scroll: Bool = true) -> Bool {
        guard panel.current != nil, let id = makeID() else { return false }
        panel.update(activate: true) { updated in
            if afterSelection {
                let selected = StampLibrary.stamp(id: updated.stamp).id
                custom.place(id, relativeTo: selected, after: true, including: Self.musicIDs)
            }
            show(StampLibrary.sets[0])
            updated.stamp = id
            if scroll { newStampID = id }
            if let size { updated.stampSize = size }
        }
        return true
    }

    private func importImages(_ pngs: [Data]) -> Bool {
        guard let current = panel.current, current.stamp == browserSelection else { return false }
        let anchor = StampLibrary.set(containing: current.stamp).id == "music"
            ? StampLibrary.stamp(id: current.stamp).id : nil
        guard let ids = custom.insertPNGs(pngs, after: anchor, including: Self.musicIDs),
              let last = ids.last else { return false }
        panel.update(activate: true) { preset in
            for id in ids {
                preset.stamp = id
                preset.stampSize = 40
            }
        }
        show(StampLibrary.sets[0])
        newStampID = last
        return true
    }

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self) { use(custom.addImage(data)) }
            photo = nil
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url) { use(custom.addImage(data)) }
    }

    private func addSymbol() {
        use(custom.addSymbol(named: symbolName))
    }

    private var controls: some View {
        HStack(spacing: 8) {
            PercentageSlider(title: "Stamps", value: sizeBinding, id: "annotation.stampPanel.size") { value in
                panel.update { $0.scaleAllStamps(to: value) }
            }
            .panelSlider()
            HStack(spacing: 28) {
                Button { toggleTint() } label: {
                    Image(systemName: tints ? "paintbrush.fill" : "paintbrush").font(.system(size: 22))
                        .frame(width: 24, height: 32)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tint")
                .accessibilityValue(tints ? "On" : "Off")
                .accessibilityIdentifier("annotation.stampPanel.tint")
                InkColourWell(colour: colourBinding, supportsOpacity: false)
                    .disabled(!tints)
                    .mask {
                        if tints { Rectangle() }
                        else { Circle().strokeBorder(lineWidth: 5) }
                    }
                    .opacity(tints ? 1 : 0.25)
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .stampControl()
        }
        .padding(.horizontal, 2)
    }

    private var tints: Bool { panel.value.tintsStamps }

    private func toggleTint() {
        panel.update { $0.tintsStamps.toggle() }
    }

    private var sizeBinding: Binding<Double> {
        Binding(get: { panel.value.stampSize }, set: { value in
            panel.update { $0.stampSize = value }
        })
    }

    private var colourBinding: Binding<RGBA> {
        Binding(get: { panel.value.colour }, set: { value in
            panel.update { $0.colour = value }
        })
    }
}

extension PercentageSlider {
    func panelSlider() -> some View {
        padding(.leading, 18)
            .padding(.trailing, 12)
            .stampControl()
    }
}

private extension View {
    func stampControl() -> some View {
        frame(height: 44)
            // The grid can scroll beneath these controls.
            .background(Theme.annotationBar.toolRow, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
    }
}
