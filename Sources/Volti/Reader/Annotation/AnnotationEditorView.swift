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
    private var selection: LiftedSelection?
    private var lassoPoints: [CGPoint] = []
    private var dragStartOffset: CGPoint?
    private var usesImageLasso = false
    private let selectionLayer = CALayer()
    private let liftedPixelsLayer = CALayer()
    private let liftedStrokesLayer = CALayer()
    private let lassoOutline = CAShapeLayer()
    private var lassoPopup: LassoPopupView?
    private let pasteOutline = CAShapeLayer()
    private let floatingCopyUndoTarget = NSObject()
    private var pageImage: UIImage?
    private var pendingPDFAction: LassoPopupView.Action?

    private let touchLayer = UIView()
    private lazy var pointerInk = UIPanGestureRecognizer(target: self, action: #selector(handlePointerInk(_:)))
    private let pointerTrail = CAShapeLayer()
    private var pointerPoints: [(point: CGPoint, time: TimeInterval)] = []
    private let arcPreview = CAShapeLayer()
    private var arcStart: CGPoint?
    private var isLoading = false
    private var undoObservers: [NSObjectProtocol] = []
    var presentTextPopover: (AnnotationTextBox.Action, AnnotationMark, CGRect) -> Void = { _, _, _ in }

    private var textBoxes: [Int64: AnnotationTextBox] = [:]
    private weak var activeTextBox: AnnotationTextBox?
    var isEditingText: Bool { activeTextBox != nil }

    private var toView: CGAffineTransform { AnnotationRenderer.pageToView(bounds.size) }
    private var toPage: CGAffineTransform { toView.inverted() }

    init(frame: CGRect, model: AnnotationModel, page: Int, layerID: Int64, pageImage: UIImage? = nil) {
        self.model = model
        self.page = page
        self.layerID = layerID
        self.pageImage = pageImage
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
        canvas.delegate = self
        canvas.accessibilityIdentifier = "annotation.canvas"
        addSubview(canvas)

        touchLayer.frame = bounds
        touchLayer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchLayer.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePastePress(_:)))
        tap.require(toFail: press)
        touchLayer.addGestureRecognizer(tap)
        touchLayer.addGestureRecognizer(press)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        touchLayer.addGestureRecognizer(pan)
        addSubview(touchLayer)

        eraseTracker.onBegan = { [weak self] in self?.beginErasing(at: $0) }
        eraseTracker.onMoved = { [weak self] in self?.continueErasing(through: $0) }
        eraseTracker.onEnded = { [weak self] in self?.finishErasing() }
        eraseTracker.onCancelled = { [weak self] in self?.cancelErasing() }
        canvas.addGestureRecognizer(eraseTracker)

        pointerInk.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        pointerInk.maximumNumberOfTouches = 1
        canvas.addGestureRecognizer(pointerInk)
        pointerTrail.fillColor = UIColor.clear.cgColor
        pointerTrail.lineCap = .round
        pointerTrail.lineJoin = .round
        layer.addSublayer(pointerTrail)

        arcPreview.fillColor = UIColor.clear.cgColor
        arcPreview.lineCap = .round
        touchLayer.layer.addSublayer(arcPreview)

        pasteOutline.fillColor = nil
        pasteOutline.strokeColor = UIColor.black.withAlphaComponent(0.32).cgColor
        pasteOutline.lineWidth = 2.5
        touchLayer.layer.addSublayer(pasteOutline)
        lassoOutline.fillColor = nil
        lassoOutline.strokeColor = UIColor.systemGray.cgColor
        lassoOutline.lineWidth = 2
        lassoOutline.lineDashPattern = [5, 9]
        liftedPixelsLayer.contentsGravity = .resize
        selectionLayer.addSublayer(liftedPixelsLayer)
        selectionLayer.addSublayer(liftedStrokesLayer)
        selectionLayer.addSublayer(lassoOutline)
        touchLayer.layer.addSublayer(selectionLayer)

        loadDrawing()
        reloadImage()
        applyTool()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutImage()
        withoutAnimation {
            selectionLayer.bounds = bounds
            selectionLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            finishInlineEdit()
            commitSelection()
            undoObservers.forEach(NotificationCenter.default.removeObserver)
            undoObservers = []
            return
        }
        model.undoManager = canvas.undoManager
        model.clearCanvas = { [weak self] in self?.replaceDrawing(PKDrawing()) }
        model.reloadLiveDrawing = { [weak self] in self?.loadDrawing() }
        model.commitLiveEdits = { [weak self] in
            self?.finishInlineEdit()
            return self?.commitSelection() ?? true
        }
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
        undoObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUndoState() }
            }
        }
        undoObservers += [Notification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: canvas.undoManager, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Floating copies have their own undo action, including a redo at the last drag position.
                    if self?.selection?.isCopy != true { self?.cancelSelection() }
                }
            }
        }
        refreshUndoState()
    }

    private func refreshUndoState() {
        model.canUndo = canvas.undoManager?.canUndo ?? false
        model.canRedo = canvas.undoManager?.canRedo ?? false
    }

    func setPageImage(_ image: UIImage) {
        pageImage = image
        if let action = pendingPDFAction {
            pendingPDFAction = nil
            lassoAction(action)
        }
    }

    func loadDrawing() {
        isLoading = true
        canvas.drawing = model.drawing(layerID: layerID, page: page).transformed(using: toView)
        isLoading = false
    }

    func reloadImage() {
        updateTextBoxes()
        guard erasePath == nil, selection == nil else { return }
        show(model.image(layerID: layerID, page: page))
        if model.tool == .lasso, usesImageLasso != usesCustomLasso { applyTool() }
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

    private var usesCustomLasso: Bool {
        model.isEditingPDFLayer || model.lassoClipboard != nil || model.lassoShape == .rectangle || model.hasImage(layerID: layerID, page: page)
    }

    private var lassoOutlinePoints: [CGPoint] {
        guard model.lassoShape == .rectangle, let first = lassoPoints.first, let last = lassoPoints.last else { return lassoPoints }
        return [first, CGPoint(x: last.x, y: first.y), last, CGPoint(x: first.x, y: last.y)]
    }

    func applyTool() {
        removeLassoPopup()
        guard commitSelection() else { return }
        canvas.isRulerActive = model.isRulerActive
        canvas.drawingPolicy = model.pencilOnly ? .pencilOnly : .anyInput
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let all = [pencil, NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        eraseTracker.allowedTouchTypes = model.pencilOnly ? [pencil] : all
        for gesture in touchLayer.gestureRecognizers ?? [] {
            if gesture is UILongPressGestureRecognizer { gesture.isEnabled = model.tool == .lasso }
            gesture.allowedTouchTypes = model.pencilOnly && model.selectedPreset != nil ? [pencil] : all
        }
        let usesTouchLayer: Bool
        switch model.tool {
        case .lasso:
            canvas.tool = PKLassoTool()
            usesImageLasso = usesCustomLasso
            usesTouchLayer = usesImageLasso
        case .eraser:
            canvas.tool = PKEraserTool(.bitmap, width: model.eraserWidth)
            usesTouchLayer = false
        case .text:
            usesTouchLayer = true
        case .preset:
            guard let preset = model.selectedPreset else { return }
            switch preset.kind {
            case .pen:
                let fixed = UserDefaults.standard.string(forKey: SettingsKeys.variableWidth) == VariableWidth.off.rawValue
                canvas.tool = PKInkingTool(fixed ? .monoline : .pen, color: preset.colour.uiColor, width: preset.width)
                usesTouchLayer = false
            case .highlighter:
                canvas.tool = PKInkingTool(.monoline, color: preset.colour.uiColor, width: preset.width)
                usesTouchLayer = false
            case .arc, .stamp:
                usesTouchLayer = true
            }
        }
        canvas.layer.compositingFilter = canvas.tool is PKInkingTool && model.selectedPreset?.overlay == true ? "multiplyBlendMode" : nil
        touchLayer.isUserInteractionEnabled = usesTouchLayer
        canvas.isUserInteractionEnabled = !usesTouchLayer
        eraseTracker.isEnabled = model.tool == .eraser
        pointerInk.isEnabled = canvas.tool is PKInkingTool && !usesTouchLayer && !model.pencilOnly
        updateTextBoxes()
    }

    /// PencilKit ignores indirect pointers, so a mouse or trackpad drag is turned into a stroke here.
    @objc private func handlePointerInk(_ recognizer: UIPanGestureRecognizer) {
        guard let tool = canvas.tool as? PKInkingTool else { return }
        let location = recognizer.location(in: canvas)
        switch recognizer.state {
        case .began:
            let translation = recognizer.translation(in: canvas)
            pointerPoints = [(CGPoint(x: location.x - translation.x, y: location.y - translation.y), 0)]
            pointerPoints.append((location, CACurrentMediaTime()))
            pointerPoints[0].time = pointerPoints[1].time
            pointerTrail.strokeColor = tool.color.cgColor
            pointerTrail.lineWidth = tool.width
            drawPointerTrail()
        case .changed:
            pointerPoints.append((location, CACurrentMediaTime()))
            drawPointerTrail()
        case .ended:
            pointerPoints.append((location, CACurrentMediaTime()))
            commitPointerStroke(with: tool)
        default:
            pointerPoints = []
            withoutAnimation { pointerTrail.path = nil }
        }
    }

    private func drawPointerTrail() {
        let path = CGMutablePath()
        path.addLines(between: pointerPoints.map(\.point))
        withoutAnimation { pointerTrail.path = path }
    }

    private func commitPointerStroke(with tool: PKInkingTool) {
        defer {
            pointerPoints = []
            withoutAnimation { pointerTrail.path = nil }
        }
        guard let start = pointerPoints.first?.time else { return }
        let size = CGSize(width: tool.width, height: tool.width)
        let controlPoints = pointerPoints.map {
            PKStrokePoint(location: $0.point, timeOffset: $0.time - start, size: size, opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        var drawing = canvas.drawing
        let ink = model.selectedPreset?.kind == .pen ? PKInk(.pen, color: tool.color) : tool.ink
        drawing.strokes.append(PKStroke(ink: ink, path: path))
        replaceDrawing(drawing)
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

    private var fixedPenStart: Int?

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        let ink = canvasView.tool as? PKInkingTool
        fixedPenStart = model.selectedPreset?.kind == .pen && ink?.ink.inkType == .monoline
            ? canvasView.drawing.strokes.count : nil
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isLoading, selection == nil, model.isEditing, model.editingPage == page, model.activeLayerID == layerID else { return }
        var drawing = canvasView.drawing
        // Monoline is reserved for highlighters in the stored drawing. Keep the
        // fixed width samples of the new pen stroke while restoring its ink type.
        if let start = fixedPenStart, drawing.strokes.count > start {
            fixedPenStart = nil
            for index in start..<drawing.strokes.count {
                let ink = drawing.strokes[index].ink
                if ink.inkType == .monoline { drawing.strokes[index].ink = PKInk(.pen, color: ink.color) }
            }
            setDrawingSilently(drawing)
        }
        model.setDrawing(drawing.transformed(using: toPage), layerID: layerID, page: page)
    }

    private func replaceDrawing(_ drawing: PKDrawing, undoingTo original: PKDrawing? = nil) {
        let previous = original ?? canvas.drawing
        // A cut may already be visible on the lifted canvas. Assigning the
        // same drawing need not trigger PencilKit's change callback.
        setDrawingSilently(drawing)
        canvasViewDrawingDidChange(canvas)
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.replaceDrawing(previous) }
        }
    }

    private func setDrawingSilently(_ drawing: PKDrawing) {
        isLoading = true
        canvas.drawing = drawing
        isLoading = false
    }

    // MARK: Image-layer lasso

    private func handleLassoPan(_ recognizer: UIPanGestureRecognizer) {
        let location = recognizer.location(in: self)
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            removeLassoPopup()
            if let selection, selectionContains(start) {
                dragStartOffset = selection.offset
                moveSelection(by: translation)
            } else {
                guard commitSelection() else { return }
                lassoPoints = [start, location]
                drawLassoTrail()
            }
        case .changed:
            if dragStartOffset != nil {
                moveSelection(by: translation)
            } else if !lassoPoints.isEmpty {
                lassoPoints.append(location)
                drawLassoTrail()
            }
        case .ended:
            if dragStartOffset != nil {
                dragStartOffset = nil
            } else if !lassoPoints.isEmpty {
                liftSelection()
            }
        default:
            if dragStartOffset != nil {
                dragStartOffset = nil
            } else {
                lassoPoints = []
                withoutAnimation { lassoOutline.path = nil }
            }
        }
    }

    private func drawLassoTrail() {
        let path = CGMutablePath()
        path.addLines(between: lassoOutlinePoints)
        if model.lassoShape == .rectangle { path.closeSubpath() }
        withoutAnimation {
            selectionLayer.setAffineTransform(.identity)
            lassoOutline.path = path
        }
    }

    private func selectionContains(_ point: CGPoint) -> Bool {
        guard let selection else { return false }
        return selection.outline.contains(CGPoint(x: point.x - selection.offset.x, y: point.y - selection.offset.y))
    }

    private func moveSelection(by translation: CGPoint) {
        guard let start = dragStartOffset, selection != nil else { return }
        let offset = CGPoint(x: start.x + translation.x, y: start.y + translation.y)
        selection?.offset = offset
        for mark in selection?.marks ?? [] {
            let origin = CGPoint(x: mark.x, y: mark.y)
            let delta = offset.applying(toPage)
            model.previewMove(mark, to: CGPoint(x: origin.x + delta.x, y: origin.y + delta.y))
        }
        withoutAnimation { selectionLayer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y)) }
    }

    private static func stroke(_ stroke: PKStroke, isInside outline: CGPath) -> Bool {
        let points = stroke.path.interpolatedPoints(by: .distance(4)).map { $0.location.applying(stroke.transform) }
        guard !points.isEmpty else { return false }
        return points.filter { outline.contains($0) }.count * 2 >= points.count
    }

    private func liftSelection() {
        let points = lassoOutlinePoints
        lassoPoints = []
        withoutAnimation { lassoOutline.path = nil }
        guard points.count > 2 else { return }
        let outline = CGMutablePath()
        outline.addLines(between: points)
        outline.closeSubpath()
        guard !outline.boundingBoxOfPath.intersection(bounds).isEmpty else { return }
        liftSelection(in: outline)
        showLassoPopup()
    }

    private func liftSelection(in outline: CGPath) {
        let original = canvas.drawing
        let selected = original.strokes.map { Self.stroke($0, isInside: outline) }
        let strokes = zip(original.strokes, selected).filter(\.1).map(\.0)

        if shownImage == nil { show(model.decodedImage(layerID: layerID, page: page)) }
        guard shownImage != nil || !model.hasImage(layerID: layerID, page: page) else {
            model.onError("Couldn’t read the current layer’s image.")
            return
        }
        var pixels: CGImage?
        var pixelOutline: CGPath?
        var pixelRect = CGRect.null
        if let image = shownImage {
            let scale = CGFloat(image.width) / bounds.width
            var toPixels = CGAffineTransform(scaleX: scale, y: scale)
            if let path = outline.copy(using: &toPixels),
               let rect = RasterImage.pixelRect(path.boundingBoxOfPath, in: image) {
                guard let patch = RasterImage.patch(of: image, in: rect, clip: path) else {
                    model.onError("Couldn’t select the layer’s image.")
                    return
                }
                if !RasterImage.isTransparent(patch) {
                    pixels = patch
                    pixelOutline = path
                    pixelRect = rect
                }
            }
        }
        guard model.isEditingPDFLayer || pixels != nil || !strokes.isEmpty else { return }
        let marks = model.isEditingPDFLayer ? model.marks(layerID: layerID, page: page).filter {
            outline.contains(CGPoint(x: $0.x, y: $0.y).applying(toView))
        } : []

        if !strokes.isEmpty {
            var remaining = original
            remaining.strokes = zip(original.strokes, selected).filter { !$0.1 }.map(\.0)
            setDrawingSilently(remaining)
        }
        let lifted = LiftedSelection(
            pageWidth: bounds.width, outline: outline, originalDrawing: original, strokes: strokes,
            pixels: pixels, pixelOutline: pixelOutline, pixelRect: pixelRect,
            pixelsPerPoint: CGFloat(shownImage?.width ?? 1) / max(1, bounds.width), marks: marks)
        selection = lifted
        showSelection(lifted)
    }

    private func showSelection(_ lifted: LiftedSelection) {
        let scale = window?.screen.scale ?? traitCollection.displayScale
        var strokeImage: UIImage?
        var strokeRect = CGRect.zero
        if !lifted.strokes.isEmpty {
            let drawing = PKDrawing(strokes: lifted.shownStrokes)
            strokeRect = drawing.bounds
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                strokeImage = drawing.image(from: strokeRect, scale: scale)
            }
        }
        withoutAnimation {
            selectionLayer.setAffineTransform(CGAffineTransform(translationX: lifted.offset.x, y: lifted.offset.y))
            lassoOutline.path = lifted.outline
            liftedStrokesLayer.contents = strokeImage?.cgImage
            liftedStrokesLayer.frame = strokeRect
            liftedPixelsLayer.contents = nil
            if let pixels = lifted.shownPixels {
                let toView = 1 / lifted.pixelsPerPoint
                liftedPixelsLayer.contents = pixels
                liftedPixelsLayer.frame = lifted.pixelRect.applying(CGAffineTransform(scaleX: toView, y: toView))
                if !lifted.isCopy {
                    imageMask.frame = imageLayer.bounds
                    imageMask.contentsScale = scale
                    imageMask.stroke = nil
                    imageMask.cutout = lifted.outline
                    imageLayer.mask = imageMask
                }
            }
        }
        imageMask.setNeedsDisplay()
    }

    private func removeLassoPopup() {
        pendingPDFAction = nil
        lassoPopup?.removeFromSuperview()
        lassoPopup = nil
        withoutAnimation { pasteOutline.path = nil }
    }

    private func placePopup(_ popup: LassoPopupView, below rect: CGRect) {
        var y = rect.maxY + 18
        if y + popup.bounds.height > bounds.maxY - 60 { y = rect.minY - popup.bounds.height - 18 }
        let x = min(max(8, rect.midX - popup.bounds.width / 2), bounds.maxX - popup.bounds.width - 8)
        popup.frame.origin = CGPoint(x: x, y: max(8, y))
        addSubview(popup)
        lassoPopup = popup
    }

    private func showLassoPopup() {
        removeLassoPopup()
        guard let lifted = selection else { return }
        let popup = LassoPopupView(pasteOnly: false)
        popup.onAction = { [weak self] in self?.lassoAction($0) }
        popup.onAdjust = { [weak self] adjustment in
            guard let self, selection != nil else { return }
            selection?.adjustment = adjustment
            if let current = selection { showSelection(current) }
        }
        placePopup(popup, below: lifted.bounds)
    }

    @objc private func handlePastePress(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: self)
        guard press.state == .began, model.tool == .lasso, !selectionContains(point),
              let clip = model.lassoClipboard else { return }
        guard var preview = clip.clipboardCopy(for: bounds.width) else {
            model.onError("Couldn’t prepare the copied selection.")
            return
        }
        guard commitSelection() else { return }
        removeLassoPopup()
        let original = preview.offset
        let rect = preview.outline.boundingBoxOfPath
        preview.offset = CGPoint(x: point.x - rect.midX, y: point.y - rect.midY)
        let popup = LassoPopupView(pasteOnly: true)
        popup.onAction = { [weak self, weak popup] action in
            guard let self, let popup else { return }
            switch action {
            case .returnToOrigin:
                preview.offset = original
                showPasteOutline(preview.bounds, popup: popup)
            case .paste:
                removeLassoPopup()
                beginCopy(preview)
            default: break
            }
        }
        showPasteOutline(preview.bounds, popup: popup)
    }

    private func showPasteOutline(_ rect: CGRect, popup: LassoPopupView) {
        withoutAnimation { pasteOutline.path = CGPath(rect: rect, transform: nil) }
        placePopup(popup, below: rect)
    }

    private func lassoAction(_ action: LassoPopupView.Action) {
        guard let lifted = selection else { return }
        switch action {
        case .copy, .cut, .duplicate:
            if model.isEditingPDFLayer {
                capturePDF(lifted, action: action)
            } else if action == .duplicate {
                duplicate(lifted)
            } else {
                let clip = lifted.copied(offset: lifted.offset, drawing: PKDrawing())
                if action == .cut, !clearSelection() { return }
                model.lassoClipboard = clip
                removeLassoPopup()
            }
        case .clear:
            clearSelection()
        case .adjust, .paste, .returnToOrigin:
            pendingPDFAction = nil
        }
    }

    private func duplicate(_ lifted: LiftedSelection) {
        let offset = CGPoint(x: lifted.offset.x + 20, y: lifted.offset.y + 20)
        guard commitSelection() else { return }
        beginCopy(lifted.copied(offset: offset, drawing: canvas.drawing))
    }

    private func capturePDF(_ lifted: LiftedSelection, action: LassoPopupView.Action) {
        guard let pageImage else {
            // The full-resolution raster may still be loading on a newly opened page.
            // Dismissing the popup or moving the selection cancels this request.
            pendingPDFAction = action
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak popup = lassoPopup] in
                guard let self, let popup, popup === lassoPopup, pendingPDFAction != nil else { return }
                pendingPDFAction = nil
                model.onError("Couldn’t load the PDF page. Try copying the selection again.")
            }
            return
        }
        var offset = CGAffineTransform(translationX: lifted.offset.x, y: lifted.offset.y)
        guard let outline = lifted.outline.copy(using: &offset) else {
            model.onError("Couldn’t read the selection.")
            return
        }
        // If the user moved or adjusted the markings, sample their new location.
        if lifted.hasChanges {
            guard commitSelection() else { return }
            liftSelection(in: outline)
        }
        guard let selection else { return }
        let pdf = LassoPDFClip(pageImage: pageImage, bounds: bounds, outline: outline)
        let marks = model.marks(layerID: layerID, page: page)
        guard let clip = pdf.capture(image: shownImage, drawing: selection.originalDrawing, marks: marks) else {
            model.onError("Couldn’t copy this part of the PDF.")
            return
        }
        if action == .duplicate {
            duplicate(clip)
            return
        }
        if action == .cut {
            guard let edited = pdf.cover(image: shownImage, model: model, layerID: layerID, page: page) else {
                model.onError("Couldn’t cut this part of the PDF.")
                return
            }
            self.selection = nil
            if let clipped = pdf.cutting(selection.originalDrawing) {
                replaceDrawing(clipped, undoingTo: selection.originalDrawing)
            } else if !selection.strokes.isEmpty {
                setDrawingSilently(selection.originalDrawing)
            }
            hideSelection()
            show(edited)
        }
        model.lassoClipboard = clip
        removeLassoPopup()
    }

    /// Drops the lifted strokes and pixels for good, as one undo step.
    @discardableResult
    private func clearSelection() -> Bool {
        guard let lifted = selection else { return false }
        var edited: CGImage?
        if !lifted.isCopy, let pixelOutline = lifted.pixelOutline {
            edited = model.editImage(layerID: layerID, page: page, region: lifted.pixelRect) { context in
                context.setBlendMode(.clear)
                context.addPath(pixelOutline)
                context.fillPath()
            }
            guard edited != nil else {
                model.onError("Couldn’t clear the selection.")
                return false
            }
        }
        selection = nil
        dragStartOffset = nil
        if !lifted.strokes.isEmpty, !lifted.isCopy { replaceDrawing(canvas.drawing, undoingTo: lifted.originalDrawing) }
        for mark in lifted.marks {
            model.previewMove(mark, to: CGPoint(x: mark.x, y: mark.y))
            model.deleteMark(mark)
        }
        hideSelection()
        if let edited { show(edited) }
        return true
    }

    private func beginCopy(_ copy: LiftedSelection) {
        var copy = copy
        copy.originalDrawing = canvas.drawing
        if shownImage == nil { show(model.decodedImage(layerID: layerID, page: page)) }
        selection = copy
        showSelection(copy)
        // Until the first drop no pixels have changed. Undo must dismiss just
        // this copy, never the edit preceding the paste.
        canvas.undoManager?.registerUndo(withTarget: floatingCopyUndoTarget) { [weak self] _ in
            guard let self, let floating = selection, floating.isCopy else { return }
            cancelSelection()
            canvas.undoManager?.registerUndo(withTarget: self) { $0.beginCopy(floating) }
        }
    }

    private func hideSelection() {
        if let manager = canvas.undoManager, !manager.isUndoing, !manager.isRedoing {
            manager.removeAllActions(withTarget: floatingCopyUndoTarget)
        }
        removeLassoPopup()
        withoutAnimation {
            lassoOutline.path = nil
            liftedPixelsLayer.contents = nil
            liftedStrokesLayer.contents = nil
            selectionLayer.setAffineTransform(.identity)
            imageLayer.mask = nil
            imageMask.cutout = nil
        }
    }

    /// Drops the selection where it was moved to, as one undo step for its strokes and pixels.
    @discardableResult
    private func commitSelection() -> Bool {
        guard let lifted = selection else { return true }
        let offset = lifted.offset
        let moved = lifted.hasChanges
        var edited: CGImage?
        if moved, let pixels = lifted.shownPixels, let pixelOutline = lifted.pixelOutline {
            let scale = shownImage.map { CGFloat($0.width) / bounds.width } ?? lifted.pixelsPerPoint
            let ratio = scale / lifted.pixelsPerPoint
            let source = lifted.pixelRect.applying(CGAffineTransform(scaleX: ratio, y: ratio))
            let destination = source.offsetBy(dx: (offset.x * scale).rounded(), dy: (offset.y * scale).rounded())
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            edited = model.editImage(layerID: layerID, page: page, region: lifted.isCopy ? destination : source.union(destination), creatingIfMissing: size) { context in
                if !lifted.isCopy {
                    context.setBlendMode(.clear)
                    context.addPath(pixelOutline)
                    context.fillPath()
                    context.setBlendMode(.normal)
                }
                if ratio != 1 { context.interpolationQuality = .high }
                context.drawUpright(pixels, in: destination)
            }
            guard edited != nil else {
                model.onError("Couldn’t place the selection on this page.")
                return false
            }
        }
        selection = nil
        dragStartOffset = nil
        if offset != .zero {
            for mark in lifted.marks {
                let origin = CGPoint(x: mark.x, y: mark.y)
                let delta = offset.applying(toPage)
                model.moveMark(mark, from: origin, to: CGPoint(x: origin.x + delta.x, y: origin.y + delta.y))
            }
        }
        if !lifted.strokes.isEmpty {
            if moved {
                let shift = CGAffineTransform(translationX: offset.x, y: offset.y)
                var drawing = canvas.drawing
                drawing.strokes += lifted.shownStrokes.map { stroke in
                    var shifted = stroke
                    shifted.transform = stroke.transform.concatenating(shift)
                    return shifted
                }
                replaceDrawing(drawing, undoingTo: lifted.originalDrawing)
            } else {
                setDrawingSilently(lifted.originalDrawing)
            }
        }
        hideSelection()
        if let edited { show(edited) }
        return true
    }

    /// Puts lifted strokes back untouched, before an undo or redo changes what they were lifted from.
    private func cancelSelection() {
        removeLassoPopup()
        guard let lifted = selection else { return }
        selection = nil
        dragStartOffset = nil
        if !lifted.strokes.isEmpty { setDrawingSilently(lifted.originalDrawing) }
        for mark in lifted.marks { model.previewMove(mark, to: CGPoint(x: mark.x, y: mark.y)) }
        hideSelection()
    }

    // MARK: Text boxes

    private func updateTextBoxes() {
        guard bounds.width > 0 else { return }
        let current = model.marks(layerID: layerID, page: page).filter { $0.kind == .text }
        let ids = Set(current.compactMap(\.id))
        if let activeID = activeTextBox?.mark.id, model.tool != .text || !ids.contains(activeID) {
            finishInlineEdit()
        }
        for id in textBoxes.keys where !ids.contains(id) {
            textBoxes.removeValue(forKey: id)?.removeFromSuperview()
        }
        for mark in current {
            guard let id = mark.id else { continue }
            let box: AnnotationTextBox
            if let existing = textBoxes[id] {
                box = existing
            } else {
                box = AnnotationTextBox(mark: mark, model: model)
                box.onAction = { [weak self, weak box] action in
                    guard let self, let box else { return }
                    handleTextAction(action, in: box)
                }
                textBoxes[id] = box
                addSubview(box)
            }
            box.update(mark, scale: toView.a, handles: model.tool == .text)
            if model.tool == .text { bringSubviewToFront(box) }
            else { insertSubview(box, belowSubview: touchLayer) }
        }
        if let activeTextBox { bringSubviewToFront(activeTextBox) }
    }

    private func handleTextAction(_ action: AnnotationTextBox.Action, in box: AnnotationTextBox) {
        let mark = box.mark
        guard model.tool == .text, mark.layerID == model.activeLayerID,
              mark.page == model.editingPage, model.marks.contains(mark) else { return }
        switch action {
        case .edit:
            finishInlineEdit()
            activeTextBox = box
            bringSubviewToFront(box)
            box.setActive(true)
        case .delete:
            finishInlineEdit()
            model.deleteMark(mark)
        case .format, .layers:
            presentTextPopover(action, mark, box.frame)
        case .done:
            finishInlineEdit()
        }
    }

    private func finishInlineEdit() {
        let box = activeTextBox
        activeTextBox = nil
        box?.setActive(false)
    }

    // MARK: Stamps, text, arcs

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        if model.tool == .lasso {
            let location = recognizer.location(in: self)
            if selectionContains(location) {
                if lassoPopup == nil { showLassoPopup() } else { removeLassoPopup() }
            } else {
                guard commitSelection() else { return }
                removeLassoPopup()
            }
            return
        }
        let point = recognizer.location(in: self).applying(toPage)
        switch model.tool {
        case .text:
            if isEditingText {
                finishInlineEdit()
                return
            }
            // Only the text boxes intercept taps. A stamp underneath remains intact.
            guard let mark = model.addMark(kind: .text, content: "", at: point, size: TextStyleDefaults.size,
                                           colour: TextStyleDefaults.colour), let id = mark.id,
                  let box = textBoxes[id] else { return }
            handleTextAction(.edit, in: box)
        case .preset:
            guard let preset = model.selectedPreset, preset.kind == .stamp else { return }
            model.addMark(kind: .stamp, content: preset.stamp, at: point, size: preset.width, colour: preset.colour, tinted: preset.tintsStamps)
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        if model.tool == .lasso {
            handleLassoPan(recognizer)
            return
        }
        guard let preset = model.selectedPreset, preset.kind == .arc else { return }
        let location = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            arcStart = location
        case .changed:
            guard let start = arcStart else { return }
            arcPreview.strokeColor = preset.shapeColour.uiColor.cgColor
            arcPreview.lineWidth = preset.width * 1.4
            arcPreview.path = shapePath(from: start, to: location, shape: preset.shape).cgPath
        case .ended:
            arcPreview.path = nil
            guard let start = arcStart, hypot(location.x - start.x, location.y - start.y) > 8 else { return }
            var drawing = canvas.drawing
            drawing.strokes.append(shapeStroke(from: start, to: location, preset: preset))
            replaceDrawing(drawing)
            arcStart = nil
        default:
            arcPreview.path = nil
            arcStart = nil
        }
    }

    private func shapePath(from start: CGPoint, to end: CGPoint, shape: AnnotationShape) -> UIBezierPath {
        let path = UIBezierPath()
        let points = shape.outline(from: start, to: end)
        guard let first = points.first else { return path }
        path.move(to: first)
        points.dropFirst().forEach { path.addLine(to: $0) }
        return path
    }

    private func shapeStroke(from start: CGPoint, to end: CGPoint, preset: AnnotationPreset) -> PKStroke {
        let outline = preset.shape.outline(from: start, to: end)
        let last = max(1, outline.count - 1)
        let points = outline.enumerated().map { index, location -> PKStrokePoint in
            let t = CGFloat(index) / CGFloat(last)
            let taper = preset.shape.isTapered ? 0.55 + 0.45 * sin(.pi * t) : 1
            let width = max(0.8, preset.width * 1.6 * taper)
            return PKStrokePoint(
                location: location, timeOffset: TimeInterval(index) * 0.01,
                size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(.pen, color: preset.shapeColour.uiColor), path: path)
    }
}

func withoutAnimation(_ changes: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    changes()
    CATransaction.commit()
}

