import SwiftUI

enum AnnotationToolbarMetrics {
    static let titleRowHeight: CGFloat = 60
    static let toolRowHeight: CGFloat = 43
    static let height: CGFloat = titleRowHeight + toolRowHeight
    static let presetWidth: CGFloat = 44.5
    static let toolWidth: CGFloat = 44
}

extension Color {
    static let annotationBlue = Color(red: 0.11, green: 0.6, blue: 0.86)
    static let annotationBar = Color(white: 0.97)
    static let annotationToolRow = Color(white: 0.937)
    static let annotationSelection = Color(white: 0.83)
    static let annotationHairline = Color(white: 0.78)
}

struct AnnotationToolbar: View {
    let reader: ReaderModel
    let annotations: AnnotationModel
    @State private var gripTranslation: CGFloat = 0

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
            Color.annotationBar.ignoresSafeArea()
        }
        .environment(\.colorScheme, .light)
        .offset(y: gripTranslation)
    }

    private var hairline: some View {
        Rectangle().fill(Color.annotationHairline).frame(height: 0.5)
    }

    private var title: String {
        let layer = annotations.activeLayer?.name ?? "Layer 1"
        return "Page \(annotations.editingPage + 1) (\(layer))"
    }

    private var titleRow: some View {
        ZStack {
            Text(title)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.black)
                .lineLimit(1)
                .accessibilityIdentifier("annotation.title")
            HStack(spacing: 0) {
                grip
                barButton("xmark", label: "Cancel", identifier: "annotation.cancel") {
                    annotations.finishEditing(saving: false)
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
        .background(Color.annotationBar)
    }

    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(Color(white: 0.75))
            .frame(width: 54, height: AnnotationToolbarMetrics.titleRowHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { gripTranslation = $0.translation.height }
                    .onEnded { value in
                        let moved = value.translation.height
                        withAnimation(.easeInOut(duration: 0.25)) {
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
                .foregroundStyle(.black)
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
                            .foregroundStyle(Color.annotationBlue)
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
            toolButton("eraser", label: "Eraser", identifier: "annotation.eraser", isSelected: annotations.tool == .eraser) {
                annotations.tool = .eraser
            }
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
                withAnimation(.easeInOut(duration: 0.25)) { annotations.showsLayers.toggle() }
            }
        }
        .frame(height: AnnotationToolbarMetrics.toolRowHeight)
        .background(Color.annotationToolRow)
    }

    private var divider: some View {
        Rectangle().fill(Color.annotationHairline).frame(width: 0.5, height: AnnotationToolbarMetrics.toolRowHeight)
    }

    private func toolButton(
        _ symbol: String, label: String, identifier: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color.annotationBlue)
                .frame(width: AnnotationToolbarMetrics.toolWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .background(isSelected ? Color.annotationSelection : .clear)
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
                .foregroundStyle(Color.annotationBlue)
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

private struct PresetButton: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @State private var editing = false

    private var isSelected: Bool { annotations.tool == .preset(preset.id) }

    var body: some View {
        Button {
            if isSelected { editing = true } else { annotations.tool = .preset(preset.id) }
        } label: {
            PresetGlyph(preset: preset)
                .frame(width: AnnotationToolbarMetrics.presetWidth, height: AnnotationToolbarMetrics.toolRowHeight)
                .background(isSelected ? Color.annotationSelection : .clear)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color(white: 0.55))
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
                    context.stroke(path, with: .color(Color(white: 0.85)), style: StrokeStyle(lineWidth: width + 1, lineCap: .round))
                }
                context.stroke(path, with: .color(preset.colour.color.opacity(1)), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            .frame(width: 26, height: 26)
        case .highlighter:
            Circle().fill(preset.colour.color).frame(width: 13, height: 13)
        case .arc:
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height * 0.85))
                path.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.85), control: CGPoint(x: size.width / 2, y: -size.height * 0.3))
                context.stroke(path, with: .color(preset.colour.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            .frame(width: 30, height: 16)
        case .stamp:
            StampGlyph(stamp: preset.stamp, colour: preset.colour.color)
                .frame(width: 26, height: 26)
        }
    }
}

struct StampGlyph: View {
    let stamp: StampKind
    let colour: Color

    var body: some View {
        if stamp == .halfNote {
            HalfNoteShape()
                .stroke(colour, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: 15, height: 24)
        } else if let glyph = stamp.glyph {
            Text(glyph).font(.system(size: 22)).foregroundStyle(colour)
        } else if let symbol = stamp.symbolName {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(colour)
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
                    Section("Stamp") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                            ForEach(StampKind.allCases) { stamp in
                                Button { draft.stamp = stamp } label: {
                                    StampGlyph(stamp: stamp, colour: .primary)
                                        .frame(width: 40, height: 40)
                                        .background(draft.stamp == stamp ? Color.annotationSelection : .clear, in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(stamp.title)
                            }
                        }
                    }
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
        .frame(minWidth: 340, minHeight: 440)
        .onChange(of: draft) { _, updated in annotations.update(updated) }
    }
}
