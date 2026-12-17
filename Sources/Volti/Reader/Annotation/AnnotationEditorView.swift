import PencilKit
import UIKit

/// Live editing surface laid over one page slot: a PencilKit canvas for ink plus a touch layer for
/// stamps, text and shapes. Geometry is converted to page space before it reaches the model.
@MainActor
final class AnnotationEditorView: UIView, PKCanvasViewDelegate {
    private let model: AnnotationModel
    private let renderer: PageRenderer
    private var staffTask: Task<Void, Never>?
    private var staffIndex: StaffPlacement?
    let page: Int
    let layerID: Int64
    private let canvas = BrushCanvas()
    // PencilKit can change the canvas before its delegate publishes to the model.
    private var publishedDrawing = PKDrawing()
    private lazy var pencilHover = PencilHover(model: model, canvas: canvas)
    private let imageLayer = CALayer()
    private var shownImage: CGImage?
    private let imageMask = ImageMaskLayer()
    private let eraseTracker = StrokeTracker()
    private var erasePath: CGMutablePath?
    private var selection: LiftedSelection?
    private var lassoPoints: [CGPoint] = []
    private var dragStartOffset: CGPoint?
    private let selectionLayer = CALayer()
    private(set) var liftedStampIDs = Set<Int64>()
    private let liftedPixelsLayer = CALayer()
    private let liftedStrokesLayer = CALayer()
    private let lassoOutline = CAShapeLayer()
    private var lassoPopup: LassoPopupView?
    private let pasteOutline = CAShapeLayer()
    private let floatingCopyUndoTarget = NSObject()
    private var pageImage: UIImage?
    private var pendingPDFAction: LassoPopupView.Action?

    private let touchLayer = UIView()
    private let shapePreview = CAShapeLayer()
    weak var ruler: AnnotationRuler?
    private let ruledPen = StrokeTracker()
    private let fingerPen = StrokeTracker()
    private var variation = VariableWidth.off
    private var fingerStroke: FingerStroke?
    private var fingerOutline = CGMutablePath()
    private var guide: RulerGeometry.Stroke?
    private var guidedPoints: [CGPoint] = []
    private var isLoading = false
    private var undoObservers: [NSObjectProtocol] = []
    var presentTextPopover: (AnnotationTextBox.Action, AnnotationMark, CGRect) -> Void = { _, _, _ in }

    private var textBoxes: [Int64: AnnotationTextBox] = [:]
    private weak var activeTextBox: AnnotationTextBox?
    var isEditingText: Bool { activeTextBox != nil }

    private var toView: CGAffineTransform { AnnotationRenderer.pageToView(bounds.size) }
    private var toPage: CGAffineTransform { toView.inverted() }

    init(frame: CGRect, model: AnnotationModel, renderer: PageRenderer,
         page: Int, layerID: Int64, pageImage: UIImage? = nil) {
        self.renderer = renderer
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
        let pan = AnnotationPan(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        touchLayer.addGestureRecognizer(pan)
        ruledPen.onBegan = { [weak self] in self?.startRuledStroke(at: $0) }
        ruledPen.onMoved = { [weak self] in self?.addRuledSamples($0) }
        ruledPen.onEnded = { [weak self] in self?.finishRuledStroke() }
        ruledPen.onCancelled = { [weak self] in self?.cancelRuledStroke() }
        touchLayer.addGestureRecognizer(ruledPen)
        addSubview(touchLayer)

        eraseTracker.onBegan = { [weak self] in self?.beginErasing(at: $0) }
        eraseTracker.onMoved = { [weak self] in self?.continueErasing(through: $0) }
        eraseTracker.onEnded = { [weak self] in self?.finishErasing() }
        eraseTracker.onCancelled = { [weak self] in self?.cancelErasing() }
        canvas.addGestureRecognizer(eraseTracker)

        fingerPen.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerPen.onSamples = { [weak self] in self?.addFingerSamples($0) }
        fingerPen.onEnded = { [weak self] in self?.finishFingerStroke() }
        fingerPen.onCancelled = { [weak self] in self?.cancelFingerStroke() }
        canvas.addGestureRecognizer(fingerPen)

        touchLayer.layer.addSublayer(shapePreview)

        pasteOutline.fillColor = nil
        pasteOutline.strokeColor = UIColor.black.withAlphaComponent(0.32).cgColor
        pasteOutline.lineWidth = 2.5
        touchLayer.layer.addSublayer(pasteOutline)
        lassoOutline.fillColor = nil
        lassoOutline.strokeColor = UIColor.systemGray.cgColor
        lassoOutline.lineWidth = 2
        lassoOutline.lineCap = .round
        lassoOutline.lineDashPattern = [4, 10]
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
            staffTask?.cancel()
            staffTask = nil
            cancelFingerStroke()
            cancelRuledStroke()
            finishInlineEdit()
            commitSelection()
            undoObservers.forEach(NotificationCenter.default.removeObserver)
            undoObservers = []
            return
        }
        prepareStaffPlacement()
        model.undoManager = canvas.undoManager
        model.reloadLiveDrawing = { [weak self] in self?.loadDrawing() }
        model.liveEditsAreSettled = { [weak self] in self?.liveEditsAreSettled == true }
        model.commitLiveEdits = { [weak self] in
            self?.finishFingerStroke()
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
                    self?.pendingInk = nil
                    self?.cancelFingerStroke()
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

    private var liveEditsAreSettled: Bool {
        let gesture = canvas.drawingGestureRecognizer.state
        guard window != nil, model.editingPage == page, model.activeLayerID == layerID,
              !isLoading, gesture != .began, gesture != .changed, pendingInk == nil,
              erasePath == nil, guide == nil, fingerStroke == nil, shapePreview.path == nil, pendingPDFAction == nil,
              dragStartOffset == nil, selection?.hasChanges != true,
              !textBoxes.values.contains(where: { $0.hasPendingEdit }) else { return false }
        // An unchanged lasso temporarily removes its strokes from the canvas.
        return (selection?.originalDrawing ?? canvas.drawing) == publishedDrawing
    }

    func loadDrawing() {
        setDrawingSilently(model.drawing(layerID: layerID, page: page).transformed(using: toView))
        publishedDrawing = canvas.drawing
    }

    func reloadImage() {
        updateTextBoxes()
        guard erasePath == nil, selection == nil else { return }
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

    private var lassoOutlinePoints: [CGPoint] {
        guard model.lassoShape == .rectangle, let first = lassoPoints.first, let last = lassoPoints.last else { return lassoPoints }
        return [first, CGPoint(x: last.x, y: first.y), last, CGPoint(x: first.x, y: last.y)]
    }

    /// Precompute against the same physical sheet while the shapes picker is
    /// open. A page turn replaces this editor and cancels outstanding work.
    private func prepareStaffPlacement() {
        guard window != nil, staffTask == nil, staffIndex == nil,
              let preset = model.selectedPreset, preset.kind == .arc, preset.smartPlacement else { return }
        staffTask = Task { [weak self, renderer, page] in
            let index = await renderer.staffPlacement(physical: page)
            guard !Task.isCancelled, let self, self.window != nil, self.model.isEditing,
                  self.model.editingPage == page, self.model.activeLayerID == self.layerID else { return }
            self.staffIndex = index
            self.staffTask = nil
        }
    }

    func applyTool() {
        pencilHover.hide()
        removeLassoPopup()
        guard commitSelection() else { return }
        cancelFingerStroke()
        cancelRuledStroke()
        prepareStaffPlacement()
        variation = .off
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let all = [pencil, NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        eraseTracker.allowedTouchTypes = model.pencilOnly ? [pencil] : all
        for gesture in touchLayer.gestureRecognizers ?? [] {
            if gesture is UILongPressGestureRecognizer { gesture.isEnabled = model.tool == .lasso }
            gesture.allowedTouchTypes = model.pencilOnly && model.selectedPreset != nil ? [pencil] : all
        }
        let usesTouchLayer: Bool
        var useGuide = false
        switch model.tool {
        case .eraser:
            canvas.tool = PKEraserTool(.bitmap, width: model.eraserWidth)
            usesTouchLayer = false
        case .lasso, .text:
            // Both lasso shapes clip ink at the outline, including on ink-only layers.
            usesTouchLayer = true
        case .preset:
            guard let preset = model.selectedPreset else { return }
            switch preset.kind {
            case .pen, .highlighter:
                // PencilKit's native pen handles pressure and tilt together.
                let setting = UserDefaults.standard.string(forKey: SettingsKeys.variableWidth)
                variation = setting.flatMap(VariableWidth.init(rawValue:)) ?? .low
                let variable = preset.kind == .pen && variation != .off
                    && (PencilPreferences.enabled(PencilPreferences.pressure) || PencilPreferences.enabled(PencilPreferences.tilt))
                canvas.setBrush(color: preset.colour.uiColor, diameter: preset.width, variable: variable)
                useGuide = model.isRulerActive
                usesTouchLayer = useGuide
            case .arc, .stamp:
                usesTouchLayer = true
            }
        }
        canvas.layer.compositingFilter = canvas.tool is PKInkingTool && model.selectedPreset?.overlay == true ? "multiplyBlendMode" : nil
        touchLayer.isUserInteractionEnabled = usesTouchLayer
        canvas.isUserInteractionEnabled = !usesTouchLayer
        fingerPen.isEnabled = !usesTouchLayer && !model.pencilOnly && variation != .off
        canvas.setInput(pencilOnly: model.pencilOnly, customFingerInk: fingerPen.isEnabled)
        eraseTracker.isEnabled = model.tool == .eraser
        ruledPen.isEnabled = useGuide
        updateTextBoxes()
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
        model.didErase(on: page, layerID: layerID)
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

    // PencilKit undo targets the original strokes. Replacing canvas.drawing
    // to encode overlay blending breaks that history. Track only mismatches
    // for this editor, including across undo/redo and masked lasso fragments.
    private struct StrokeKey: Hashable {
        let date: Date
        let seed: UInt64

        init(_ stroke: PKStroke) {
            date = stroke.path.creationDate
            seed = UInt64(stroke.randomSeed)
        }
    }

    private var inkOverrides: [StrokeKey: PKInk.InkType] = [:]
    private var pendingInk: (start: Int, type: PKInk.InkType)?

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        pendingInk = canvasView.tool is PKInkingTool
            ? (canvasView.drawing.strokes.count, model.selectedPreset?.overlay == true ? .monoline : .pen)
            : nil
    }

    private func persistedStrokes(_ strokes: [PKStroke]) -> [PKStroke] {
        guard !inkOverrides.isEmpty else { return strokes }
        var result = strokes
        for (index, stroke) in strokes.enumerated() {
            if let type = inkOverrides[StrokeKey(stroke)], stroke.ink.inkType != type {
                result[index].ink = PKInk(type, color: stroke.ink.color)
            }
        }
        return result
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isLoading, model.isEditing, model.editingPage == page, model.activeLayerID == layerID else { return }
        // A failed paste can still float over an active pen. Unlike a lifted
        // original it hides no strokes, so keep edits underneath it for retry.
        if let selection, !selection.isCopy || model.tool == .lasso { return }
        publishedDrawing = canvasView.drawing
        var drawing = publishedDrawing
        selection?.originalDrawing = drawing
        if let pendingInk, drawing.strokes.count > pendingInk.start {
            self.pendingInk = nil
            for stroke in drawing.strokes.dropFirst(pendingInk.start) where stroke.ink.inkType != pendingInk.type {
                inkOverrides[StrokeKey(stroke)] = pendingInk.type
            }
        }
        if !inkOverrides.isEmpty { drawing.strokes = persistedStrokes(drawing.strokes) }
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
        pendingInk = nil
        isLoading = true
        canvas.drawing = drawing
        isLoading = false
    }

    // MARK: Lasso

    private func handleLassoPan(_ recognizer: AnnotationPan) {
        let location = recognizer.location(in: self)
        guard let origin = recognizer.origin else { return }
        let start = touchLayer.convert(origin, to: self)
        // The outline includes touch-down. Moving a lifted object starts
        // when UIKit recognises the drag, avoiding a jump on small taps.
        let translation = recognizer.translation(in: self)
        switch recognizer.state {
        case .began:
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
                moveSelection(by: translation)
                dragStartOffset = nil
            } else if !lassoPoints.isEmpty {
                if lassoPoints.last != location { lassoPoints.append(location) }
                liftSelection()
            }
        default:
            if dragStartOffset != nil {
                moveSelection(by: .zero)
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
        guard let start = dragStartOffset, var lifted = selection else { return }
        lifted.offset = CGPoint(x: start.x + translation.x, y: start.y + translation.y)
        // Apply the same movement threshold to mark anchors, ink and pixels.
        let offset = lifted.hasChanges ? lifted.offset : .zero
        guard selection?.offset != offset else { return }
        selection?.offset = offset
        moveText(in: lifted, by: offset, preview: true)
        withoutAnimation { selectionLayer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y)) }
    }

    /// Text remains independent of an ink selection. On the PDF layer the
    /// editor also moves text boxes, whose anchors live in page coordinates.
    private func moveText(in lifted: LiftedSelection, by offset: CGPoint, preview: Bool) {
        let delta = offset.applying(toPage)
        for mark in lifted.marks where mark.kind == .text {
            let origin = CGPoint(x: mark.x, y: mark.y)
            let point = CGPoint(x: origin.x + delta.x, y: origin.y + delta.y)
            if preview { model.previewMove(mark, to: point) }
            else { model.moveMark(mark, from: origin, to: point) }
        }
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
        let (strokes, remainingStrokes) = LassoInk.partition(original.strokes, in: outline)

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
        // Even an empty selection has a movable outline and a menu.
        let pdfLayer = model.isEditingPDFLayer
        let marks = model.marks(layerID: layerID, page: page).filter {
            (pdfLayer || $0.kind == .stamp) && outline.contains(CGPoint(x: $0.x, y: $0.y).applying(toView))
        }

        if !strokes.isEmpty {
            var remaining = original
            remaining.strokes = remainingStrokes
            setDrawingSilently(remaining)
        }
        let lifted = LiftedSelection(
            pageWidth: bounds.width, outline: outline, originalDrawing: original,
            strokes: persistedStrokes(strokes),
            pixels: pixels, pixelOutline: pixelOutline, pixelRect: pixelRect,
            pixelsPerPoint: CGFloat(shownImage?.width ?? 1) / max(1, bounds.width), marks: marks)
        selection = lifted
        liftedStampIDs = Set(marks.compactMap { $0.kind == .stamp ? $0.id : nil })
        if !liftedStampIDs.isEmpty { model.onContentChange() }
        showSelection(lifted)
    }

    private func showSelection(_ lifted: LiftedSelection) {
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let (strokeImage, strokeRect) = lifted.preview(transform: toView, scale: scale)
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
        if y + popup.bounds.height > bounds.maxY - 10 { y = rect.minY - popup.bounds.height - 18 }
        let x = max(10, min(rect.midX - popup.bounds.width / 2, bounds.maxX - popup.bounds.width - 10))
        popup.frame.origin = CGPoint(x: x, y: max(10, y))
        if popup !== lassoPopup {
            addSubview(popup)
            lassoPopup = popup
        }
    }

    private func showLassoPopup() {
        removeLassoPopup()
        guard let lifted = selection else { return }
        let popup = LassoPopupView(pasteOnly: false)
        let palette = lifted.palette
        popup.adjustment = lifted.adjustment ?? palette.initial
        popup.onAction = { [weak self] in self?.lassoAction($0) }
        popup.onResize = { [weak self, weak popup] in
            guard let self, let popup, popup === lassoPopup, let selection else { return }
            placePopup(popup, below: selection.bounds)
        }
        popup.onAdjust = { [weak self, weak popup] colour in
            let adjustment = palette.adjustment(for: colour)
            guard let self, let popup, popup === lassoPopup, selection?.adjustment != adjustment else { return }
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
            } else if lifted.strokes.isEmpty && lifted.pixels == nil && lifted.marks.isEmpty {
                // Never replace a valid clipboard or register an empty paste.
                if action == .cut { clearSelection() } else { removeLassoPopup() }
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
            discardLiftedInk(selection)
            hideSelection()
            show(edited)
        }
        model.lassoClipboard = clip
        removeLassoPopup()
    }

    /// Drops the lifted strokes and pixels for good, as one undo step.
    @discardableResult
    private func clearSelection() -> Bool {
        guard let lifted = selection, stampsAreCurrent(lifted) else { return false }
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
        discardLiftedInk(lifted)
        if !lifted.isCopy {
            moveText(in: lifted, by: .zero, preview: true)
            for mark in lifted.marks { model.deleteMark(mark) }
        }
        hideSelection()
        if let edited { show(edited) }
        return true
    }

    /// Both regular and PDF cuts keep the exact remainder already shown on the canvas.
    private func discardLiftedInk(_ lifted: LiftedSelection) {
        selection = nil
        dragStartOffset = nil
        if !lifted.strokes.isEmpty, !lifted.isCopy {
            replaceDrawing(canvas.drawing, undoingTo: lifted.originalDrawing)
        }
    }

    private func beginCopy(_ copy: LiftedSelection) {
        var copy = copy
        copy.originalDrawing = canvas.drawing
        if shownImage == nil { show(model.decodedImage(layerID: layerID, page: page)) }
        selection = copy
        // Redo can run after switching tools. Land the copy just as switching
        // away from the lasso would, using the landed edit's own undo actions.
        if model.tool != .lasso, commitSelection() { return }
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
        if !liftedStampIDs.isEmpty {
            liftedStampIDs.removeAll()
            model.onContentChange()
        }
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

    private func stampsAreCurrent(_ lifted: LiftedSelection) -> Bool {
        guard !lifted.isCopy, !liftedStampIDs.isEmpty else { return true }
        let current = model.marks(layerID: layerID, page: page).filter { $0.id.map(liftedStampIDs.contains) == true }
        guard current == lifted.marks.filter({ $0.kind == .stamp }) else {
            model.onError("The selected stamps have changed. Select them again.")
            cancelSelection()
            return false
        }
        return true
    }

    /// Drops the selection where it was moved to, as one undo step for its strokes and pixels.
    @discardableResult
    private func commitSelection() -> Bool {
        guard let lifted = selection else { return true }
        guard stampsAreCurrent(lifted) else { return false }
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
        if offset != .zero { moveText(in: lifted, by: offset, preview: false) }
        if moved && !lifted.marks.isEmpty {
            let delta = offset.applying(toPage)
            model.placeStamps(lifted.shownStamps, delta: delta, copying: lifted.isCopy, layerID: layerID, page: page)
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
        moveText(in: lifted, by: .zero, preview: true)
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
        let location = recognizer.location(in: self)
        switch model.tool {
        case .text:
            if isEditingText {
                finishInlineEdit()
                return
            }
            // Only the text boxes intercept taps. A stamp underneath remains intact.
            guard let mark = model.addMark(kind: .text, content: "", at: location.applying(toPage), size: TextStyleDefaults.size,
                                           colour: TextStyleDefaults.colour), let id = mark.id,
                  let box = textBoxes[id] else { return }
            handleTextAction(.edit, in: box)
        case .preset:
            guard let preset = model.selectedPreset, preset.kind == .stamp else { return }
            let p = ruler?.aligned(location, in: self, stampDiameter: preset.stampWidth * toView.a) ?? location
            model.addMark(kind: .stamp, content: preset.stamp, at: p.applying(toPage), size: preset.stampWidth,
                          colour: preset.colour, tinted: preset.stampTint != nil)
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: AnnotationPan) {
        guard !ruledPen.isEnabled else { return }
        if model.tool == .lasso {
            handleLassoPan(recognizer)
            return
        }
        let finished = recognizer.state == .ended
        if finished || recognizer.state == .cancelled || recognizer.state == .failed {
            withoutAnimation { shapePreview.path = nil }
        }
        guard recognizer.state == .began || recognizer.state == .changed || finished,
              let preset = model.selectedPreset, preset.kind == .arc, bounds.width > 0 else { return }
        guard let origin = recognizer.origin else { return }
        func endpoint(_ location: CGPoint) -> CGPoint {
            (ruler?.aligned(location, in: self) ?? location).applying(toPage)
        }
        let location = recognizer.location(in: self)
        let start = touchLayer.convert(origin, to: self)
        guard !finished || (hypot(location.x - start.x, location.y - start.y) > 8 &&
            model.isEditing && model.editingPage == page && model.activeLayerID == layerID) else { return }
        let from = endpoint(start), to = endpoint(location)
        let ink = PKInk(.pen, color: preset.shapeColour.uiColor)
        if preset.fillsShape {
            guard let fill = ShapeFill(shape: preset.shape, from: from, to: to) else {
                withoutAnimation { shapePreview.path = nil }
                return
            }
            if finished {
                let placement = CGAffineTransform(translationX: fill.bounds.minX, y: fill.bounds.minY)
                    .scaledBy(x: fill.scale, y: fill.scale).concatenating(toView)
                let path = strokePath(fill.centreLine, diameter: ShapeFill.diameter)
                let mask = UIBezierPath(cgPath: fill.kind.path(in: fill.localBounds))
                let stroke = PKStroke(ink: ink, path: path, transform: placement, mask: mask,
                                      randomSeed: fill.kind.rawValue)
                append([stroke])
            } else {
                preview(fill.kind.path(in: fill.bounds.applying(toView)), colour: preset.shapeColour)
            }
            return
        }
        let staves = preset.shape == .repeatBar && preset.smartPlacement
            ? (staffIndex?.lookup(from: from, to: to) ?? []) : []
        let strokes = preset.shape.strokes(from: from, to: to, diameter: preset.width,
                                           staffLines: preset.staffLines, repeatStaves: staves)
        if finished {
            append(strokes.map { stroke in
                PKStroke(ink: ink, path: strokePath(stroke.points, diameter: stroke.diameter), transform: toView)
            })
        } else {
            previewStrokes(strokes, colour: preset.shapeColour)
        }
    }

    // MARK: Finger ink

    private func addFingerSamples(_ touches: [UITouch]) {
        guard let first = touches.first, let preset = model.selectedPreset, bounds.width > 0,
              canvas.drawingPolicy == .anyInput, fingerPen.isEnabled else {
            cancelFingerStroke()
            return
        }
        if first.phase == .began {
            fingerStroke = FingerStroke(width: preset.width, variation: variation, start: first.timestamp)
        }
        guard fingerStroke != nil else { return }
        let inverse = toPage, transform = toView
        for touch in touches {
            let point = touch.location(in: self)
            let previous = fingerStroke?.samples.last
            fingerStroke?.add(point.applying(inverse), at: touch.timestamp)
            guard let last = fingerStroke?.samples.last, last.time != previous?.time else { continue }
            if let previous {
                let path = CGMutablePath()
                path.move(to: previous.point.applying(transform))
                path.addLine(to: point)
                let diameter = (previous.diameter + last.diameter) * 0.5 * transform.a
                fingerOutline.addPath(path.copy(strokingWithWidth: diameter, lineCap: .round,
                                                lineJoin: .round, miterLimit: 1))
            } else {
                let radius = last.diameter * transform.a / 2
                fingerOutline.addEllipse(in: CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius))
            }
        }
        preview(fingerOutline, colour: preset.colour)
    }

    private func cancelFingerStroke() {
        guard fingerStroke != nil else { return }
        fingerStroke = nil
        fingerOutline = CGMutablePath()
        withoutAnimation { shapePreview.path = nil }
    }

    private func finishFingerStroke() {
        guard fingerStroke != nil else { return }
        fingerStroke?.finish()
        let samples = fingerStroke?.samples ?? []
        cancelFingerStroke()
        guard !samples.isEmpty, let preset = model.selectedPreset, window != nil, !isHidden,
              model.isEditing, model.editingPage == page, model.activeLayerID == layerID else { return }
        let points = samples.map { strokePoint($0.point, time: $0.time, diameter: $0.diameter) }
        appendInk(PKStrokePath(controlPoints: points, creationDate: Date()), preset: preset)
    }

    // MARK: Ruled ink

    private func startRuledStroke(at point: CGPoint) {
        guard let ruler, let preset = model.selectedPreset, bounds.width > 0 else { return }
        guide = ruler.stroke(from: point, diameter: preset.width * toView.a, in: self)
        addRuledSamples([point])
    }

    private func addRuledSamples(_ samples: [CGPoint]) {
        guard let ruler, let guide, let preset = model.selectedPreset else { return }
        for sample in samples {
            guard let screenPoint = guide.point(ruler.convert(sample, from: self)) else { continue }
            let p = ruler.convert(screenPoint, to: self).applying(toPage)
            if guidedPoints.last != p { guidedPoints.append(p) }
        }
        previewStrokes([ShapeStroke(points: guidedPoints, diameter: preset.width)], colour: preset.colour)
    }

    private func cancelRuledStroke() {
        guard guide != nil else { return }
        guide = nil
        guidedPoints.removeAll(keepingCapacity: true)
        withoutAnimation { shapePreview.path = nil }
    }

    private func finishRuledStroke() {
        defer { cancelRuledStroke() }
        guard guide != nil, !guidedPoints.isEmpty, let preset = model.selectedPreset, !isHidden,
              model.isEditing, model.editingPage == page, model.activeLayerID == layerID else { return }
        appendInk(strokePath(guidedPoints, diameter: preset.width), preset: preset)
    }

    private func appendInk(_ path: PKStrokePath, preset: AnnotationPreset) {
        let ink = PKInk(preset.overlay ? .monoline : .pen, color: preset.colour.uiColor)
        append([PKStroke(ink: ink, path: path, transform: toView)])
    }

    private func previewStrokes(_ strokes: [ShapeStroke], colour: RGBA) {
        let path = CGMutablePath()
        for stroke in strokes {
            let line = CGMutablePath()
            line.addLines(between: stroke.points, transform: toView)
            path.addPath(line.copy(strokingWithWidth: stroke.diameter * toView.a,
                                   lineCap: .round, lineJoin: .round, miterLimit: 1))
        }
        preview(path, colour: colour)
    }

    private func preview(_ path: CGPath, colour: RGBA) {
        withoutAnimation {
            shapePreview.fillColor = colour.uiColor.cgColor
            shapePreview.path = path
        }
    }

    private func strokePoint(_ location: CGPoint, time: TimeInterval, diameter: CGFloat) -> PKStrokePoint {
        let size = BrushSize.pointSize(forDiameter: diameter)
        return PKStrokePoint(location: location, timeOffset: time,
                             size: CGSize(width: size, height: size), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
    }

    private func strokePath(_ outline: [CGPoint], diameter: CGFloat) -> PKStrokePath {
        let points = outline.enumerated().map { index, location in
            strokePoint(location, time: TimeInterval(index) * 0.01, diameter: diameter)
        }
        return PKStrokePath(controlPoints: points, creationDate: Date())
    }

    // A multi-part figure enters the drawing and its undo history in one operation.
    private func append(_ strokes: [PKStroke]) {
        guard !strokes.isEmpty else { return }
        var drawing = canvas.drawing
        drawing.strokes.append(contentsOf: strokes)
        replaceDrawing(drawing)
    }
}

func withoutAnimation(_ changes: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    changes()
    CATransaction.commit()
}

