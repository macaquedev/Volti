import SwiftUI

enum AnnotationToolbarMetrics {
    static let titleRowHeight: CGFloat = 53
    static let toolRowHeight: CGFloat = 42
    static let height: CGFloat = titleRowHeight + toolRowHeight + 1
    static let presetWidth: CGFloat = 44.5
    static let toolWidth: CGFloat = 44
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
            Theme.annotationBar.background.ignoresSafeArea()
        }
        .annotationBarSurface()
        .offset(y: gripTranslation)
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
                .accessibilityIdentifier("annotation.title")
            HStack(spacing: 0) {
                grip
                barButton("xmark", label: "Cancel", identifier: "annotation.cancel") {
                    if !UserDefaults.standard.bool(forKey: AnnotationDiscardPrompt.preference),
                       annotations.needsDiscardConfirmation() {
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
            .frame(width: 46, height: AnnotationToolbarMetrics.titleRowHeight)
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
            LassoButton(annotations: annotations)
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
            toolButton("square.3.layers.3d", label: "Layers", identifier: "annotation.layers",
                       isSelected: annotations.showsLayers, angle: .degrees(90)) {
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

private struct LassoButton: View {
    let annotations: AnnotationModel
    @State private var choosing = false

    private var isSelected: Bool { annotations.tool == .lasso }

    var body: some View {
        Button {
            if isSelected { choosing = true } else { annotations.tool = .lasso }
        } label: {
            Image(systemName: annotations.lassoShape.symbol)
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
        .accessibilityLabel("Select")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("annotation.lasso")
        .popover(isPresented: $choosing) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Lasso")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                ForEach(LassoShape.allCases) { shape in
                    Button {
                        annotations.lassoShape = shape
                        choosing = false
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark").opacity(annotations.lassoShape == shape ? 1 : 0).frame(width: 18)
                            Image(systemName: shape.symbol).frame(width: 24)
                            Text(shape.title)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("annotation.lasso.\(shape.rawValue)")
                }
            }
            .frame(width: 200)
            .presentationCompactAdaptation(.popover)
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
        .draggable(preset.id.uuidString) {
            PresetGlyph(preset: preset).padding(8).background(Theme.annotationBar.selection, in: Circle())
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            annotations.movePreset(dragged, onto: preset.id)
            return true
        }
        .popover(isPresented: $editing) {
            if preset.kind == .arc {
                ShapesPopover(preset: preset, annotations: annotations)
            } else {
                PresetEditor(preset: preset, annotations: annotations)
            }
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
                let points = preset.shape.glyphOutline(in: size)
                if let first = points.first {
                    path.move(to: first)
                    points.dropFirst().forEach { path.addLine(to: $0) }
                }
                context.stroke(path, with: .color(preset.shapeColour.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 30, height: 20)
        case .stamp:
            StampGlyph(stamp: StampLibrary.stamp(id: preset.stamp), colour: preset.colour.color)
                .frame(width: 26, height: 26)
        }
    }
}

private struct ShapesPopover: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @State private var draft: AnnotationPreset
    @Environment(\.dismiss) private var dismiss

    init(preset: AnnotationPreset, annotations: AnnotationModel) {
        self.preset = preset
        self.annotations = annotations
        _draft = State(initialValue: preset)
    }

    private func colour(for shape: AnnotationShape) -> Binding<Color> {
        Binding(
            get: { draft.colour(for: shape).color },
            set: { draft.shapeColours[shape.rawValue] = RGBA(UIColor($0)) })
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Shapes").font(.headline)
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 36, height: 36) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Close")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AnnotationShape.allCases) { shape in
                        HStack(spacing: 12) {
                            Canvas { context, size in
                                var path = Path()
                                let points = shape.glyphOutline(in: size)
                                if let first = points.first {
                                    path.move(to: first)
                                    points.dropFirst().forEach { path.addLine(to: $0) }
                                }
                                context.stroke(path, with: .color(.primary), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                            }
                            .frame(width: 30, height: 24)
                            Image(systemName: "checkmark").opacity(draft.shape == shape ? 1 : 0)
                            Spacer()
                            ColorPicker("Colour", selection: colour(for: shape), supportsOpacity: false).labelsHidden()
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                        .onTapGesture { draft.shape = shape }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(shape.title)
                        .accessibilityAddTraits(draft.shape == shape ? .isSelected : [])
                        .accessibilityIdentifier("annotation.shape.\(shape.rawValue)")
                    }
                }
            }
            HStack {
                Slider(value: $draft.width, in: 0.5...30)
                Text("\(Int(draft.width.rounded()))")
                    .font(.caption2.weight(.bold))
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(.tint, lineWidth: 2))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 300, height: 480)
        .presentationCompactAdaptation(.popover)
        .onChange(of: draft) { _, updated in annotations.update(updated) }
    }
}

private struct PresetEditor: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @State private var draft: AnnotationPreset
    @State private var rememberedHue: Double
    @Environment(\.dismiss) private var dismiss

    init(preset: AnnotationPreset, annotations: AnnotationModel) {
        self.preset = preset
        self.annotations = annotations
        _draft = State(initialValue: preset)
        _rememberedHue = State(initialValue: preset.colour.hsb.hue)
    }

    private var colour: Binding<Color> {
        Binding(
            get: { draft.colour.color },
            set: {
                let alpha = draft.colour.alpha
                draft.colour = RGBA(UIColor($0))
                draft.colour.alpha = alpha
                if draft.colour.hsb.saturation > 0 && draft.colour.hsb.brightness > 0 { rememberedHue = draft.colour.hsb.hue }
            })
    }

    private func component(_ keyPath: WritableKeyPath<HSBA, Double>) -> Binding<Double> {
        Binding(
            get: { keyPath == \.hue ? (draft.colour.hsb.saturation > 0 && draft.colour.hsb.brightness > 0 ? draft.colour.hsb.hue : rememberedHue) : draft.colour.hsb[keyPath: keyPath] },
            set: { value in
                var hsb = draft.colour.hsb
                if keyPath == \.hue { hsb.hue = value; rememberedHue = value } else { hsb.hue = rememberedHue }
                hsb[keyPath: keyPath] = value
                let alpha = draft.colour.alpha
                draft.colour = RGBA(hsb: hsb)
                draft.colour.alpha = alpha
            })
    }

    private var transparency: Binding<Double> {
        Binding(get: { draft.colour.alpha }, set: { draft.colour.alpha = $0 })
    }

    private var widthRange: ClosedRange<Double> {
        switch draft.kind {
        case .stamp: 16...120
        case .highlighter: 6...50
        default: 0.5...30
        }
    }

    private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote.weight(.semibold))
            content()
        }
    }

    private var preview: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width * 0.12, y: size.height * 0.5))
            path.addCurve(
                to: CGPoint(x: size.width * 0.88, y: size.height * 0.5),
                control1: CGPoint(x: size.width * 0.35, y: size.height * 0.1),
                control2: CGPoint(x: size.width * 0.65, y: size.height * 0.9))
            context.stroke(path, with: .color(draft.colour.color), style: StrokeStyle(lineWidth: draft.width, lineCap: .round))
        }
        .frame(height: 70)
        .background(Checkerboard())
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Brush Style").font(.headline).frame(maxWidth: .infinity)
            preview
            labelled("Size") {
                HStack {
                    Slider(value: $draft.width, in: widthRange)
                    Text("\(Int(draft.width.rounded()))")
                        .font(.caption2.weight(.bold))
                        .frame(width: 30, height: 30)
                        .overlay(Circle().stroke(.tint, lineWidth: 2))
                }
            }
            Divider()
            ColorPicker("Colour", selection: colour, supportsOpacity: false).font(.footnote.weight(.semibold))
            Divider()
            labelled("Hue") { Slider(value: component(\.hue), in: 0...1) }
            labelled("Saturation") { Slider(value: component(\.saturation), in: 0...1) }
            labelled("Brightness") { Slider(value: component(\.brightness), in: 0...1) }
            labelled("Transparency") { Slider(value: transparency, in: 0.05...1) }
            Divider()
            Toggle("Overlay", isOn: $draft.overlay)
                .font(.footnote.weight(.semibold))
                .disabled(draft.colour.alpha >= 1)
            HStack(spacing: 14) {
                Spacer()
                Button(role: .destructive) {
                    annotations.remove(preset)
                    dismiss()
                } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                    .disabled(annotations.presets.count <= 1)
                    .accessibilityLabel("Delete Preset")
                Button {
                    annotations.duplicate(preset)
                    dismiss()
                } label: { Image(systemName: "plus.square.on.square").frame(width: 44, height: 44) }
                    .accessibilityLabel("Duplicate Preset")
                Spacer()
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
        }
        .padding(16)
        .frame(width: 300)
        .presentationCompactAdaptation(.popover)
        .onChange(of: draft) { _, updated in annotations.update(updated) }
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 8
            for row in 0..<Int(size.height / cell) + 1 {
                for column in 0..<Int(size.width / cell) + 1 where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(.gray.opacity(0.2)))
                }
            }
        }
        .background(.white)
    }
}
