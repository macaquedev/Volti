import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The floating panel forScore opens when the selected stamp tool is tapped again.
struct StampPanel: View {
    let annotations: AnnotationModel
    @State private var set: StampSet
    @State private var page = 0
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
    private static let rowsPerPage = 9

    init(annotations: AnnotationModel) {
        self.annotations = annotations
        _set = State(initialValue: StampLibrary.set(containing: annotations.selectedPreset?.stamp ?? StampLibrary.defaultID))
    }

    private var preset: AnnotationPreset? { annotations.selectedPreset }

    private var current: StampSet { self.set.id == CustomStamps.setID ? custom.set : self.set }

    private var pages: [[Stamp]] {
        let size = Self.columns * Self.rowsPerPage
        let stamps = current.stamps
        return stride(from: 0, to: stamps.count, by: size).map { Array(stamps[$0..<min($0 + size, stamps.count)]) }
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            ZStack(alignment: .bottom) {
                TabView(selection: $page) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, stamps in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: Self.columns), spacing: 11) {
                            ForEach(stamps) { stamp in cell(stamp) }
                        }
                        .padding(.horizontal, -8)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .id(set.id)
                VStack(spacing: 8) {
                    if pages.count > 1 { pageDots }
                    if editMode != .none { editBar }
                    controls
                }
            }
        }
        .padding(.horizontal, 8)
        .photosPicker(isPresented: $showsPhotos, selection: $photo, matching: .images)
        .sheet(isPresented: $showsBrowser) {
            StampImageBrowser { data in use(custom.addImage(data)) }
        }
        .fullScreenCover(isPresented: $showsDrawing) {
            StampDrawingSheet { data in use(custom.addImage(data)) }
                .presentationBackground(.clear)
        }
        .onChange(of: photo) { _, item in importPhoto(item) }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { importFile($0) }
        .alert("Add Symbol", isPresented: $showsSymbolPrompt) {
            TextField("SF Symbol name", text: $symbolName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add") { addSymbol() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(pages.indices, id: \.self) { index in
                Circle().fill(index == page ? Color.primary : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.thinMaterial, in: Capsule())
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack {
            Menu {
                Section("Add Stamp") {
                    Button("Draw", systemImage: "pencil.tip") { showsDrawing = true }
                    Button("Photo Library", systemImage: "photo.on.rectangle") { showsPhotos = true }
                    Button("Files", systemImage: "folder") { showsFiles = true }
                    Button("Browse Images", systemImage: "photo.stack") { showsBrowser = true }
                    Button("Symbol", systemImage: "star") { symbolName = ""; showsSymbolPrompt = true }
                }
                Section("Edit") {
                    Button("Rearrange...", systemImage: "arrow.up.arrow.down") { startEditing(.rearrange) }
                        .disabled(custom.ids.count < 2)
                    Button("Select...", systemImage: "checkmark.circle") { startEditing(.select) }
                        .disabled(custom.ids.isEmpty)
                }
            } label: {
                circleLabel("ellipsis")
            }
            .tint(.primary)
            .accessibilityIdentifier("annotation.stampPanel.menu")
            Spacer()
            Menu {
                ForEach(StampLibrary.sets) { option in
                    Button(option.title) { show(option) }
                        .accessibilityIdentifier("annotation.stampSet.\(option.id)")
                }
                if !custom.ids.isEmpty {
                    Button("Custom") { show(custom.set) }
                        .accessibilityIdentifier("annotation.stampSet.custom")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(current.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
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
        .padding(.top, 4)
    }

    private func circleLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(Color(uiColor: .systemBackground), in: Circle())
    }

    private func cell(_ stamp: Stamp) -> some View {
        let isSelected = preset.map { StampLibrary.stamp(id: $0.stamp).id == stamp.id } ?? false
        let isChosen = chosen.contains(stamp.id)
        return Button {
            tap(stamp)
        } label: {
            StampGlyph(stamp: stamp, colour: .primary)
                .frame(width: 48, height: 46)
                .background(isSelected || isChosen ? Theme.annotationBar.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if editMode == .select {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14)).foregroundStyle(Theme.annotationBar.accent)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stamp.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.stamp.\(stamp.id)")
    }

    private var editBar: some View {
        HStack {
            Text(editMode == .select ? "\(chosen.count) selected" : "Tap a stamp to move it first")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            if editMode == .select {
                Button("Delete", role: .destructive) {
                    custom.remove(chosen)
                    chosen = []
                    if custom.ids.isEmpty { editMode = .none; show(StampLibrary.sets[0]) }
                }
                .disabled(chosen.isEmpty)
            }
            Button("Done") { editMode = .none; chosen = [] }.fontWeight(.semibold)
        }
        .padding(.horizontal, 6)
        .accessibilityIdentifier("annotation.stampPanel.editBar")
    }

    private func show(_ option: StampSet) {
        set = option
        page = 0
        editMode = .none
        chosen = []
    }

    private func startEditing(_ mode: EditMode) {
        show(custom.set)
        editMode = mode
    }

    private func tap(_ stamp: Stamp) {
        switch editMode {
        case .none:
            guard var updated = preset else { return }
            updated.stamp = stamp.id
            annotations.update(updated)
        case .select:
            if chosen.contains(stamp.id) { chosen.remove(stamp.id) } else { chosen.insert(stamp.id) }
        case .rearrange:
            custom.moveToFront(stamp.id)
        }
    }

    private func use(_ id: String?) {
        guard let id else { return }
        show(custom.set)
        guard var updated = preset else { return }
        updated.stamp = id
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
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(uiColor: .systemBackground), in: Capsule())
            HStack(spacing: 10) {
                Button { toggleTint() } label: {
                    Image(systemName: "paintbrush.pointed.fill").font(.system(size: 20))
                        .foregroundStyle(tints ? Theme.annotationBar.accent : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tint")
                .accessibilityValue(tints ? "On" : "Off")
                .accessibilityIdentifier("annotation.stampPanel.tint")
                InkColourWell(colour: colourBinding, supportsOpacity: false)
                    .disabled(!tints).opacity(tints ? 1 : 0.35)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(uiColor: .systemBackground), in: Capsule())
        }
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
