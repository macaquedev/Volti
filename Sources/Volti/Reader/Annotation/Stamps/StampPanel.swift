import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The floating panel forScore opens when the selected stamp tool is tapped again.
struct StampPanel: View {
    let annotations: AnnotationModel
    @State private var revealSelection = true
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
    @State private var showsDrawing = false
    @State private var showsSymbolPrompt = false
    @State private var symbolName = ""
    @State private var photo: PhotosPickerItem?

    private enum EditMode { case none, select, rearrange }

    private static let columns = 5
    private static let musicIDs = StampLibrary.musicStamps.map(\.id)

    init(annotations: AnnotationModel) {
        self.annotations = annotations
        let initial = StampLibrary.set(containing: annotations.selectedPreset?.stamp ?? StampLibrary.defaultID)
        _page = State(initialValue: Self.pageIndex(for: initial))
    }

    private static func pageIndex(for option: StampSet) -> Int {
        StampLibrary.sets.firstIndex { $0.id == option.id } ?? 0
    }

    private var preset: AnnotationPreset? { annotations.selectedPreset }

    private var current: StampSet { StampLibrary.sets[page] }
    private var selectedID: String? { preset.map { StampLibrary.stamp(id: $0.stamp).id } }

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
            .padding(.top, 5)
            .padding(.bottom, 9)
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
            if editMode != .none { Color(uiColor: .systemBackground).padding(.vertical, -28) }
        }
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .sheet(isPresented: $showsBrowser) {
            StampImageBrowser { data in use(custom.addImage(data)) }
        }
        .fullScreenCover(isPresented: $showsDrawing) {
            StampDrawingSheet { data in use(custom.addImage(data), size: 40) }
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: Self.columns), spacing: 0) {
                    ForEach(stamps) { stamp in cell(stamp, selectedID: selectedID) }
                }
                .padding(.horizontal, -4)
                .padding(.bottom, editMode == .none ? 94 : 0)
            }
            .onAppear {
                guard index == page, revealSelection else { return }
                revealSelection = false
                guard let selectedID, let slot = stamps.firstIndex(where: { $0.id == selectedID }) else { return }
                // Keep a row of context above the selected stamp where possible.
                proxy.scrollTo(stamps[max(0, slot - Self.columns)].id, anchor: .top)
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
                    Button("Draw", systemImage: "scribble") { showsDrawing = true }
                    Button("Photo Library", systemImage: "photo") { showsPhotos = true }
                    Button("Files", systemImage: "folder") { showsFiles = true }
                    Button("Browse Images", systemImage: "doc") { showsBrowser = true }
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
            Button { annotations.showsToolPanel = false } label: { circleLabel("xmark") }
                .buttonStyle(.plain)
                .tint(.primary)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("annotation.stampPanel.close")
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
    private func cell(_ stamp: Stamp, selectedID: String?) -> some View {
        let selected = editMode == .select ? chosen.contains(stamp.id) :
            editMode == .none && selectedID == stamp.id
        let tile = StampGlyph(stamp: stamp, colour: .primary, inPicker: true)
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
            }
        }
        .frame(height: 58)
        .accessibilityLabel(stamp.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("annotation.stamp.\(stamp.id)")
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
                            guard canDelete, custom.remove(chosen) else { return }
                            show(StampLibrary.sets[0])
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
        } else if editMode == .none, var updated = preset {
            updated.stamp = stamp.id
            annotations.update(updated)
        }
    }

    private func use(_ id: String?, size: Double? = nil) {
        guard let id else { return }
        guard var updated = preset else { return }
        let selected = StampLibrary.stamp(id: updated.stamp).id
        custom.place(id, relativeTo: selected, after: true, including: Self.musicIDs)
        show(StampLibrary.sets[0])
        updated.stamp = id
        newStampID = id
        if let size { updated.stampSize = size }
        annotations.update(updated)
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
                guard var updated = preset else { return }
                updated.scaleAllStamps(to: value)
                annotations.update(updated)
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .stampControl()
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

    private var tints: Bool { preset?.tintsStamps ?? true }

    private func toggleTint() {
        guard var updated = preset else { return }
        updated.tintsStamps.toggle()
        annotations.update(updated)
    }

    private var sizeBinding: Binding<Double> {
        Binding(
            get: { preset?.stampSize ?? 20 },
            set: { value in
                guard var updated = preset else { return }
                updated.stampSize = value
                annotations.update(updated)
            })
    }

    private var colourBinding: Binding<RGBA> {
        Binding(
            get: { preset?.colour ?? .black },
            set: { value in
                guard var updated = preset else { return }
                updated.colour = value
                annotations.update(updated)
            })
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
