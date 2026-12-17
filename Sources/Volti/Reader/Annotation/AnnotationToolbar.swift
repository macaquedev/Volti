import SwiftUI

enum AnnotationToolbarMetrics {
    static let titleRowHeight: CGFloat = 53
    static let toolRowHeight: CGFloat = 42
    static let height: CGFloat = titleRowHeight + toolRowHeight + 1
    static let presetWidth: CGFloat = 44
    static let toolWidth: CGFloat = 44
    static let gripWidth: CGFloat = 46
    static let buttonWidth: CGFloat = 57
    static let cancelCenter = gripWidth + buttonWidth / 2
}

struct AnnotationToolbar: View {
    let reader: ReaderModel
    let annotations: AnnotationModel
    @State private var gripTranslation: CGFloat = 0
    @State private var editingPreset: UUID?
    @AppStorage(SettingsReset.drawingPresetsKey) private var storedPresets: Data?
    @State private var showsPresets = false
    @Environment(ShellModel.self) private var shell
    @Environment(\.scenePhase) private var phase
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        VStack(spacing: 0) {
            if annotations.barAtBottom {
                hairline
                toolRow
                hairline
                titleRow
            } else {
                titleRow
                hairline
                toolRow
                hairline
            }
        }
        .background(alignment: annotations.barAtBottom ? .bottom : .top) {
            Theme.annotationBar.background.ignoresSafeArea()
        }
        .annotationBarSurface()
        .offset(y: gripTranslation)
        .opacity(reader.pencilActivity.exit == .never ? 1 : 0)
        .disabled(annotations.showsDiscardPrompt)
        .allowsHitTesting(reader.pencilActivity.exit == .never)
        .accessibilityHidden(reader.pencilActivity.exit != .never)
        .onChange(of: storedPresets, initial: true) { _, _ in
            annotations.refreshPresets()
            if let id = editingPreset, !annotations.presets.contains(where: { $0.id == id }) {
                editingPreset = nil
            }
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { reader.pencilActivity = PencilActivity() }
        }
        .task(id: reader.pencilActivity) { [scheduled = reader.pencilActivity] in
            guard let delay = scheduled.delay else { return }
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, tabs.active === reader, annotations.isEditing,
                  reader.pencilActivity.claimExit(for: scheduled) else { return }
            guard tabs.placeholderTitle == nil, reader.annotations === annotations,
                  let window = reader.pencilSurface?.window, window.isKeyWindow,
                  window.windowScene?.activationState == .foregroundActive,
                  window.rootViewController?.presentedViewController == nil,
                  phase == .active, !shell.panels.isPresented, shell.menus.overlay == nil,
                  !showsPresets, !annotations.showsDiscardPrompt,
                  !annotations.showsLayers, !annotations.showsToolPanel,
                  !annotations.hiddenLayerWarning, annotations.tool != .text else { return }
            annotations.finishEditing(saving: true)
        }
        .onDisappear { reader.pencilActivity = PencilActivity() }
        .onReceive(NotificationCenter.default.publisher(for: .pencilPresetPicker)) { event in
            if (event.object as? AnnotationModel) === annotations { showsPresets = true }
        }
        .popover(isPresented: $showsPresets) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(annotations.presets) { preset in
                        Button {
                            annotations.tool = .preset(preset.id)
                            showsPresets = false
                        } label: {
                            PresetGlyph(preset: preset).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(preset.kind.title)
                    }
                }
            }
            .frame(width: 352, height: 52)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var hairline: some View {
        Rectangle().fill(Theme.annotationBar.hairline).frame(height: 0.5)
    }

    private var title: String {
        let layer = annotations.activeLayer?.name ?? "Layer 1"
        return "Page \(annotations.editingPage + 1) (\(layer))"
    }

    private var titleRow: some View {
        ZStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.annotationBar.icon)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: tabs.tiledAnnotations == nil ? .center : .leading)
                .padding(.horizontal, tabs.tiledAnnotations == nil ? 0 : 110)
                .accessibilityIdentifier("annotation.title")
            HStack(spacing: 0) {
                grip
                barButton("xmark", label: "Cancel", identifier: "annotation.cancel") {
                    if !UserDefaults.standard.bool(forKey: AnnotationDiscardPrompt.preference),
                       !annotations.canCancelWithoutDiscarding {
                        annotations.showsDiscardPrompt = true
                    } else {
                        annotations.finishEditing(saving: false)
                    }
                }
                Spacer()
                if UserDefaults.standard.bool(forKey: SettingsKeys.preventFingerDrawing) {
                    barButton(annotations.pencilOnly ? "hand.raised" : "hand.raised.fill",
                              label: annotations.pencilOnly ? "Allow Finger Drawing" : "Only Draw with Pencil",
                              identifier: "annotation.fingers") { annotations.pencilOnly.toggle() }
                }
                barButton("chevron.left", label: "Previous page", identifier: "annotation.previous") { reader.turn(.previous) }
                barButton("chevron.right", label: "Next page", identifier: "annotation.next") { reader.turn(.next) }
                barButton("checkmark", label: "Done", identifier: "annotation.done") {
                    annotations.finishEditing(saving: true)
                }
                grip
            }
        }
        .offset(y: -1)
        .frame(height: AnnotationToolbarMetrics.titleRowHeight)
        .background(Theme.annotationBar.background)
    }

    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(Theme.annotationBar.grip)
            .frame(width: AnnotationToolbarMetrics.gripWidth, height: AnnotationToolbarMetrics.titleRowHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { gripTranslation = $0.translation.height }
                    .onEnded { value in
                        let moved = value.translation.height
                        withAnimation(Motion.layersPanel) {
                            gripTranslation = 0
                            if !annotations.barAtBottom && moved > 120 { annotations.barAtBottom = true }
                            if annotations.barAtBottom && moved < -120 { annotations.barAtBottom = false }
                        }
                    })
            .accessibilityLabel("Move toolbar")
            .accessibilityAction { annotations.barAtBottom.toggle() }
            .accessibilityIdentifier("annotation.grip")
    }

    private func barButton(_ symbol: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Theme.annotationBar.icon)
                .frame(width: AnnotationToolbarMetrics.buttonWidth, height: AnnotationToolbarMetrics.titleRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var toolRow: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(annotations.presets) { preset in
                            PresetButton(preset: preset, annotations: annotations, editingID: $editingPreset)
                        }
                        Button {
                            let id = annotations.addPreset()
                            // Wait for the new popover anchor to join the toolbar.
                            DispatchQueue.main.async { editingPreset = id }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 24, weight: .regular))
                                .foregroundStyle(Theme.annotationBar.accent)
                                .frame(width: AnnotationToolbarMetrics.presetWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add preset")
                        .accessibilityIdentifier("annotation.addPreset")
                    }
                }
                .onChange(of: editingPreset) { _, id in if let id { proxy.scrollTo(id) } }
            }
            Spacer(minLength: 0)
            divider
            toolButton("ruler", label: "Ruler", identifier: "annotation.ruler", isSelected: annotations.isRulerActive) {
                annotations.isRulerActive.toggle()
            }
            ToolOptionsButton(annotations: annotations, tool: .lasso, symbol: annotations.lassoShape.symbol,
                              label: "Select", identifier: "annotation.lasso") {
                Section("Lasso") {
                    ForEach(LassoShape.allCases) { shape in
                        // Re-selecting the checked shape also drops the current selection.
                        Toggle(isOn: Binding(get: { annotations.lassoShape == shape },
                                             set: { _ in annotations.lassoShape = shape })) {
                            Label(shape.title, systemImage: shape.symbol)
                        }
                        .menuActionDismissBehavior(.enabled)
                        .accessibilityIdentifier("annotation.lasso.\(shape.rawValue)")
                    }
                }
            }
            toolButton("character.cursor.ibeam", label: "Text", identifier: "annotation.text", isSelected: annotations.tool == .text) {
                annotations.tool = .text
            }
            ToolOptionsButton(annotations: annotations, tool: .eraser, symbol: "eraser",
                              label: "Eraser", identifier: "annotation.eraser") {
                EraserSizePopover(annotations: annotations)
            }
            ClearLayerButton(annotations: annotations)
            divider
            toolButton("arrowshape.turn.up.backward", label: "Undo", identifier: "annotation.undo", isSelected: false) {
                annotations.undoManager?.undo()
            }
            .disabled(!annotations.canUndo)
            .frame(width: 53)
            toolButton("arrowshape.turn.up.forward", label: "Redo", identifier: "annotation.redo", isSelected: false) {
                annotations.undoManager?.redo()
            }
            .disabled(!annotations.canRedo)
            .frame(width: 53)
            divider
            let count = annotations.scoreLayers.count + annotations.pageLayers(annotations.editingPage).count
            toolButton(count > 1 ? "square.3.layers.3d.top.filled" : "square.3.layers.3d",
                       label: "Layers", identifier: "annotation.layers",
                       isSelected: annotations.showsLayers, angle: .degrees(120)) {
                if tabs.tiledAnnotations != nil {
                    shell.annotationPaletteID = nil
                } else {
                    withAnimation(Motion.layersPanel) { annotations.showsLayers.toggle() }
                }
            }
            .overlay {
                if count > 1 {
                    Text(String(count))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 11, height: 12)
                        .minimumScaleFactor(0.6)
                        .transformEffect(CGAffineTransform(a: 1, b: -0.55, c: 0, d: 1, tx: 0, ty: 3))
                        .offset(x: 4, y: 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: AnnotationToolbarMetrics.toolRowHeight)
        .background(Theme.annotationBar.toolRow)
    }

    private var divider: some View {
        Rectangle().fill(Theme.annotationBar.hairline).frame(width: 0.5, height: AnnotationToolbarMetrics.toolRowHeight)
    }

    private func toolButton(
        _ symbol: String, label: String, identifier: String, isSelected: Bool,
        angle: Angle = .zero, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .rotationEffect(angle)
                .foregroundStyle(Theme.annotationBar.accent)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .background(isSelected ? Theme.annotationBar.selection : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct ClearLayerButton: View {
    let annotations: AnnotationModel
    var body: some View {
        let page = annotations.editingPage
        let selected = annotations.activeLayerID
        let multiple = annotations.hasMultipleClearLayers
        Menu {
            if multiple {
                Button("Clear Active Layer", systemImage: "xmark.square", role: .destructive) {
                    guard annotations.isEditing, annotations.editingPage == page,
                          annotations.activeLayerID == selected else { return }
                    annotations.clearActiveLayer()
                }
            }
            Button(multiple ? "Clear All Layers" : "Clear",
                   systemImage: multiple ? "xmark.bin" : "xmark.square", role: .destructive) {
                guard annotations.isEditing, annotations.editingPage == page,
                      annotations.hasMultipleClearLayers == multiple else { return }
                annotations.clearAllLayers()
            }
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.annotationBar.accent)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(Theme.status.destructive)
        .accessibilityLabel("Clear layer")
        .accessibilityIdentifier("annotation.clear")
        .menuOrder(.fixed)
    }
}

private extension View {
    func annotationToolSelection(_ isSelected: Bool) -> some View {
        self
            .background(isSelected ? Theme.annotationBar.selection : .clear)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.annotationBar.presetMenuIndicator)
                        .padding(.bottom, 2)
                }
            }
            .contentShape(Rectangle())
    }
}

private struct ToolOptionsButton<Options: View>: View {
    let annotations: AnnotationModel
    let tool: AnnotationTool
    let symbol: String
    let label: String
    let identifier: String
    @ViewBuilder let options: () -> Options
    @State private var showingOptions = false

    var body: some View {
        let selected = annotations.tool == tool
        let icon = Image(systemName: symbol)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(Theme.annotationBar.accent)
            .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
            .annotationToolSelection(selected)

        Group {
            if selected && tool == .lasso {
                Menu { options() } label: { icon }
                    .tint(.primary)
                    .menuOrder(.fixed)
                    .menuIndicator(.hidden)
            } else {
                Button {
                    if selected { showingOptions = true } else { annotations.tool = tool }
                } label: { icon }
                .popover(isPresented: $showingOptions) { options() }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct EraserSizePopover: View {
    let annotations: AnnotationModel

    private var range: ClosedRange<CGFloat> { 2...60 }

    var body: some View {
        HStack(spacing: 14) {
            Slider(value: Bindable(annotations).eraserWidth, in: range)
                .tint(Theme.annotationBar.accent)
                .accessibilityIdentifier("annotation.eraser.size")
            Circle()
                .fill(Theme.annotationBar.accent)
                .frame(width: 8 + annotations.eraserWidth * 0.45, height: 8 + annotations.eraserWidth * 0.45)
                .frame(width: 30, height: 30)
        }
        .padding(.horizontal, 18)
        .frame(width: 330, height: 64)
        .presentationCompactAdaptation(.popover)
    }
}

private struct PresetButton: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @Binding var editingID: UUID?
    @Environment(ShellModel.self) private var shell

    private var isSelected: Bool { annotations.tool == .preset(preset.id) }
    private var editing: Binding<Bool> {
        Binding(get: { editingID == preset.id }, set: { if !$0 && editingID == preset.id { editingID = nil } })
    }

    var body: some View {
        Button {
            if !isSelected { annotations.tool = .preset(preset.id) }
            else if preset.kind == .stamp || preset.kind == .arc {
                if shell.dockedWidth > 0 { shell.annotationPaletteID = preset.id }
                else { annotations.showsToolPanel.toggle() }
            }
            else { editingID = preset.id }
        } label: {
            PresetGlyph(preset: preset)
                .frame(width: AnnotationToolbarMetrics.presetWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .annotationToolSelection(isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.kind.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.preset.\(annotations.presets.firstIndex(of: preset) ?? 0)")
        .draggable(preset.id.uuidString) {
            PresetGlyph(preset: preset).padding(8).background(Theme.annotationBar.selection, in: Circle())
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            annotations.movePreset(dragged, onto: preset.id)
            return true
        }
        .popover(isPresented: editing) {
            BrushEditor(preset: preset, annotations: annotations)
        }
    }
}

struct PresetGlyph: View {
    let preset: AnnotationPreset
    var settingsTint: Color? = nil

    var body: some View {
        switch preset.kind {
        case .pen, .highlighter:
            let weight = preset.previewWidth
            let ink = preset.colour.color
            if weight >= 10 {
                Circle().fill(ink).frame(width: weight, height: weight)
            } else {
                let light = preset.colour.red > 0.9 && preset.colour.green > 0.9 && preset.colour.blue > 0.9
                Canvas { context, size in
                    var path = Path()
                    let inset = 2 + weight / 2
                    path.move(to: CGPoint(x: inset, y: inset))
                    path.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
                    if light && settingsTint == nil {
                        context.stroke(path, with: .color(Theme.annotationBar.lightInkHalo), style: StrokeStyle(lineWidth: weight + 1, lineCap: .round))
                    }
                    context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: weight, lineCap: .round))
                }
                .frame(width: 25, height: 25)
                .background {
                    if settingsTint != nil && !light {
                        Circle().fill(Color(white: 0.6)).frame(width: 30, height: 30)
                    }
                }
            }
        case .arc:
            ShapeGlyph(shape: preset.shape, tint: settingsTint ?? preset.shapeColour.color, lineWidth: 1.2)
                .frame(width: 34, height: 22)
        case .stamp:
            StampGlyph(stamp: StampLibrary.stamp(id: preset.stamp), colour: settingsTint ?? preset.colour.color)
                .frame(width: 34, height: 34)
        }
    }
}
