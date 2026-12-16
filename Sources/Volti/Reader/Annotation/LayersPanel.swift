import SwiftUI

private enum LayersMetrics {
    static let width: CGFloat = 358
    static let thumbnail = CGSize(width: 84, height: 108)
    static let rowPadding: CGFloat = 6
    static let leading: CGFloat = 17
}

struct LayersPanel: View {
    let reader: ReaderModel
    let annotations: AnnotationModel
    @State private var editMode: EditMode = .inactive

    var body: some View {
        HStack(spacing: 0) {
            Theme.panel.lightScrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityIdentifier("annotation.layers.dismiss")
            panel
                .frame(width: LayersMetrics.width)
                .background(Theme.panel.sidebar.ignoresSafeArea())
                .transition(.move(edge: .trailing))
        }
        .ignoresSafeArea(edges: .horizontal)
        .panelSurface()
    }

    private func close() {
        withAnimation(Motion.layersPanel) { annotations.showsLayers = false }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Layers").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                HStack {
                    Spacer()
                    Button(editMode.isEditing ? "Done" : "Edit") {
                        withAnimation(Motion.editToggle) { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.panel.primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(Theme.panel.toolsSidebar, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("annotation.layers.edit")
                }
                .padding(.trailing, 8)
            }
            .frame(height: 56)
            Rectangle().fill(Theme.panel.hairline).frame(height: 0.5)
            List {
                pdfRow
                Section {
                    ForEach(annotations.scoreLayers) { layer in layerRow(layer) }
                        .onMove { annotations.reorder(scoreWide: true, from: $0, to: $1) }
                        .onDelete { offsets in offsets.map { annotations.scoreLayers[$0] }.forEach(annotations.delete) }
                    addRow(scoreWide: true)
                } header: {
                    sectionHeader("Score Layers")
                }
                Section {
                    ForEach(annotations.pageLayers(annotations.editingPage)) { layer in layerRow(layer) }
                        .onMove { annotations.reorder(scoreWide: false, from: $0, to: $1) }
                        .onDelete { offsets in
                            offsets.map { annotations.pageLayers(annotations.editingPage)[$0] }.forEach(annotations.delete)
                        }
                    addRow(scoreWide: false)
                } header: {
                    sectionHeader("Page Layers")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $editMode)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(Theme.panel.sectionCaption)
            .textCase(nil)
            .padding(.top, 4)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: 0, leading: LayersMetrics.leading, bottom: 0, trailing: 0))
    }

    private var pdfRow: some View {
        HStack(spacing: 20) {
            LayerPageThumbnail(reader: reader, page: annotations.editingPage)
            Text("PDF").font(.system(size: 18, weight: .medium)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            Button { annotations.hidesPDF.toggle() } label: {
                Image(systemName: annotations.hidesPDF ? "eye.slash" : "eye")
                    .font(.system(size: 19))
                    .foregroundStyle(Theme.panel.annotationAccent)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(annotations.hidesPDF ? "Show PDF" : "Hide PDF")
            .accessibilityIdentifier("annotation.layers.pdf.visibility")
        }
        .padding(.vertical, LayersMetrics.rowPadding)
        .listRowInsets(EdgeInsets(top: 0, leading: LayersMetrics.leading, bottom: 0, trailing: 14))
        .listRowBackground(Theme.panel.sidebar)
        .listRowSeparatorTint(Theme.panel.hairline)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .moveDisabled(true)
        .deleteDisabled(true)
    }

    private func layerRow(_ layer: AnnotationLayer) -> some View {
        let isActive = layer.id == annotations.activeLayerID
        return LayerRow(layer: layer, annotations: annotations, isActive: isActive)
            .listRowInsets(EdgeInsets(top: 0, leading: LayersMetrics.leading, bottom: 0, trailing: 14))
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { annotations.copyLayer(layer) }
                if annotations.canPasteLayer {
                    Button("Paste on Top", systemImage: "doc.on.clipboard") { annotations.pasteLayer(layer, replacing: false) }
                    Button("Replace", systemImage: "arrow.triangle.2.circlepath") { annotations.pasteLayer(layer, replacing: true) }
                }
                Button("Clear Page", systemImage: "eraser", role: .destructive) { annotations.clearLayer(layer) }
                Menu("Delete Layer…", systemImage: "trash") {
                    Button("Delete Layer", role: .destructive) { annotations.delete(layer) }
                }
            }
            .listRowBackground(isActive ? Theme.panel.control : Theme.panel.sidebar)
            .listRowSeparatorTint(Theme.panel.hairline)
    }

    private func addRow(scoreWide: Bool) -> some View {
        Button { annotations.addLayer(scoreWide: scoreWide) } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.panel.annotationAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Theme.panel.sidebar)
        .listRowSeparatorTint(Theme.panel.hairline)
        .moveDisabled(true)
        .deleteDisabled(true)
        .accessibilityLabel(scoreWide ? "Add score layer" : "Add page layer")
        .accessibilityIdentifier(scoreWide ? "annotation.layers.addScoreLayer" : "annotation.layers.addPageLayer")
    }
}

private struct LayerRow: View {
    let layer: AnnotationLayer
    let annotations: AnnotationModel
    let isActive: Bool
    @State private var name = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        HStack(spacing: 20) {
            LayerThumbnail(layer: layer, annotations: annotations, isActive: isActive)
            TextField("Layer", text: $name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Theme.panel.inset, in: RoundedRectangle(cornerRadius: 5))
                .focused($isNaming)
                .submitLabel(.done)
                .onSubmit { annotations.rename(layer, to: name) }
                .onChange(of: isNaming) { _, focused in if !focused { annotations.rename(layer, to: name) } }
                .accessibilityIdentifier("annotation.layers.name.\(layer.name)")
            VStack(spacing: 12) {
                iconButton(layer.isVisible ? "eye" : "eye.slash", tint: Theme.panel.annotationAccent, label: layer.isVisible ? "Hide" : "Show") {
                    annotations.toggleVisibility(layer)
                }
                .accessibilityIdentifier("annotation.layers.visibility.\(layer.name)")
                iconButton("square.on.square", tint: Theme.panel.mutedIcon, label: layer.isScoreLayer ? "Move to page layers" : "Move to score layers") {
                    annotations.toggleScope(layer)
                }
                .accessibilityIdentifier("annotation.layers.move.\(layer.name)")
                iconButton("plus.square.on.square", tint: Theme.panel.annotationAccent, label: "Duplicate") {
                    annotations.duplicate(layer)
                }
                .accessibilityIdentifier("annotation.layers.duplicate.\(layer.name)")
            }
        }
        .padding(.vertical, LayersMetrics.rowPadding)
        .contentShape(Rectangle())
        .rowAction { annotations.select(layer) }
        .onAppear { name = layer.name }
        .onChange(of: layer.name) { _, updated in name = updated }
        .accessibilityIdentifier("annotation.layers.row.\(layer.name)")
    }

    private func iconButton(_ symbol: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .foregroundStyle(tint)
                .frame(width: 36, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let square: CGFloat = 7
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.page.paper))
            for row in 0..<Int(ceil(size.height / square)) {
                for column in 0..<Int(ceil(size.width / square)) where (row + column).isMultiple(of: 2) {
                    let rect = CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square)
                    context.fill(Path(rect), with: .color(Theme.page.transparencyChecker))
                }
            }
        }
    }
}

private struct LayerThumbnail: View {
    let layer: AnnotationLayer
    let annotations: AnnotationModel
    let isActive: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let size = LayersMetrics.thumbnail
        let _ = annotations.contentRevision
        let image = AnnotationRenderer.image(
            of: [annotations.content(of: layer, page: annotations.editingPage)], size: size, scale: displayScale)
        ZStack {
            Checkerboard()
            if let image { Image(uiImage: image).resizable() }
        }
        .frame(width: size.width, height: size.height)
        .overlay(Rectangle().strokeBorder(isActive ? Theme.panel.annotationAccent : Theme.panel.thumbnailOutline, lineWidth: isActive ? 2.5 : 0.5))
    }
}

private struct LayerPageThumbnail: View {
    let reader: ReaderModel
    let page: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.page.paper
            if let image { Image(uiImage: image).resizable().scaledToFit() }
        }
        .frame(width: LayersMetrics.thumbnail.width, height: LayersMetrics.thumbnail.height)
        .overlay(Rectangle().strokeBorder(Theme.panel.thumbnailOutline, lineWidth: 0.5))
        .task(id: page) {
            guard let renderer = reader.renderer else { return }
            let pixels = CGSize(width: LayersMetrics.thumbnail.width * 3, height: LayersMetrics.thumbnail.height * 3)
            let shown = renderer.virtualPage(of: page)
            image = renderer.cachedPreview(index: shown)
            if let rendered = await renderer.preview(index: shown, pixelSize: pixels) { image = rendered }
        }
    }
}
