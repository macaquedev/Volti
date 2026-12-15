import SwiftUI

enum AnnotationToolbarMetrics {
    static let titleRowHeight: CGFloat = 60
    static let toolRowHeight: CGFloat = 43
    static let height: CGFloat = titleRowHeight + toolRowHeight
    static let presetWidth: CGFloat = 44.5
    static let toolWidth: CGFloat = 44
}

struct AnnotationToolbar: View {
    let reader: ReaderModel
    let annotations: AnnotationModel
    @State private var gripTranslation: CGFloat = 0
    @State private var confirmingCancel = false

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
        .alert("Are you sure?", isPresented: $confirmingCancel) {
            Button("Keep Working", role: .cancel) {}
            Button("Do Not Save", role: .destructive) { annotations.finishEditing(saving: false) }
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
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.annotationBar.icon)
                .lineLimit(1)
                .accessibilityIdentifier("annotation.title")
            HStack(spacing: 0) {
                grip
                barButton("xmark", label: "Cancel", identifier: "annotation.cancel") {
                    if annotations.hasSessionEdits { confirmingCancel = true } else { annotations.finishEditing(saving: false) }
                }
                Spacer()
                barButton("chevron.left", label: "Previous page", identifier: "annotation.previous") { reader.turn(.previous) }
                barButton("chevron.right", label: "Next page", identifier: "annotation.next") { reader.turn(.next) }
                barButton("checkmark", label: "Done", identifier: "annotation.done") {
                    annotations.finishEditing(saving: true)
                }
                grip
            }
        }
        .frame(height: AnnotationToolbarMetrics.titleRowHeight)
        .background(Theme.annotationBar.background)
    }

    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(Theme.annotationBar.grip)
            .frame(width: 54, height: AnnotationToolbarMetrics.titleRowHeight)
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
                .frame(width: 57, height: AnnotationToolbarMetrics.titleRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var toolRow: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(annotations.presets) { preset in
                        PresetButton(preset: preset, annotations: annotations)
                    }
                    Button { annotations.addPreset() } label: {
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
            Spacer(minLength: 0)
            divider
            toolButton("ruler", label: "Ruler", identifier: "annotation.ruler", isSelected: annotations.isRulerActive) {
                annotations.isRulerActive.toggle()
            }
            toolButton("circle.dashed", label: "Select", identifier: "annotation.lasso", isSelected: annotations.tool == .lasso) {
                annotations.tool = .lasso
            }
            toolButton("character.cursor.ibeam", label: "Text", identifier: "annotation.text", isSelected: annotations.tool == .text) {
                annotations.tool = .text
            }
            EraserButton(annotations: annotations)
            ClearLayerButton(annotations: annotations)
            divider
            toolButton("arrow.uturn.backward", label: "Undo", identifier: "annotation.undo", isSelected: false) {
                annotations.undoManager?.undo()
            }
            .disabled(!annotations.canUndo)
            .frame(width: 53)
            toolButton("arrow.uturn.forward", label: "Redo", identifier: "annotation.redo", isSelected: false) {
                annotations.undoManager?.redo()
            }
            .disabled(!annotations.canRedo)
            .frame(width: 53)
            divider
            toolButton("square.3.layers.3d", label: "Layers", identifier: "annotation.layers", isSelected: annotations.showsLayers) {
                withAnimation(Motion.layersPanel) { annotations.showsLayers.toggle() }
            }
        }
        .frame(height: AnnotationToolbarMetrics.toolRowHeight)
        .background(Theme.annotationBar.toolRow)
    }

    private var divider: some View {
        Rectangle().fill(Theme.annotationBar.hairline).frame(width: 0.5, height: AnnotationToolbarMetrics.toolRowHeight)
    }

    private func toolButton(
        _ symbol: String, label: String, identifier: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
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
    @State private var confirming = false

    var body: some View {
        Button { confirming = true } label: {
            Image(systemName: "trash")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.annotationBar.accent)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear layer")
        .accessibilityIdentifier("annotation.clear")
        .confirmationDialog("Clear this layer on this page?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { annotations.clearActiveLayer() }
        }
    }
}

private struct EraserButton: View {
    let annotations: AnnotationModel
    @State private var editing = false

    private var isSelected: Bool { annotations.tool == .eraser }

    var body: some View {
        Button {
            if isSelected { editing = true } else { annotations.tool = .eraser }
        } label: {
            Image(systemName: "eraser")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.annotationBar.accent)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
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
        .buttonStyle(.plain)
        .accessibilityLabel("Eraser")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.eraser")
        .popover(isPresented: $editing) {
            EraserSizePopover(annotations: annotations)
        }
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
    @State private var editing = false

    private var isSelected: Bool { annotations.tool == .preset(preset.id) }

    var body: some View {
        Button {
            if !isSelected { annotations.tool = .preset(preset.id) }
            else if preset.kind == .stamp { annotations.showsStampPanel.toggle() }
            else { editing = true }
        } label: {
            PresetGlyph(preset: preset)
                .frame(width: AnnotationToolbarMetrics.presetWidth, height: AnnotationToolbarMetrics.toolRowHeight)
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
        .buttonStyle(.plain)
        .accessibilityLabel(preset.kind.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.preset.\(annotations.presets.firstIndex(of: preset) ?? 0)")
        .popover(isPresented: $editing) {
            PresetEditor(preset: preset, annotations: annotations)
        }
    }
}

struct PresetGlyph: View {
    let preset: AnnotationPreset

    var body: some View {
        switch preset.kind {
        case .pen:
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.18))
                path.addLine(to: CGPoint(x: size.width * 0.82, y: size.height * 0.82))
                let width = min(7, max(1.2, preset.width * 0.75))
                if preset.colour.red > 0.9 && preset.colour.green > 0.9 && preset.colour.blue > 0.9 {
                    context.stroke(path, with: .color(Theme.annotationBar.lightInkHalo), style: StrokeStyle(lineWidth: width + 1, lineCap: .round))
                }
                context.stroke(path, with: .color(preset.colour.color.opacity(1)), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            .frame(width: 26, height: 26)
        case .highlighter:
            Circle().fill(preset.colour.color.opacity(1)).frame(width: 13, height: 13)
        case .arc:
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height * 0.85))
                path.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.85), control: CGPoint(x: size.width / 2, y: -size.height * 0.3))
                context.stroke(path, with: .color(preset.colour.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            .frame(width: 30, height: 16)
        case .stamp:
            StampGlyph(stamp: StampLibrary.stamp(id: preset.stamp), colour: preset.colour.color)
                .frame(width: 26, height: 26)
        }
    }
}

private struct PresetEditor: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @State private var draft: AnnotationPreset
    @Environment(\.dismiss) private var dismiss

    init(preset: AnnotationPreset, annotations: AnnotationModel) {
        self.preset = preset
        self.annotations = annotations
        _draft = State(initialValue: preset)
    }

    private var colour: Binding<Color> {
        Binding(
            get: { draft.colour.color },
            set: { draft.colour = RGBA(UIColor($0)) })
    }

    private var widthRange: ClosedRange<Double> {
        switch draft.kind {
        case .stamp: 16...120
        case .highlighter: 6...50
        default: 0.5...30
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(AnnotationPreset.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    ColorPicker("Colour", selection: colour, supportsOpacity: true)
                    VStack(alignment: .leading) {
                        Text(draft.kind == .stamp ? "Size" : "Width")
                        Slider(value: $draft.width, in: widthRange)
                    }
                }
                if draft.kind == .stamp {
                    Section { StampPicker(selection: $draft.stamp) }
                }
                Section {
                    Button("Delete Preset", role: .destructive) {
                        annotations.remove(preset)
                        dismiss()
                    }
                    .disabled(annotations.presets.count <= 1)
                }
            }
            .navigationTitle("Preset")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(minWidth: 340, minHeight: draft.kind == .stamp ? 800 : 440)
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .onChange(of: draft) { _, updated in annotations.update(updated) }
    }
}
