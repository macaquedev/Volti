import SwiftUI

private struct LayersMetrics {
    static let width: CGFloat = 360
    static let thumbnail = CGSize(width: 84, height: 108)
    static let rowPadding: CGFloat = 6
    let tiled: Bool
    var inset: CGFloat { tiled ? 20 : 16 }
    var spacing: CGFloat { tiled ? 15 : 12 }
    static let actionsWidth: CGFloat = 130
}

private struct LayerAction {
    enum Kind: String {
        case merge = "Merge"
        case clear = "Clear"
        case delete = "Delete"
    }

    let kind: Kind
    let layer: AnnotationLayer

    var title: String {
        kind == .merge ? "Merge Layers" : "\(kind.rawValue) “\(layer.name)”"
    }
}

struct LayersPanel: View {
    let reader: ReaderModel
    let annotations: AnnotationModel
    var tiled = false
    private var metrics: LayersMetrics { LayersMetrics(tiled: tiled) }
    @State private var editMode: EditMode = .inactive
    @State private var revealedID: Int64?
    @State private var pending: LayerAction?

    var body: some View {
        surface
            .panelSurface()
            .background { confirmation }
    }

    @ViewBuilder
    private var surface: some View {
        if tiled {
            panel.background(Theme.panel.sidebar.ignoresSafeArea(.container, edges: .vertical))
        } else {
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
            .overlay {
                if pending != nil {
                    Theme.panel.lightScrim.opacity(0.85).ignoresSafeArea()
                }
            }
        }
    }

    private var confirmation: some View {
        let showing = Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
        return PanelPrompt(isPresented: showing, title: pending?.title ?? "",
                           message: "Are you sure? This action cannot be undone.",
                           action: pending?.kind.rawValue ?? "", destructive: true) { [pending] _ in
            guard let pending else { return }
            switch pending.kind {
            case .merge: annotations.merge(pending.layer)
            case .clear: annotations.clearLayer(pending.layer)
            case .delete: annotations.delete(pending.layer)
            }
        }
        .frame(width: 0, height: 0)
    }

    private func close() {
        withAnimation(Motion.layersPanel) { annotations.showsLayers = false }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            Text("Layers")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: tiled ? 44 : 53)
                .overlay(alignment: .trailing) {
                    Button {
                        withAnimation(Motion.editToggle) {
                            revealedID = nil
                            editMode = editMode.isEditing ? .inactive : .active
                        }
                    } label: {
                        if editMode.isEditing {
                            Image(systemName: "checkmark")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Theme.status.destructive, in: Circle())
                        } else {
                            Text("Edit")
                                .font(.system(size: 17))
                                .foregroundStyle(Theme.panel.primaryText)
                                .frame(width: 62, height: 44)
                                .background(Theme.panel.toolsSidebar, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(editMode.isEditing ? "Done" : "Edit")
                    .accessibilityIdentifier("annotation.layers.edit")
                    .padding(.trailing, 10)
                }
                .padding(.bottom, tiled ? 10 : 0)
            Rectangle().fill(Theme.panel.hairline).frame(height: 0.5)
            List {
                pdfRow
                layerSection(annotations.scoreLayers, scoreWide: true)
                layerSection(annotations.pageLayers(annotations.editingPage), scoreWide: false)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $editMode)
        }
    }

    private func layerSection(_ layers: [AnnotationLayer], scoreWide: Bool) -> some View {
        Section {
            ForEach(layers) { layer in
                let isActive = layer.id == annotations.activeLayerID
                LayerRow(layer: layer, metrics: metrics, annotations: annotations, isActive: isActive,
                         canMerge: !scoreWide && layer.id != layers.first?.id,
                         editing: editMode.isEditing, revealedID: $revealedID) { kind in
                    revealedID = nil
                    pending = LayerAction(kind: kind, layer: layer)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(isActive ? Theme.panel.control : Theme.panel.sidebar)
                .listRowSeparatorTint(Theme.panel.hairline)
                .moveDisabled(layer.id == revealedID)
            }
            .onMove { from, to in
                revealedID = nil
                annotations.reorder(scoreWide: scoreWide, from: from, to: to)
            }
            addRow(scoreWide: scoreWide)
        } header: {
            sectionHeader(scoreWide ? "Score Layers" : "Page Layers")
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.panel.sectionCaption)
            .textCase(nil)
            .padding(.top, 4)
            .padding(.bottom, 4)
            .frame(height: tiled ? 50 : nil, alignment: .bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: 0, leading: metrics.inset, bottom: 0, trailing: 0))
    }

    private var pdfRow: some View {
        let hidden = annotations.pdfLayer?.isVisible == false
        let selected = annotations.isEditingPDFLayer
        return HStack(spacing: 12) {
            Button {
                revealedID = nil
                annotations.selectPDFLayer()
            } label: {
                HStack(spacing: metrics.spacing) {
                    LayerThumbnail(layer: annotations.pdfLayer, annotations: annotations,
                                   isActive: selected, renderer: reader.renderer)
                    Text("PDF").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("PDF")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("annotation.layers.pdf")
            Button { annotations.togglePDFVisibility() } label: {
                Image(systemName: hidden ? "eye.slash" : "eye")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hidden ? "Show PDF" : "Hide PDF")
            .accessibilityIdentifier("annotation.layers.pdf.visibility")
        }
        .padding(.vertical, LayersMetrics.rowPadding)
        .listRowInsets(EdgeInsets(top: 0, leading: metrics.inset, bottom: 0, trailing: metrics.inset))
        .listRowBackground(selected ? Theme.panel.control : Theme.panel.sidebar)
        .listRowSeparatorTint(Theme.panel.hairline)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .moveDisabled(true)
        .deleteDisabled(true)
    }

    private func addRow(scoreWide: Bool) -> some View {
        Button {
            revealedID = nil
            annotations.addLayer(scoreWide: scoreWide)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Theme.panel.accent)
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
    let metrics: LayersMetrics
    let annotations: AnnotationModel
    let isActive: Bool
    let canMerge: Bool
    let editing: Bool
    @Binding var revealedID: Int64?
    let request: (LayerAction.Kind) -> Void
    @State private var name = ""
    @FocusState private var isNaming: Bool

    private var revealed: Bool { editing && layer.id == revealedID }

    var body: some View {
        HStack(spacing: metrics.spacing) {
            if editing {
                Button {
                    isNaming = false
                    withAnimation(Motion.editToggle) { revealedID = layer.id }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Theme.status.destructive, in: Circle())
                        .frame(width: 28, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show actions for \(layer.name)")
                .accessibilityIdentifier("annotation.layers.actions.\(layer.name)")
            }
            Button {
                if revealedID != nil { revealedID = nil }
                else { annotations.select(layer) }
            } label: {
                LayerThumbnail(layer: layer, annotations: annotations, isActive: isActive)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(layer.name)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityIdentifier("annotation.layers.row.\(layer.name)")
            nameField
                .padding(.trailing, editing ? 15 : 0)
            if !editing { controls.padding(.leading, 4) }
        }
        .padding(.leading, metrics.inset)
        .padding(.trailing, editing ? 18 : metrics.inset)
        .frame(height: LayersMetrics.thumbnail.height + 2 * LayersMetrics.rowPadding)
        .offset(x: revealed ? -LayersMetrics.actionsWidth : 0)
        .overlay(alignment: .trailing) {
            if revealed {
                HStack(spacing: 10) {
                    actionButton(.clear, symbol: "xmark.circle", color: Theme.panel.removeAction)
                    actionButton(.delete, symbol: "trash", color: Theme.status.destructive)
                }
                .frame(width: LayersMetrics.actionsWidth)
                .frame(maxHeight: .infinity)
                .background(Theme.panel.sidebar)
                .transition(.move(edge: .trailing))
            }
        }
        .clipped()
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { annotations.copyLayer(layer) }
            if annotations.canPasteLayer {
                Button("Paste on Top", systemImage: "doc.on.clipboard") { annotations.pasteLayer(layer, replacing: false) }
                Button("Replace", systemImage: "arrow.triangle.2.circlepath") { annotations.pasteLayer(layer, replacing: true) }
            }
            Button("Clear", systemImage: "xmark.square", role: .destructive) { request(.clear) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !editing {
                Button("Delete", systemImage: "trash") { request(.delete) }.tint(Theme.status.destructive)
                Button("Clear", systemImage: "xmark.circle") { request(.clear) }.tint(Theme.panel.removeAction)
            }
        }
    }

    private var nameField: some View {
        TextField("Layer", text: $name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.panel.primaryText)
            .padding(.horizontal, 6)
            .frame(height: 28)
            .background(Theme.panel.inset, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.panel.hairline, lineWidth: 0.5))
            .focused($isNaming)
            .submitLabel(.done)
            .onSubmit { isNaming = false }
            .onChange(of: isNaming) { _, focused in
                if focused {
                    revealedID = nil
                    annotations.select(layer)
                } else {
                    commitName()
                }
            }
            .onDisappear { if isNaming { commitName() } }
            .onChange(of: editing) { _, _ in isNaming = false }
            .onChange(of: layer.name, initial: true) { _, updated in name = updated }
            .accessibilityIdentifier("annotation.layers.name.\(layer.name)")
    }

    private func commitName() {
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = layer.name }
        if name != layer.name { annotations.rename(layer, to: name) }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            iconButton(layer.isVisible ? "eye" : "eye.slash", label: layer.isVisible ? "Hide" : "Show") {
                annotations.toggleVisibility(layer)
            }
            .accessibilityIdentifier("annotation.layers.visibility.\(layer.name)")
            if !layer.isScoreLayer {
                iconButton("square.on.square.fill", label: "Merge", enabled: canMerge, badge: "arrow.up.left") { request(.merge) }
                    .accessibilityIdentifier("annotation.layers.merge.\(layer.name)")
                iconButton("plus.square.on.square.fill", label: "Duplicate") { annotations.duplicate(layer) }
                    .accessibilityIdentifier("annotation.layers.duplicate.\(layer.name)")
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, enabled: Bool = true,
                            badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .overlay {
                    if let badge {
                        Image(systemName: badge).font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Theme.panel.sidebar).offset(x: 2, y: 2)
                    }
                }
                .foregroundStyle(enabled ? Theme.panel.accent : Theme.panel.disabledText)
                .frame(width: 44, height: 33)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func actionButton(_ kind: LayerAction.Kind, symbol: String, color: Color) -> some View {
        Button { request(kind) } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(color, in: Circle())
                Text(kind.rawValue)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.panel.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("annotation.layers.\(kind.rawValue.lowercased()).\(layer.name)")
    }
}

private struct LayerThumbnail: View {
    let layer: AnnotationLayer?
    let annotations: AnnotationModel
    let isActive: Bool
    var renderer: PageRenderer? = nil
    @State private var paper: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let size = LayersMetrics.thumbnail
        let page = annotations.editingPage
        let imageSize = paper.map { size.fittingPage(aspect: $0.size.width / $0.size.height) } ?? size
        let _ = annotations.contentRevision
        ZStack(alignment: .top) {
            if renderer != nil {
                Theme.page.paper
                if let paper {
                    Image(uiImage: paper).resizable()
                        .frame(width: imageSize.width, height: imageSize.height)
                }
                // Dim just the score preview. Its edits sit above the wash.
                Theme.shadow.opacity(0.1)
            } else {
                Checkerboard(cell: 8)
            }
            if let layer, let image = AnnotationRenderer.image(
                of: [annotations.content(of: layer, page: page)], size: imageSize, scale: displayScale) {
                Image(uiImage: image).resizable().frame(width: imageSize.width, height: imageSize.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: isActive ? 3 : 0))
        .overlay(RoundedRectangle(cornerRadius: isActive ? 3 : 0)
            .strokeBorder(isActive ? Theme.panel.accent : Theme.panel.thumbnailOutline.opacity(0.45), lineWidth: isActive ? 2 : 1))
        .task(id: page) {
            guard let renderer else { return }
            let rendered = await renderer.originalPageImage(physical: page, width: size.width * displayScale)
            if !Task.isCancelled { paper = rendered }
        }
    }
}
