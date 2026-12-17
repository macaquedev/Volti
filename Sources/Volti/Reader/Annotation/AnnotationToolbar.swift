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
    @AppStorage(SettingsReset.drawingPresetsKey) private var storedPresets: Data?
    @State private var showsPresets = false
    @State private var toolbarWidth: CGFloat = 1024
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolbarWidth = $0 }
        .offset(y: gripTranslation)
        .opacity(reader.pencilActivity.exit == .never ? 1 : 0)
        .disabled(annotations.showsDiscardPrompt)
        .allowsHitTesting(reader.pencilActivity.exit == .never)
        .accessibilityHidden(reader.pencilActivity.exit != .never)
        .onChange(of: storedPresets, initial: true) { _, _ in
            annotations.refreshPresets()
            if let id = annotations.brushEditorID, !annotations.presets.contains(where: { $0.id == id }) {
                annotations.brushEditorID = nil
            }
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { reader.pencilActivity = PencilActivity() }
        }
        .task(id: annotations.pencilProtection.monitorsIdle ? reader.pencilActivity : nil) {
            [scheduled = reader.pencilActivity] in
            guard !Task.isCancelled, reader.pencilActivity == scheduled, annotations.isEditing,
                  reader.annotations === annotations, annotations.pencilProtection.monitorsIdle else { return }
            if annotations.pencilProtection == .pending { annotations.pencilProtection.settle(scheduled) }
            guard scheduled.isIdle else { return }
            do { try await Task.sleep(for: PencilProtection.idleDelay) } catch { return }
            guard !Task.isCancelled, tabs.active === reader, reader.annotations === annotations,
                  annotations.isEditing else { return }
            annotations.pencilProtection.releaseIfIdle(reader.pencilActivity, scheduled: scheduled)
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
                if annotations.pencilProtection.showsHand {
                    barButton(annotations.pencilOnly ? "hand.raised" : "hand.raised.fill",
                              label: annotations.pencilOnly ? "Allow Finger Drawing" : "Only Draw with Pencil",
                              identifier: "annotation.fingers") { annotations.pencilProtection.toggleHand() }
                        .disabled(reader.pencilActivity.touching)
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
                            PresetButton(preset: preset, annotations: annotations, toolbarWidth: toolbarWidth)
                        }
                        Button {
                            let id = annotations.addPreset()
                            // Wait for the new popover anchor to join the toolbar.
                            DispatchQueue.main.async {
                                if annotations.isEditing { annotations.brushEditorID = id }
                            }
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
                .onChange(of: annotations.brushEditorID) { _, id in if let id { proxy.scrollTo(id) } }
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
                       isSelected: annotations.showsLayers, angle: .degrees(120), layerChoices: true) {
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
        angle: Angle = .zero, layerChoices: Bool = false, action: @escaping () -> Void
    ) -> some View {
        QuickChoiceButton(offersChoices: layerChoices, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .rotationEffect(angle)
                .foregroundStyle(Theme.annotationBar.accent)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .background(isSelected ? Theme.annotationBar.selection : .clear)
                .contentShape(Rectangle())
        } choices: {
            LayerChoices(annotations: annotations, page: annotations.editingPage)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// Native primary actions preserve ordinary taps and leave drag recognition to the system.
private struct QuickChoiceButton<Icon: View, Choices: View>: View {
    let offersChoices: Bool
    let action: () -> Void
    var sizeMenu: (() -> UIMenu)? = nil
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let choices: () -> Choices
    @AppStorage(SettingsKeys.popUpMenus) private var enabled = true

    var body: some View {
        if enabled, offersChoices, let sizeMenu {
            icon()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .overlay {
                    StrokeMenuButton(action: action, menu: sizeMenu)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
        } else if offersChoices && enabled {
            Menu { choices() } label: { icon() } primaryAction: { action() }
                .menuOrder(.fixed)
                .menuIndicator(.hidden)
                .tint(.primary)
        } else {
            Button(action: action, label: icon)
        }
    }
}

/// SwiftUI ControlGroup wraps after three items. Use UIKit's compact palette for this row.
private struct StrokeMenuButton: UIViewRepresentable {
    let action: () -> Void
    let menu: () -> UIMenu

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = false
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.isEnabled = context.environment.isEnabled
        // A stable identifier replaces the earlier action as selection and presets change.
        button.addAction(UIAction(identifier: .init("annotation.stroke.tap")) { _ in action() },
                         for: .primaryActionTriggered)
        button.menu = menu()
    }
}

private struct LayerChoices: View {
    let annotations: AnnotationModel
    let page: Int

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { annotations.isEditingPDFLayer }, set: { _ in
                guard annotations.isEditing, annotations.editingPage == page else { return }
                annotations.selectPDFLayer()
            })) {
                Label("PDF", systemImage: "doc")
            }
            .menuActionDismissBehavior(.enabled)
        }
        rows(annotations.scoreLayers)
        rows(annotations.pageLayers(page))
    }

    @ViewBuilder private func rows(_ layers: [AnnotationLayer]) -> some View {
        if !layers.isEmpty {
            Section {
                ForEach(layers) { layer in
                    Toggle(isOn: Binding(get: { annotations.activeLayerID == layer.id }, set: { _ in
                        guard annotations.isEditing, annotations.editingPage == page,
                              annotations.layers.contains(layer) else { return }
                        annotations.select(layer)
                    })) {
                        Label(layer.name, systemImage: "scribble")
                    }
                    .menuActionDismissBehavior(.enabled)
                }
            }
        }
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
                QuickChoiceButton(offersChoices: tool == .eraser, action: {
                    if selected { showingOptions = true } else { annotations.tool = tool }
                }, sizeMenu: eraserMenu) { icon } choices: { EmptyView() }
                .popover(isPresented: $showingOptions) { options() }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func eraserMenu() -> UIMenu {
        StrokeSizes.eraser.menu { size in
            guard annotations.isEditing else { return }
            annotations.eraserWidth = CGFloat(size)
        }
    }
}

private struct EraserSizePopover: View {
    let annotations: AnnotationModel

    private let range: ClosedRange<CGFloat> = 4...44

    var body: some View {
        // Older versions allowed 60 pt. Opening the slider should not rewrite the stored value.
        let size = Binding(get: { min(range.upperBound, max(range.lowerBound, annotations.eraserWidth)) },
                           set: { annotations.eraserWidth = $0 })
        HStack(spacing: 10) {
            Slider(value: size, in: range)
                .tint(Theme.annotationBar.accent)
                .accessibilityIdentifier("annotation.eraser.size")
            Circle()
                .fill(Theme.annotationBar.accent)
                .frame(width: size.wrappedValue, height: size.wrappedValue)
                .frame(width: range.upperBound, height: range.upperBound)
        }
        .padding(.leading, 27)
        .padding(.trailing, 7)
        .frame(width: 320, height: 64)
        .offset(y: -1.5)
        .presentationCompactAdaptation(.popover)
    }
}

private enum StrokeSizes {
    case shape(AnnotationShape), eraser

    @MainActor
    func menu(_ choose: @escaping (Int) -> Void) -> UIMenu {
        let (sizes, unit) = switch self {
        case .shape: ([10, 21, 31, 47, 73], "%")
        case .eraser: ([9, 16, 24, 34], " pt")
        }
        let actions = sizes.map { size in
            UIAction(title: "\(size)\(unit)", image: sample(size)) { _ in choose(size) }
        }
        return UIMenu(title: "Size", options: .displayAsPalette, children: actions)
    }

    // Menus require image labels. Keep the artwork monochrome so UIKit can tint it.
    @MainActor
    private func sample(_ size: Int) -> UIImage {
        let bounds = CGSize(width: 32, height: 24)
        return UIGraphicsImageRenderer(size: bounds).image { renderer in
            let context = renderer.cgContext
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch self {
            case .shape(let shape):
                for stroke in shape.glyphStrokes(in: bounds, lineWidth: AnnotationShape.width(Double(size))) {
                    context.setLineWidth(stroke.diameter)
                    context.addLines(between: stroke.points)
                    context.strokePath()
                }
            case .eraser:
                let diameter = CGFloat(size) * 0.6
                let offset = max(0.1, (20 - diameter) * 0.35)
                context.setLineWidth(diameter)
                context.move(to: CGPoint(x: 16 - offset, y: 12 - offset))
                context.addLine(to: CGPoint(x: 16 + offset, y: 12 + offset))
                context.strokePath()
            }
        }.withRenderingMode(.alwaysTemplate)
    }
}

extension AnnotationModel {
    /// Repeating a number key opens Stamps only. Tapping the selected tool
    /// can also edit a brush or display the Shapes palette.
    func selectPreset(_ preset: AnnotationPreset, in shell: ShellModel, fromKeyboard: Bool) {
        if tool != .preset(preset.id) {
            tool = .preset(preset.id)
        } else if preset.kind == .stamp || (preset.kind == .arc && !fromKeyboard) {
            if shell.dockedWidth > 0 { shell.annotationPaletteID = preset.id }
            else { showsToolPanel.toggle() }
        } else if !fromKeyboard {
            brushEditorID = preset.id
        }
    }
}

private struct PresetButton: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    let toolbarWidth: CGFloat
    @Environment(ShellModel.self) private var shell

    private var isSelected: Bool { annotations.tool == .preset(preset.id) }
    private var editing: Binding<Bool> {
        Binding(get: { annotations.brushEditorID == preset.id }, set: { presented in
            if !presented, annotations.brushEditorID == preset.id { annotations.brushEditorID = nil }
        })
    }

    private func chooseSize(_ value: Int) {
        // A held preset can be inactive. Never retarget the change to the active tool.
        guard annotations.isEditing, annotations.presets.contains(preset) else { return }
        var edited = preset
        switch preset.kind {
        case .stamp: edited.stampSize = Double(value)
        case .arc: edited.width = AnnotationShape.width(Double(value))
        default: return
        }
        if edited != preset { annotations.update(edited) }
    }

    private var shapeMenu: (() -> UIMenu)? {
        guard preset.kind == .arc else { return nil }
        return { StrokeSizes.shape(preset.shape).menu(chooseSize) }
    }

    private var offersSizes: Bool { preset.kind == .stamp || preset.kind == .arc }

    private func select() {
        annotations.selectPreset(preset, in: shell, fromKeyboard: false)
    }

    private var presetButton: some View {
        QuickChoiceButton(offersChoices: offersSizes, action: select, sizeMenu: shapeMenu) {
            PresetGlyph(preset: preset)
                .scaleEffect(preset.kind == .stamp ? toolbarWidth / 1024 * preset.stampWidth / 34 : 1)
                .frame(width: AnnotationToolbarMetrics.presetWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .clipped()
                .annotationToolSelection(isSelected)
        } choices: {
            if preset.kind == .stamp {
                Section("Size") {
                    Button("Extra small") { chooseSize(20) }
                    Button("Small") { chooseSize(40) }
                    Button("Medium") { chooseSize(60) }
                    Button("Large") { chooseSize(80) }
                    Button("Extra large") { chooseSize(100) }
                }
            }
        }
    }

    var body: some View {
        presetButton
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
            ShapeGlyph(shape: preset.shape, tint: settingsTint ?? preset.shapeColour.color,
                       lineWidth: 1.2, filled: preset.fillsShape)
                .frame(width: 34, height: 22)
        case .stamp:
            StampGlyph(stamp: StampLibrary.stamp(id: preset.stamp),
                       tint: settingsTint == nil ? preset.stampTint?.color : nil,
                       fallback: settingsTint ?? .primary)
                .frame(width: 34, height: 34)
        }
    }
}
