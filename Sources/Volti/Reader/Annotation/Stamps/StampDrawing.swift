import Foundation

struct StampBrush {
    static let range = 1.0...102.0
    var isErasing = false
    var showsPreview = true
    private var pen = 51.0
    private var eraser = 38.0

    private static let penKey = "annotation.stampDraw.pen"
    private static let eraserKey = "annotation.stampDraw.eraser"
    private static let previewKey = "annotation.stampDraw.preview"

    init(defaults: UserDefaults? = nil) {
        guard let defaults else { return }
        let penSize = defaults.double(forKey: Self.penKey)
        let eraserSize = defaults.double(forKey: Self.eraserKey)
        if Self.range.contains(penSize) { pen = penSize }
        if Self.range.contains(eraserSize) { eraser = eraserSize }
        if let preview = defaults.object(forKey: Self.previewKey) as? Bool { showsPreview = preview }
    }

    // Add and Edit share preferences even if the artwork is discarded. Only
    // write changed fields so another window's settings aren't overwritten.
    func saveChanges(since old: StampBrush, in defaults: UserDefaults) {
        if pen != old.pen { defaults.set(pen, forKey: Self.penKey) }
        if eraser != old.eraser { defaults.set(eraser, forKey: Self.eraserKey) }
        if showsPreview != old.showsPreview { defaults.set(showsPreview, forKey: Self.previewKey) }
    }

    var diameter: Double {
        get { isErasing ? eraser : pen }
        set {
            guard newValue.isFinite else { return }
            let value = min(Self.range.upperBound, max(Self.range.lowerBound, newValue))
            if isErasing { eraser = value } else { pen = value }
        }
    }

    /// RasterImage contexts store premultiplied sRGB. Transparent pixels have no colour to pick.
    static func sample(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8)
        -> (red: Double, green: Double, blue: Double, alpha: Double)?
    {
        guard alpha > 0 else { return nil }
        func channel(_ byte: UInt8) -> Double { Double(min(byte, alpha)) / Double(alpha) }
        return (channel(red), channel(green), channel(blue), Double(alpha) / 255)
    }
}

#if canImport(UIKit)
import PencilKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
private final class StampDrawingModel: NSObject, PKCanvasViewDelegate {
    let canvas = BrushCanvas()
    var brush = StampBrush(defaults: .standard) {
        didSet {
            brush.saveChanges(since: oldValue, in: .standard)
            if brush.showsPreview != oldValue.showsPreview { updatePreview() }
            else { applyTool() }
        }
    }
    private static let colourKey = "annotation.stampDraw.colour"
    var colour: RGBA = UserDefaults.standard.data(forKey: StampDrawingModel.colourKey)
        .flatMap { try? JSONDecoder().decode(RGBA.self, from: $0) } ?? RGBA.black {
        didSet {
            if colour != oldValue, let data = try? JSONEncoder().encode(colour) {
                UserDefaults.standard.set(data, forKey: Self.colourKey)
            }
            applyTool()
        }
    }
    var sampling = false
    private(set) var preview: UIImage?
    private(set) var underlay: UIImage?
    private(set) var canUndo = false
    private(set) var canRedo = false

    let original: UIImage?

    init(original: UIImage?) {
        self.original = original
        super.init()
        underlay = original
        if brush.showsPreview { preview = original }
        canvas.localHistory = UndoManager()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.drawingPolicy = .anyInput
        canvas.delegate = self
        canvas.accessibilityIdentifier = "stampDraw.canvas"
        applyTool()
    }

    private func applyTool() {
        if brush.isErasing {
            canvas.tool = PKEraserTool(.bitmap, width: brush.diameter)
        } else {
            canvas.setBrush(color: colour.uiColor, diameter: brush.diameter, variable: false)
        }
    }

    var isEmpty: Bool { underlay == nil && canvas.drawing.strokes.isEmpty }

    // The source is immutable. Every raster edit creates a new image, and
    // Undo and Revert restore the original reference along with the strokes.
    var hasChanges: Bool { underlay !== original || !canvas.drawing.strokes.isEmpty }

    func revert() {
        guard let original, hasChanges else { return }
        replace(drawing: PKDrawing(), underlay: original)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        updatePreview()
        refreshHistory()
    }

    func refreshHistory() {
        canUndo = canvas.undoManager?.canUndo ?? false
        canRedo = canvas.undoManager?.canRedo ?? false
    }

    func replace(drawing: PKDrawing, underlay: UIImage?) {
        let previous = canvas.drawing, image = self.underlay
        self.underlay = underlay
        canvas.drawing = drawing
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.replace(drawing: previous, underlay: image) }
        }
        updatePreview()
        refreshHistory()
    }

    // Use the same square for editing and saving. Never trim or add a margin
    // to an existing stamp, even when only a small part of it is visible.
    let outputScale: CGFloat = 2

    /// Remove the same shape from the image and native ink in a single undo step.
    func erase(_ outline: CGPath) {
        guard let underlay, let image = artwork(scale: outputScale, includeInk: false)?.cgImage else { return }
        var scale = CGAffineTransform(scaleX: outputScale, y: outputScale)
        guard let path = outline.copy(using: &scale),
              let rect = RasterImage.pixelRect(path.boundingBoxOfPath, in: image),
              let patch = RasterImage.patch(of: image, in: rect, clip: path) else { return }
        let clipped = LassoInk.partition(canvas.drawing.strokes, in: outline)
        var edited: UIImage? = underlay
        if !RasterImage.isTransparent(patch) {
            guard let result = RasterImage.edited(image, { context in
                context.setBlendMode(.clear)
                context.addPath(path)
                context.fillPath()
            }) else { return }
            edited = RasterImage.isTransparent(result) ? nil : UIImage(cgImage: result, scale: outputScale, orientation: .up)
        } else if clipped.inside.isEmpty {
            return
        }
        replace(drawing: PKDrawing(strokes: clipped.outside), underlay: edited)
    }

    /// Keep the checkerboard out of the saved PNG, preview tiles, and colour samples.
    func artwork(scale: CGFloat, includeInk: Bool = true) -> UIImage? {
        let bounds = canvas.bounds
        guard !bounds.isEmpty, !isEmpty else { return nil }
        if !includeInk, let underlay, underlay.size == bounds.size, underlay.scale == scale,
           underlay.imageOrientation == .up, underlay.cgImage != nil { return underlay }
        var ink: UIImage?
        if includeInk {
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                ink = canvas.drawing.image(from: bounds, scale: scale)
            }
        }
        guard let underlay else { return ink }
        let size = bounds.size.fittingPage(aspect: underlay.size.width / max(1, underlay.size.height))
        let rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            underlay.draw(in: rect)
            ink?.draw(in: bounds)
        }
    }

    private func updatePreview() {
        // The largest tile is only 48 pt. Avoid redrawing at full quality on every stroke.
        preview = brush.showsPreview ? artwork(scale: 0.25) : nil
    }

    func sample(at point: CGPoint) {
        guard let image = artwork(scale: 1)?.cgImage,
              let pixel = image.cropping(to: CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1)),
              let context = RasterImage.context(width: 1, height: 1),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        context.drawUpright(pixel, in: RasterImage.bounds(of: pixel))
        guard let value = StampBrush.sample(bytes[0], bytes[1], bytes[2], bytes[3]) else { return }
        colour = RGBA(red: value.red, green: value.green, blue: value.blue, alpha: value.alpha)
        brush.isErasing = false
        sampling = false
    }
}

private struct StampCanvas: UIViewRepresentable {
    let model: StampDrawingModel
    func makeUIView(context: Context) -> Surface { Surface(model: model) }

    func updateUIView(_ view: Surface, context: Context) {
        view.image.image = model.underlay
        let eraseBoth = model.original != nil && model.underlay != nil && model.brush.isErasing
        model.canvas.isUserInteractionEnabled = !eraseBoth
        view.eraser.isEnabled = eraseBoth
    }

    /// Mask both layers during the drag. The checkerboard stays outside this view.
    final class Surface: UIView {
        let image = UIImageView()
        let eraser = StrokeTracker()
        private let maskLayer = ImageMaskLayer()
        private var path: CGMutablePath?

        init(model: StampDrawingModel) {
            super.init(frame: .zero)
            image.contentMode = .scaleAspectFit
            for child in [image, model.canvas] as [UIView] {
                child.frame = bounds
                child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(child)
            }
            addGestureRecognizer(eraser)
            eraser.onBegan = { [weak self, weak model] point in
                guard let self, let model, bounds.contains(point) else { return }
                let stroke = CGMutablePath()
                stroke.move(to: point)
                stroke.addLine(to: point)
                path = stroke
                maskLayer.frame = bounds
                maskLayer.contentsScale = traitCollection.displayScale
                maskLayer.lineWidth = model.brush.diameter
                maskLayer.stroke = stroke
                layer.mask = maskLayer
                maskLayer.setNeedsDisplay()
            }
            eraser.onMoved = { [weak self] points in
                guard let self, let path else { return }
                for point in points { path.addLine(to: point) }
                maskLayer.setNeedsDisplay()
            }
            eraser.onCancelled = { [weak self] in self?.resetMask() }
            eraser.onEnded = { [weak self, weak model] in
                guard let self, let path else { return }
                let diameter = maskLayer.lineWidth
                let outline = path.boundingBoxOfPath.size == .zero
                    ? CGPath(ellipseIn: CGRect(origin: path.currentPoint, size: .zero)
                        .insetBy(dx: -diameter / 2, dy: -diameter / 2), transform: nil)
                    : path.copy(strokingWithWidth: diameter, lineCap: .round, lineJoin: .round, miterLimit: 1)
                model?.erase(outline)
                image.image = model?.underlay
                resetMask()
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        private func resetMask() {
            layer.mask = nil
            maskLayer.stroke = nil
            path = nil
        }
    }
}

extension Stamp {
    /// Existing raster stamps keep their transparent margins and original resolution.
    /// Use the same paths as the score and PDF exporter for stock artwork.
    @MainActor var editableArtwork: UIImage? {
        if case .image(let url) = artwork { return UIImage(contentsOfFile: url.path) }
        let side: CGFloat = 520
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            AnnotationRenderer.drawStamp(self, centre: CGPoint(x: side / 2, y: side / 2),
                                         box: side, colour: .black, tinted: false)
        }
    }
}

struct StampDrawingSheet: View {
    let onSave: (Data) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var model: StampDrawingModel
    @State private var confirmingDiscard = false
    @State private var saveFailed = false

    private let size = CGSize(width: 880, height: 690)

    init(original: UIImage? = nil, onSave: @escaping (Data) -> Bool) {
        _model = State(initialValue: StampDrawingModel(original: original))
        self.onSave = onSave
    }

    var body: some View {
        CenteredCard(width: size.width, height: size.height) {
            GeometryReader { proxy in
                let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
                VStack(spacing: 12) {
                    header
                    HStack(spacing: 14) {
                        drawing
                        settings
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .ignoresSafeArea()
        .background(Theme.panel.scrim.ignoresSafeArea())
        .tint(Theme.panel.accent)
        .alert("Couldn’t Save Stamp", isPresented: $saveFailed) { Button("OK") {} }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidCloseUndoGroup, object: model.canvas.undoManager)) { _ in model.refreshHistory() }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange, object: model.canvas.undoManager)) { _ in model.refreshHistory() }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange, object: model.canvas.undoManager)) { _ in model.refreshHistory() }
    }

    private var header: some View {
        ZStack {
            if model.sampling {
                Text("Tap any part of the image below to set the brush colour")
                    .font(.system(size: 17, weight: .medium))
            }
            HStack(spacing: 12) {
                CircleIconButton(symbol: "xmark", label: "Cancel", fill: Theme.panel.segmentSelection) {
                    if model.sampling { model.sampling = false }
                    else if !model.hasChanges { dismiss() }
                    else { confirmingDiscard = true }
                }
                .accessibilityIdentifier("stampDraw.cancel")
                .background {
                    PanelPrompt(isPresented: $confirmingDiscard, title: "Are you sure?", action: "Do Not Save",
                                destructive: true, style: .actionSheet) { _ in dismiss() }
                }
                Spacer()
                if !model.sampling {
                    HStack(spacing: 0) {
                        Button { model.canvas.undoManager?.undo() } label: {
                            Image(systemName: "arrow.uturn.backward").frame(width: 52, height: 44)
                        }
                        .accessibilityLabel("Undo")
                        .accessibilityIdentifier("stampDraw.undo")
                        .opacity(model.canUndo ? 1 : 0.4)
                        .disabled(!model.canUndo)
                        Button { model.canvas.undoManager?.redo() } label: {
                            Image(systemName: "arrow.uturn.forward").frame(width: 52, height: 44)
                        }
                        .accessibilityLabel("Redo")
                        .accessibilityIdentifier("stampDraw.redo")
                        .opacity(model.canRedo ? 1 : 0.4)
                        .disabled(!model.canRedo)
                    }
                    .buttonStyle(.borderless)
                    .tint(Theme.panel.primaryText)
                    .font(.system(size: 21, weight: .medium))
                    .background(Theme.panel.segmentSelection, in: Capsule())
                    FilledCheckButton(label: "Done") {
                        if model.hasChanges, !model.isEmpty {
                            guard let image = model.artwork(scale: model.outputScale),
                                  let data = image.pngData(), onSave(data) else {
                                saveFailed = true
                                return
                            }
                        }
                        dismiss()
                    }
                    .accessibilityIdentifier("stampDraw.done")
                }
            }
            .padding(.horizontal, 10)
        }
        .foregroundStyle(Theme.panel.primaryText)
        .frame(height: 64)
    }

    private var drawing: some View {
        VStack(alignment: .trailing, spacing: 12) {
            ZStack {
                background
                StampCanvas(model: model)
                    .allowsHitTesting(!model.sampling)
                if model.sampling {
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in model.sample(at: point) }
                }
            }
            .frame(width: 520, height: 520)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .externalDragDrop {
                $0.onDrop(of: [.image], isTargeted: nil) { providers in
                    guard !model.sampling, let item = providers.first else { return false }
                    item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        guard let data else { return }
                        Task { @MainActor in
                            guard let image = UIImage(data: data) else { return }
                            model.replace(drawing: model.canvas.drawing, underlay: image)
                        }
                    }
                    return true
                }
            }
            if model.brush.showsPreview {
                HStack(alignment: .top, spacing: 10) {
                    ForEach([24, 32, 48], id: \.self) { side in
                        background.overlay {
                            if let preview = model.preview { Image(uiImage: preview).resizable() }
                        }
                        .frame(width: CGFloat(side), height: CGFloat(side))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            }
        }
    }

    private var background: some View {
        Checkerboard(cell: 8, tint: Color(white: 0.85))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Picker("Tool", selection: $model.brush.isErasing) {
                    Image(systemName: "scribble").accessibilityLabel("Pen").tag(false)
                    Image(systemName: "eraser").accessibilityLabel("Eraser").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 112)
                .accessibilityIdentifier("stampDraw.tool")
                Spacer()
                InkColourWell(colour: $model.colour)
                    .disabled(model.brush.isErasing)
                    .opacity(model.brush.isErasing ? 0.4 : 1)
                    .frame(width: 32, height: 32)
                Button { model.sampling = true } label: {
                    Image(systemName: "eyedropper").frame(width: 28, height: 32)
                }
                .foregroundStyle(Theme.panel.accent)
                .accessibilityLabel("Sample Colour")
                .accessibilityIdentifier("stampDraw.sample")
                Menu {
                    Toggle(isOn: $model.brush.showsPreview.animation(Motion.editToggle)) {
                        Label("Preview", systemImage: "plus.square")
                    }
                    Divider()
                    Button("Clear", systemImage: "trash", role: .destructive) {
                        if !model.isEmpty { model.replace(drawing: PKDrawing(), underlay: nil) }
                    }
                    if model.original != nil {
                        Button("Revert", systemImage: "arrow.uturn.backward", role: .destructive) {
                            model.revert()
                        }
                        .accessibilityIdentifier("stampDraw.revert")
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                .foregroundStyle(Theme.panel.accent)
                .accessibilityLabel("More")
                .accessibilityIdentifier("stampDraw.more")
            }
            .font(.system(size: 21, weight: .medium))
            .frame(height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Size")
                HStack(spacing: 10) {
                    Slider(value: $model.brush.diameter, in: StampBrush.range, step: 1)
                        .accessibilityLabel("Size")
                        .accessibilityIdentifier("stampDraw.size")
                    sizeSample
                }
                .frame(height: 32)
            }
            .frame(height: 47)
            .padding(.top, 10)
            InkControls(colour: $model.colour, isErasing: model.brush.isErasing)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Theme.panel.secondaryText)
        .padding(16)
        .frame(width: 322, height: 602)
        .background(Theme.panel.control, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .disabled(model.sampling)
        .opacity(model.sampling ? 0.5 : 1)
    }

    private var sizeSample: some View {
        ZStack {
            if !model.brush.isErasing { Circle().fill(Theme.panel.sectionCaption) }
            Capsule()
                .fill(model.brush.isErasing ? Theme.panel.primaryText : model.colour.color)
                .frame(width: 26, height: 1 + model.brush.diameter * 0.13)
                .rotationEffect(.degrees(45))
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}
#endif
