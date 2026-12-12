import PencilKit
import UIKit

/// Live editing surface laid over one page slot: a PencilKit canvas for ink plus a touch layer for
/// stamps, text and arcs. Geometry is converted to page space before it reaches the model.
@MainActor
final class AnnotationEditorView: UIView, PKCanvasViewDelegate {
    private let model: AnnotationModel
    let page: Int
    let layerID: Int64
    private let canvas = PKCanvasView()
    private let imageLayer = CALayer()
    private var shownImage: CGImage?
    private let imageMask = ImageMaskLayer()
    private let eraseTracker = StrokeTracker()
    private var erasePath: CGMutablePath?
    private let touchLayer = UIView()
    private let arcPreview = CAShapeLayer()
    private var arcStart: CGPoint?
    private var isLoading = false
    private var undoObservers: [NSObjectProtocol] = []
    var promptForText: (_ initial: String, _ allowsDelete: Bool, _ completion: @escaping (TextPromptResult) -> Void) -> Void = { _, _, _ in }

    enum TextPromptResult {
        case cancel, delete, text(String)
    }

    private var toView: CGAffineTransform { AnnotationRenderer.pageToView(bounds.size) }
    private var toPage: CGAffineTransform { toView.inverted() }

    init(frame: CGRect, model: AnnotationModel, page: Int, layerID: Int64) {
        self.model = model
        self.page = page
        self.layerID = layerID
        super.init(frame: frame)
        backgroundColor = .clear

        imageLayer.contentsGravity = .resize
        layer.insertSublayer(imageLayer, at: 0)

        canvas.frame = bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.drawingPolicy = .anyInput
        canvas.delegate = self
        canvas.accessibilityIdentifier = "annotation.canvas"
        addSubview(canvas)

        touchLayer.frame = bounds
        touchLayer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchLayer.backgroundColor = .clear
        touchLayer.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        touchLayer.addGestureRecognizer(pan)
        addSubview(touchLayer)

        eraseTracker.onBegan = { [weak self] in self?.beginErasing(at: $0) }
        eraseTracker.onMoved = { [weak self] in self?.continueErasing(through: $0) }
        eraseTracker.onEnded = { [weak self] in self?.finishErasing() }
        eraseTracker.onCancelled = { [weak self] in self?.cancelErasing() }
        canvas.addGestureRecognizer(eraseTracker)

        arcPreview.fillColor = UIColor.clear.cgColor
        arcPreview.lineCap = .round
        touchLayer.layer.addSublayer(arcPreview)

        loadDrawing()
        reloadImage()
        applyTool()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutImage()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            undoObservers.forEach(NotificationCenter.default.removeObserver)
            undoObservers = []
            return
        }
        model.undoManager = canvas.undoManager
        model.clearCanvas = { [weak self] in self?.replaceDrawing(PKDrawing()) }
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
        undoObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUndoState() }
            }
        }
        refreshUndoState()
    }

    private func refreshUndoState() {
        model.canUndo = canvas.undoManager?.canUndo ?? false
        model.canRedo = canvas.undoManager?.canRedo ?? false
    }

    func loadDrawing() {
        isLoading = true
        canvas.drawing = model.drawing(layerID: layerID, page: page).transformed(using: toView)
        isLoading = false
    }

    func reloadImage() {
        guard erasePath == nil else { return }
        show(model.image(layerID: layerID, page: page))
    }

    private func show(_ image: CGImage?) {
        shownImage = image
        withoutAnimation {
            imageLayer.contents = image
            layoutImage()
        }
    }

    private func layoutImage() {
        guard let shownImage else { return }
        withoutAnimation { imageLayer.frame = AnnotationRenderer.imageRect(shownImage, width: bounds.width) }
    }

    func applyTool() {
        canvas.isRulerActive = model.isRulerActive
        let usesTouchLayer: Bool
        switch model.tool {
        case .lasso:
            canvas.tool = PKLassoTool()
            usesTouchLayer = false
        case .eraser:
            canvas.tool = PKEraserTool(.bitmap)
            usesTouchLayer = false
        case .text:
            usesTouchLayer = true
        case .preset:
            guard let preset = model.selectedPreset else { return }
            switch preset.kind {
            case .pen:
                canvas.tool = PKInkingTool(.pen, color: preset.colour.uiColor, width: preset.width)
                usesTouchLayer = false
            case .highlighter:
                canvas.tool = PKInkingTool(.marker, color: preset.colour.uiColor, width: preset.width)
                usesTouchLayer = false
            case .arc, .stamp:
                usesTouchLayer = true
            }
        }
        touchLayer.isUserInteractionEnabled = usesTouchLayer
        canvas.isUserInteractionEnabled = !usesTouchLayer
        eraseTracker.isEnabled = model.tool == .eraser
    }

    // MARK: Pixel eraser

    private var eraserWidth: CGFloat {
        (canvas.tool as? PKEraserTool)?.width ?? PKEraserTool.EraserType.bitmap.defaultWidth
    }

    private func beginErasing(at point: CGPoint) {
        guard model.tool == .eraser, model.hasImage(layerID: layerID, page: page) else { return }
        if shownImage == nil { show(model.decodedImage(layerID: layerID, page: page)) }
        guard shownImage != nil else { return }
        let path = CGMutablePath()
        path.move(to: point)
        path.addLine(to: point)
        erasePath = path
        withoutAnimation {
            imageMask.frame = imageLayer.bounds
            imageMask.contentsScale = window?.screen.scale ?? traitCollection.displayScale
            imageMask.cutout = nil
            imageMask.stroke = path
            imageMask.lineWidth = eraserWidth
            imageLayer.mask = imageMask
        }
        imageMask.setNeedsDisplay()
    }

    private func continueErasing(through points: [CGPoint]) {
        guard let path = erasePath, !points.isEmpty else { return }
        var dirty = CGRect(origin: path.currentPoint, size: .zero)
        for point in points {
            path.addLine(to: point)
            dirty = dirty.union(CGRect(origin: point, size: .zero))
        }
        imageMask.setNeedsDisplay(dirty.insetBy(dx: -eraserWidth, dy: -eraserWidth))
    }

    private func finishErasing() {
        guard let path = erasePath else { return }
        erasePath = nil
        let edited = shownImage.flatMap { image -> CGImage? in
            let scale = CGFloat(image.width) / bounds.width
            var toPixels = CGAffineTransform(scaleX: scale, y: scale)
            guard let pixelPath = path.copy(using: &toPixels) else { return nil }
            let width = eraserWidth * scale
            let region = pixelPath.boundingBoxOfPath.insetBy(dx: -width, dy: -width)
            return model.editImage(layerID: layerID, page: page, region: region) { context in
                context.setBlendMode(.clear)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.setLineWidth(width)
                context.addPath(pixelPath)
                context.strokePath()
            }
        }
        withoutAnimation {
            imageLayer.mask = nil
            imageMask.stroke = nil
        }
        show(edited ?? model.image(layerID: layerID, page: page))
    }

    private func cancelErasing() {
        erasePath = nil
        withoutAnimation {
            imageLayer.mask = nil
            imageMask.stroke = nil
        }
    }

    // MARK: PKCanvasViewDelegate

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isLoading else { return }
        model.setDrawing(canvasView.drawing.transformed(using: toPage), layerID: layerID, page: page)
    }

    private func replaceDrawing(_ drawing: PKDrawing) {
        let previous = canvas.drawing
        canvas.drawing = drawing
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.replaceDrawing(previous) }
        }
    }

    // MARK: Stamps, text, arcs

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self).applying(toPage)
        switch model.tool {
        case .text:
            if let existing = model.mark(at: point) {
                if existing.kind == .text {
                    promptForText(existing.content, true) { [weak self] result in
                        switch result {
                        case .text(let text): self?.model.updateMark(existing, content: text)
                        case .delete: self?.model.deleteMark(existing)
                        case .cancel: break
                        }
                    }
                } else {
                    model.deleteMark(existing)
                }
                return
            }
            promptForText("", false) { [weak self] result in
                guard case .text(let text) = result, !text.isEmpty else { return }
                self?.model.addMark(kind: .text, content: text, at: point, size: 26, colour: .black)
            }
        case .preset:
            guard let preset = model.selectedPreset, preset.kind == .stamp else { return }
            model.addMark(kind: .stamp, content: preset.stamp.rawValue, at: point, size: preset.width, colour: preset.colour)
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let preset = model.selectedPreset, preset.kind == .arc else { return }
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            arcStart = location
        case .changed:
            guard let start = arcStart else { return }
            arcPreview.strokeColor = preset.colour.uiColor.cgColor
            arcPreview.lineWidth = preset.width * 1.4
            arcPreview.path = arcPath(from: start, to: location).cgPath
        case .ended:
            arcPreview.path = nil
            guard let start = arcStart, hypot(location.x - start.x, location.y - start.y) > 8 else { return }
            var drawing = canvas.drawing
            drawing.strokes.append(arcStroke(from: start, to: location, preset: preset))
            replaceDrawing(drawing)
            arcStart = nil
        default:
            arcPreview.path = nil
            arcStart = nil
        }
    }

    private func arcControlPoint(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let dx = end.x - start.x, dy = end.y - start.y
        let length = max(1, hypot(dx, dy))
        var normal = CGPoint(x: dy / length, y: -dx / length)
        if normal.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
        let bulge = length * 0.3
        return CGPoint(x: mid.x + normal.x * bulge, y: mid.y + normal.y * bulge)
    }

    private func arcPath(from start: CGPoint, to end: CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: start)
        path.addQuadCurve(to: end, controlPoint: arcControlPoint(from: start, to: end))
        return path
    }

    private func arcStroke(from start: CGPoint, to end: CGPoint, preset: AnnotationPreset) -> PKStroke {
        let control = arcControlPoint(from: start, to: end)
        let samples = 32
        let points = (0...samples).map { index -> PKStrokePoint in
            let t = CGFloat(index) / CGFloat(samples)
            let x = (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x
            let y = (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y
            let taper = 0.55 + 0.45 * sin(.pi * t)
            let width = max(0.8, preset.width * 1.6 * taper)
            return PKStrokePoint(
                location: CGPoint(x: x, y: y), timeOffset: TimeInterval(index) * 0.01,
                size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(.pen, color: preset.colour.uiColor), path: path)
    }
}

func withoutAnimation(_ changes: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    changes()
    CATransaction.commit()
}
