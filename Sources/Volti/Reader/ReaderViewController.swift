import Metal
import UIKit
import SwiftUI

@MainActor
final class ReaderViewController: UIViewController, UIGestureRecognizerDelegate {
    private static let zoomedTapDelay: Duration = .milliseconds(280)
    private static let doubleTapWindow: TimeInterval = 0.5
    private static let maximumPixelEdge: CGFloat = 4096
    private var flapPreparation: DispatchWorkItem?
    private var preparedPrevious: (position: ReadingPosition, canvas: PageCanvas)?
    private static let curlCornerWidth: CGFloat = 140
    private static let curlCornerFraction: CGFloat = 0.3

    private let model: ReaderModel
    private let renderer: PageRenderer
    private var options: ViewingOptions
    private let host = UIView()
    private let sepiaOverlay = UIView()
    private var canvas: PageCanvas?
    private var renderToken = RenderToken()
    private var position: ReadingPosition
    private var laidOutSize: CGSize = .zero
    private var pendingTap: Task<Void, Never>?
    private var suppressTapsUntil: TimeInterval = 0
    private var lastCentreToggle: TimeInterval = -.infinity
    private var readerGestures: [UIGestureRecognizer] = []
    private var reservesTitleBar = false
    private var resizeGhost: PageCanvas?
    private var curlTurn: (view: PageCurlView, settle: () -> Void)?
    private var draggedCurl: (direction: TurnDirection, returnTo: ReadingPosition)?
    private lazy var curlPan = UIPanGestureRecognizer(target: self, action: #selector(handleCurlPan(_:)))
    private var editor: AnnotationEditorView?
    private var annotations: AnnotationModel? { model.annotations }

    init(model: ReaderModel, renderer: PageRenderer, options: ViewingOptions) {
        self.model = model
        self.renderer = renderer
        self.options = options
        position = ReadingPosition(page: min(model.currentPage, renderer.pageCount - 1), half: model.isHalfStep)
        super.init(nibName: nil, bundle: nil)
        model.jump = { [weak self] in self?.go(to: $0) }
        model.onLinksChange = { [weak self] in
            guard let self, let canvas = self.canvas else { return }
            self.preparedPrevious = nil
            self.showLinks(on: canvas)
        }
        model.onButtonsChange = model.onLinksChange
        model.arrive = { [weak self] page, x, y in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard let self, let canvas = self.canvas else { return }
                canvas.flashArrival(page: page, x: x, y: y, frames: canvas.pages.map(self.renderer.frame(of:)))
            }
        }
        model.onCropsChange = { [weak self] in
            guard let self, self.laidOutSize != .zero else { return }
            self.preparedPrevious = nil
            self.position.page = min(self.model.currentPage, self.renderer.pageCount - 1)
            self.show(self.position, direction: nil)
        }
        model.autoturn = { [weak self] event in
            guard let self else { return }
            switch event {
            case .halfway:
                if self.layout(half: false).scrollsPages { self.canvas?.scrollToBottom(animated: true) }
            case .advance:
                self.advance()
            }
        }
        model.turn = { [weak self] in self?.turn($0) }
        #if VOLTI_REMOTE
        model.remoteCanvas = { [weak self] in self?.canvas }
        #endif
        model.tap = { [weak self] in self?.handleTap(atFraction: $0) }
        model.doubleTap = { [weak self] in self?.handleDoubleTap(atFraction: $0) }
        model.swipe = { [weak self] in self?.handleSwipe($0) }
        model.reclaimKeyboardFocus = { [weak self] in self?.becomeFirstResponder() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.reader.backdropUIColor
        host.frame = view.bounds
        host.clipsToBounds = true
        view.addSubview(host)
        sepiaOverlay.backgroundColor = UIColor(Theme.reader.sepia)
        sepiaOverlay.layer.compositingFilter = "multiplyBlendMode"
        sepiaOverlay.isUserInteractionEnabled = false
        sepiaOverlay.isHidden = !options.sepia
        sepiaOverlay.frame = view.bounds
        sepiaOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(sepiaOverlay)
        installGestures()
        PageCurlPipeline.warmUp()
        annotations?.onContentChange = { [weak self] in self?.refreshAnnotations() }
        annotations?.onSessionChange = { [weak self] in self?.syncAnnotationSession() }
        annotations?.onToolChange = { [weak self] in self?.editor?.applyTool() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(reclaimFocus), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refit(animated: false)
    }

    func apply(reservesTitleBar reserves: Bool, animated: Bool) {
        guard reserves != reservesTitleBar else { return }
        reservesTitleBar = reserves
        guard isViewLoaded, laidOutSize != .zero else { return }
        refit(animated: animated && annotations?.isEditing != true)
    }

    private var safeAreaInsets: UIEdgeInsets { view.window?.safeAreaInsets ?? view.safeAreaInsets }

    private var pageScrollsVertically: Bool { canvas?.geometry.scrollsVertically == true }

    private var contentInsets: UIEdgeInsets {
        let portraitFit = view.bounds.width <= view.bounds.height && !options.halfPageTurns
        let pageTop = portraitFit ? safeAreaInsets.top : 0
        if let annotations, annotations.isEditing {
            let bar = AnnotationToolbarMetrics.height
            return annotations.barAtBottom
                ? UIEdgeInsets(top: pageTop, left: 0, bottom: safeAreaInsets.bottom + bar, right: 0)
                : UIEdgeInsets(top: portraitFit || pageScrollsVertically ? pageTop : safeAreaInsets.top + bar, left: 0, bottom: 0, right: 0)
        }
        guard reservesTitleBar else { return UIEdgeInsets(top: pageTop, left: 0, bottom: 0, right: 0) }
        let padsPageTop = view.bounds.width > view.bounds.height && (options.landscapeScroll || options.twoUp)
        let top = safeAreaInsets.top + TitleBarMetrics.readerClearance - (padsPageTop ? SpreadLayout.landscapeScrollTopPad : 0)
        return UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
    }

    private func refit(animated: Bool) {
        let frame = view.bounds.inset(by: contentInsets)
        guard frame.size != laidOutSize || host.frame != frame, frame.width > 0, frame.height > 0 else { return }
        let old = canvas
        let oldFrame = host.frame
        let wasAtBottom = old?.isAtBottom == true && old?.geometry.scrollsVertically == true && (old?.maxOffsetY ?? 0) > 1
        host.frame = frame
        laidOutSize = frame.size
        show(position, direction: nil, anchor: wasAtBottom ? .bottom : .top)
        guard let old, let canvas, old !== canvas else { return }
        carryScroll(from: old, framed: oldFrame, to: canvas)
        if animated { morph(old, framed: oldFrame, into: canvas) }
    }

    private func carryScroll(from old: PageCanvas, framed oldFrame: CGRect, to new: PageCanvas) {
        let midScroll = new.geometry.scrollsVertically && !old.isAtTop && !old.isAtBottom
        guard old.isZoomed || midScroll else { return }
        if old.isZoomed { new.setZoomScale(old.zoomScale, animated: false) }
        let scale = new.geometry.content.width / max(1, old.geometry.content.width)
        let shift = CGPoint(x: oldFrame.minX - host.frame.minX, y: oldFrame.minY - host.frame.minY)
        new.panTo(CGPoint(x: old.contentOffset.x * scale - shift.x, y: old.contentOffset.y * scale - shift.y))
        if old.isZoomed { populate(new, zoom: new.zoomScale) }
    }

    private func pageRect(of target: PageCanvas) -> CGRect {
        target.slots.map { $0.convert($0.bounds, to: host) }.reduce(CGRect.null) { $0.union($1) }
    }

    private func morph(_ ghost: PageCanvas, framed oldFrame: CGRect, into target: PageCanvas) {
        ghost.frame = oldFrame.offsetBy(dx: -host.frame.minX, dy: -host.frame.minY)
        host.addSubview(ghost)
        target.isHidden = true
        resizeGhost = ghost
        let from = pageRect(of: ghost)
        let to = pageRect(of: target)
        guard !from.isEmpty, !to.isEmpty else { return settleResize() }
        let scale = to.width / from.width
        let centre = ghost.center
        let destination = CGPoint(
            x: to.midX - scale * (from.midX - centre.x),
            y: to.midY - scale * (from.midY - centre.y))
        host.clipsToBounds = false
        UIView.animate(withDuration: Motion.chromeDuration, delay: 0, options: [Motion.chromeCurve]) {
            ghost.center = destination
            ghost.transform = CGAffineTransform(scaleX: scale, y: scale)
        } completion: { [weak self] _ in
            self?.host.clipsToBounds = true
            self?.revealWhenSharp(target, replacing: ghost)
        }
    }

    private func revealWhenSharp(_ target: PageCanvas, replacing ghost: PageCanvas, attempts: Int = 20) {
        guard ghost === resizeGhost else { return }
        let sharp = zip(target.slots, target.pages).allSatisfy { slot, page in
            renderer.cachedImage(index: page, pixelSize: pixelSize(slot.bounds.size, zoom: target.zoomScale)) != nil
        }
        guard sharp || attempts == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                self?.revealWhenSharp(target, replacing: ghost, attempts: attempts - 1)
            }
            return
        }
        settleResize()
    }

    private func settleResize() {
        resizeGhost?.removeFromSuperview()
        resizeGhost = nil
        host.clipsToBounds = true
        canvas?.isHidden = false
    }

    func apply(options newOptions: ViewingOptions) {
        guard newOptions != options else { return }
        options = newOptions
        sepiaOverlay.isHidden = !options.sepia
        guard laidOutSize != .zero else { return }
        show(position, direction: nil)
    }

    // MARK: Layout helpers

    private func layout(half: Bool) -> SpreadLayout {
        var effective = options
        if annotations?.isEditing == true && UserDefaults.standard.bool(forKey: SettingsKeys.exitTwoUp) {
            effective.twoUp = false
        }
        return SpreadLayout(container: host.bounds.size, options: effective, isHalfStep: half, viewport: view.bounds.size)
    }

    private var rules: PagingRules { layout(half: false).rules(pageCount: renderer.pageCount) }

    private func geometry(for position: ReadingPosition, anchor: ScrollAnchor = .top) -> (pages: [Int], geometry: SpreadGeometry) {
        let pages = rules.spreadPages(at: position)
        return (pages, layout(half: position.half).geometry(aspects: pages.map(renderer.aspect(of:)), anchor: anchor))
    }

    private func pixelSize(_ size: CGSize, zoom: CGFloat = 1) -> CGSize {
        let scale = view.window?.screen.scale ?? traitCollection.displayScale
        var width = size.width * scale * zoom
        var height = size.height * scale * zoom
        let longest = max(width, height)
        if longest > Self.maximumPixelEdge {
            let ratio = Self.maximumPixelEdge / longest
            width *= ratio
            height *= ratio
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    // MARK: Paging

    private func show(
        _ requested: ReadingPosition, direction: TurnDirection?, anchor: ScrollAnchor = .top,
        draggedFrom origin: PageCurlView.Origin? = nil
    ) {
        #if VOLTI_REMOTE
        TurnProfiler.shared.begin("\(options.pageTransition) \(position.page + 1)→\(requested.page + 1)")
        #endif
        let target = rules.normalized(requested)
        if let annotations, annotations.isEditing,
           !annotations.moveEditing(to: renderer.physical(of: target.page)) { return }
        position = target

        let spread = geometry(for: target, anchor: anchor)
        model.visiblePageCount = spread.pages.count
        let prepared = direction == .previous ? takePreparedPrevious(target, geometry: spread.geometry) : nil
        preparedPrevious = nil
        let newCanvas = prepared ?? makeCanvas(pages: spread.pages, geometry: spread.geometry)
        renderToken.cancel()
        renderToken = RenderToken()
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap(prepared == nil ? "canvas" : "prepared canvas")
        #endif
        if prepared == nil { populate(newCanvas, zoom: 1) }
        newCanvas.isEditingAnnotations = annotations?.isEditing == true
        transition(to: newCanvas, direction: direction, draggedFrom: origin)
        #if VOLTI_REMOTE
        TurnProfiler.shared.watchAnimation(for: Motion.pageTurnDuration)
        #endif
        model.positionDidChange(target)
        prefetchNeighbours()
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap("after")
        #endif
        if annotations?.isEditing == true { editingPageDidAppear() }
    }

    private func populate(_ target: PageCanvas, zoom: CGFloat) {
        let token = renderToken
        for (slot, page) in zip(target.slots, target.pages) {
            let size = pixelSize(slot.bounds.size, zoom: zoom)
            #if VOLTI_REMOTE
            defer { TurnProfiler.shared.lap("page \(page + 1) image") }
            #endif
            if let cached = renderer.cachedImage(index: page, pixelSize: size) {
                slot.image = cached
                continue
            }
            if slot.image == nil { slot.image = renderer.cachedPreview(index: page) }
            Task { [renderer, weak slot, weak self] in
                if slot?.image == nil {
                    let preview = await renderer.preview(index: page, pixelSize: size, token: token)
                    if slot?.image == nil { slot?.image = preview }
                }
                if let full = await renderer.image(index: page, pixelSize: size, token: token) {
                    slot?.image = full
                    self?.scheduleFlapPreparation()
                }
            }
        }
        showLinks(on: target)
        refreshAnnotations(on: target, zoom: zoom)
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap("annotations")
        #endif
        scheduleFlapPreparation()
    }

    private func showLinks(on target: PageCanvas) {
        guard !options.performanceMode else { return }
        let actions = MarkerActions(
            follow: { [weak model] in model?.follow($0) }, deleteLink: { [weak model] in model?.deleteLink($0) },
            press: { [weak model] in model?.press($0) }, deleteButton: { [weak model] in model?.deleteButton($0) })
        target.setMarkers(links: model.links, buttons: model.buttons, frames: target.pages.map(renderer.frame(of:)),
                          actions: actions, large: options.largeLinks, contextualMenus: options.contextualMenus)
    }

    // MARK: Annotations

    private var screenScale: CGFloat { view.window?.screen.scale ?? traitCollection.displayScale }

    private func refreshAnnotations() {
        preparedPrevious = nil
        guard let canvas else { return }
        refreshAnnotations(on: canvas, zoom: canvas.zoomScale)
    }

    private func refreshAnnotations(on target: PageCanvas, zoom: CGFloat) {
        guard let annotations else { return }
        let scale = min(screenScale * zoom, screenScale * 3)
        for (index, page) in target.pages.enumerated() {
            let overlay = target.annotationSlots[index]
            let frame = renderer.frame(of: page)
            let editorShown = page == position.page
            overlay.image = annotations.overlayImage(frame: frame, size: overlay.bounds.size, scale: scale, ink: .withoutHighlighter, editorShown: editorShown)
            target.highlightSlots[index].image = annotations.overlayImage(frame: frame, size: overlay.bounds.size, scale: scale, ink: .highlighterOnly, editorShown: editorShown)
        }
        if let editor {
            let hidden = annotations.activeLayer?.isVisible == false
            editor.isHidden = hidden
            (editor.superview as? EditingClip)?.setHiddenLayer(hidden) { [weak annotations] in
                annotations?.hiddenLayerWarning = true
            }
            editor.reloadImage()
        }
    }

    private func syncAnnotationSession() {
        let isEditing = annotations?.isEditing == true
        let normal = ReadingPosition(page: position.page)
        if (isEditing && position.half) || (options.twoUp && canvas?.pages != rules.spreadPages(at: normal)) {
            show(normal, direction: nil)
        }
        readerGestures.forEach { $0.isEnabled = !isEditing }
        canvas?.isEditingAnnotations = isEditing
        if !isEditing { removeEditor() }
        if view.bounds.inset(by: contentInsets) != host.frame {
            removeEditor()
            view.setNeedsLayout()
            view.layoutIfNeeded()
        } else if isEditing {
            editingPageDidAppear()
        } else {
            refreshAnnotations()
        }
    }

    private func editingPageDidAppear() {
        guard let annotations, annotations.isEditing else { return }
        rebuildEditor()
    }

    private func removeEditor() {
        (editor?.superview as? EditingClip)?.removeFromSuperview()
        editor?.removeFromSuperview()
        editor = nil
    }

    private func rebuildEditor() {
        removeEditor()
        guard let annotations, let canvas, let layerID = annotations.activeLayerID,
              let slot = canvas.pages.firstIndex(of: position.page) else { return }
        canvas.undoManager?.removeAllActions()
        let frame = renderer.frame(of: position.page)
        let editor = AnnotationEditorView(
            frame: canvas.wholePageFrame(onSlot: slot, crop: frame.region), model: annotations, page: frame.physical, layerID: layerID)
        editor.transform = CGAffineTransform(rotationAngle: frame.angle * .pi / 180)
        editor.presentTextPopover = { [weak self, weak editor] action, mark, rect in
            guard let self, let editor, let annotations = self.annotations else { return }
            let controller: UIViewController
            switch action {
            case .format:
                controller = TextFormatView(mark: mark, annotations: annotations)
            case .layers:
                controller = UIHostingController(rootView: TextLayerPicker(mark: mark, annotations: annotations))
                controller.preferredContentSize = CGSize(width: 376, height: 666)
                controller.overrideUserInterfaceStyle = Theme.panelScheme == .dark ? .dark : .light
            default: return
            }
            controller.modalPresentationStyle = .popover
            if let popover = controller.popoverPresentationController {
                popover.sourceView = editor
                popover.sourceRect = rect
                if action == .layers { popover.permittedArrowDirections = .right }
            }
            self.present(controller, animated: true)
        }
        canvas.addEditingOverlay(editor, onSlot: slot)
        self.editor = editor
        if annotations.isEditingPDFLayer {
            Task { [weak editor, renderer] in
                if let image = await renderer.originalPageImage(physical: frame.physical, width: 2700) {
                    editor?.setPageImage(image)
                }
            }
        }
        refreshAnnotations()
    }

    private func transition(to newCanvas: PageCanvas, direction: TurnDirection?, draggedFrom origin: PageCurlView.Origin?) {
        if resizeGhost != nil { settleResize() }
        draggedCurl = nil
        curlTurn?.settle()
        var old: UIView? = canvas
        var direction = direction
        if old == nil, let incoming = model.incomingTurn {
            model.incomingTurn = nil
            let ghost = UIImageView(image: UIImage(cgImage: incoming.snapshot, scale: screenScale, orientation: .up))
            ghost.frame = host.bounds
            host.addSubview(ghost)
            old = ghost
            direction = incoming.direction
        }
        canvas = newCanvas
        newCanvas.frame = host.bounds
        guard let old, let direction, options.pageTransition != .none else {
            host.addSubview(newCanvas)
            old?.removeFromSuperview()
            return
        }
        let sign: CGFloat = direction == .next ? 1 : -1
        switch options.pageTransition {
        case .stack:
            let distance = host.bounds.width
            let covering = direction == .next ? newCanvas : old
            let revealed = direction == .next ? old : newCanvas
            host.addSubview(newCanvas)
            host.bringSubviewToFront(covering)
            if direction == .next { newCanvas.transform = CGAffineTransform(translationX: distance, y: 0) }
            UIView.animate(withDuration: Motion.pageTurnDuration, delay: 0, options: [Motion.pageTurnCurve]) {
                covering.transform = direction == .next ? .identity : CGAffineTransform(translationX: distance, y: 0)
            } completion: { _ in
                old.removeFromSuperview()
                revealed.transform = .identity
                newCanvas.transform = .identity
            }
        case .slide:
            let distance = host.bounds.width
            newCanvas.transform = CGAffineTransform(translationX: sign * distance, y: 0)
            host.addSubview(newCanvas)
            UIView.animate(withDuration: Motion.pageTurnDuration, delay: 0, options: [Motion.pageTurnCurve]) {
                newCanvas.transform = .identity
                old.transform = CGAffineTransform(translationX: -sign * distance, y: 0)
            } completion: { _ in old.removeFromSuperview() }
        case .curl:
            curl(from: old, to: newCanvas, direction: direction, draggedFrom: origin)
        case .none:
            break
        }
    }

    private func curl(from old: UIView, to newCanvas: PageCanvas, direction: TurnDirection, draggedFrom origin: PageCurlView.Origin?) {
        let flap = direction == .next ? old : newCanvas
        guard let texture = flapTexture(flap), let curlView = PageCurlView(
            frame: host.bounds, texture: texture, scale: screenScale, origin: origin ?? .bottomRight,
            lifted: direction == .previous)
        else {
            host.addSubview(newCanvas)
            old.removeFromSuperview()
            return
        }
        newCanvas.isHidden = direction == .previous
        host.addSubview(newCanvas)
        if direction == .next { old.removeFromSuperview() } else { host.bringSubviewToFront(old) }
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap("texture")
        #endif
        host.addSubview(curlView)
        curlView.render()
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap("first render")
        #endif
        curlTurn = (curlView, { [weak self] in
            curlView.stopAnimating()
            newCanvas.isHidden = false
            old.removeFromSuperview()
            curlView.removeFromSuperview()
            self?.curlTurn = nil
        })
        guard origin == nil else { return }
        curlView.animate(toProgress: direction == .next ? 1 : 0, duration: Motion.pageTurnDuration) { [weak self] in
            self?.curlTurn?.settle()
        }
    }

    private func flapTexture(_ flap: UIView) -> MTLTexture? {
        if let canvas = flap as? PageCanvas, let prepared = canvas.preparedFlap,
           prepared.inputs == FlapInputs(canvas: canvas, scale: screenScale, backdrop: Theme.reader.backdropUIColor) {
            #if VOLTI_REMOTE
            TurnProfiler.shared.lap("prepared flap")
            #endif
            return prepared.texture
        }
        let image = snapshot(flap)
        #if VOLTI_REMOTE
        TurnProfiler.shared.lap("snapshot")
        #endif
        return image.flatMap(PageCurlView.texture(for:))
    }

    private func snapshot(_ target: UIView) -> CGImage? {
        if let canvas = target as? PageCanvas,
           let inputs = FlapInputs(canvas: canvas, scale: screenScale, backdrop: Theme.reader.backdropUIColor) {
            if let composed = inputs.compose() { return composed }
        }
        return layerSnapshot(target)
    }

    /// Composes the current canvas's flap in the background once it has settled, so a forward
    /// curl starts without drawing the page on the main thread.
    private func scheduleFlapPreparation() {
        flapPreparation?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.prepareFlap() }
        flapPreparation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func prepareFlap() {
        if curlTurn != nil {
            scheduleFlapPreparation()  // wait for the curl to finish: composing competes with it
            return
        }
        guard options.pageTransition == .curl, annotations?.isEditing != true, let canvas else { return }
        composeFlap(of: canvas)
        preparePrevious()
    }

    private func composeFlap(of canvas: PageCanvas) {
        guard let inputs = FlapInputs(canvas: canvas, scale: screenScale, backdrop: Theme.reader.backdropUIColor),
              canvas.preparedFlap?.inputs != inputs else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak canvas] in
            guard let image = inputs.compose(), let texture = PageCurlView.texture(for: image) else { return }
            DispatchQueue.main.async { canvas?.preparedFlap = (inputs, texture) }
        }
    }

    /// A backward curl lifts the incoming page, so its canvas is built off screen ahead of time
    /// and its flap composed in the background; the turn then shows that canvas as is.
    private func preparePrevious() {
        guard let canvas, !canvas.isZoomed else { return }
        let scrolls = layout(half: false).scrollsPages
        if scrolls && !canvas.isAtTop { return }
        guard let previous = rules.previous(before: position) else { return }
        let spread = geometry(for: previous, anchor: scrolls ? .bottom : .top)
        if let ready = preparedPrevious, ready.position == previous, ready.canvas.geometry == spread.geometry,
           ready.canvas.bounds.size == host.bounds.size {
            composeFlap(of: ready.canvas)
            return
        }
        let offscreen = makeCanvas(pages: spread.pages, geometry: spread.geometry)
        preparedPrevious = (previous, offscreen)
        populate(offscreen, zoom: 1)
    }

    private func takePreparedPrevious(_ target: ReadingPosition, geometry: SpreadGeometry) -> PageCanvas? {
        guard let ready = preparedPrevious, ready.position == target, ready.canvas.geometry == geometry,
              ready.canvas.bounds.size == host.bounds.size else { return nil }
        return ready.canvas
    }

    private func makeCanvas(pages: [Int], geometry: SpreadGeometry) -> PageCanvas {
        let canvas = PageCanvas(frame: host.bounds, pages: pages, geometry: geometry)
        if options.performanceMode { canvas.pinchGestureRecognizer?.isEnabled = false }
        canvas.onZoomSettled = { [weak self] canvas in self?.populate(canvas, zoom: canvas.zoomScale) }
        canvas.onScrollSettled = { [weak self] _ in self?.scheduleFlapPreparation() }
        return canvas
    }

    private func layerSnapshot(_ target: UIView) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = screenScale
        format.opaque = true
        format.preferredRange = .standard
        let backdrop = Theme.reader.backdropUIColor
        return UIGraphicsImageRenderer(bounds: target.bounds, format: format).image { context in
            backdrop.setFill()
            context.fill(target.bounds)
            target.layer.render(in: context.cgContext)
        }.cgImage
    }

    private func prefetchNeighbours() {
        let rules = rules
        var targets: [ReadingPosition] = []
        var cursor = position
        for _ in 0..<2 {
            guard let next = rules.next(after: cursor) else { break }
            targets.append(next)
            cursor = next
        }
        if let previous = rules.previous(before: position) { targets.append(previous) }
        var requests: [(index: Int, size: CGSize)] = []
        for target in targets {
            let spread = geometry(for: target)
            for (page, frame) in zip(spread.pages, spread.geometry.frames) {
                requests.append((page, pixelSize(frame.size)))
            }
        }
        renderer.prefetch(requests)
    }

    func go(to index: Int) {
        let target = ReadingPosition(page: index)
        guard rules.normalized(target) != position else { return }
        show(target, direction: nil)
    }

    private func advance() {
        if let next = rules.next(after: position) {
            show(next, direction: .next)
        } else {
            flip(.next)
        }
    }

    func turn(_ direction: TurnDirection) {
        guard let canvas else { return }
        if let annotations, annotations.isEditing {
            let page = position.page + (direction == .next ? 1 : -1)
            if (0..<renderer.pageCount).contains(page) {
                show(ReadingPosition(page: page), direction: direction)
            } else {
                annotations.finishEditing(saving: true)
            }
            return
        }
        let scrolls = layout(half: false).scrollsPages
        switch direction {
        case .next:
            if scrolls && !canvas.isAtBottom {
                canvas.scrollToBottom(animated: true)
            } else {
                advance()
            }
        case .previous:
            if scrolls && !canvas.isAtTop {
                canvas.scrollToTop(animated: true)
            } else if let previous = rules.previous(before: position) {
                show(previous, direction: .previous, anchor: scrolls ? .bottom : .top)
            } else {
                flip(.previous)
            }
        }
    }

    private func flip(_ direction: TurnDirection) {
        guard options.flipBetweenScores else { return }
        _ = model.onFlip(direction, canvas.flatMap(snapshot))
    }

    // MARK: Touch

    private lazy var pageMenu = UIEditMenuInteraction(delegate: self)

    private func installGestures() {
        view.addInteraction(pageMenu)
        let secondary = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryClick(_:)))
        secondary.buttonMaskRequired = .secondary
        secondary.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        secondary.delegate = self
        view.addGestureRecognizer(secondary)
        readerGestures.append(secondary)

        // Scroll wheel and trackpad gestures only. Finger panning stays with the canvas.
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(handleWheel(_:)))
        wheel.allowedTouchTypes = []
        wheel.allowedScrollTypesMask = .all
        wheel.delegate = self
        view.addGestureRecognizer(wheel)
        readerGestures.append(wheel)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        readerGestures.append(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        view.addGestureRecognizer(doubleTap)
        readerGestures.append(doubleTap)

        let pencil = UILongPressGestureRecognizer(target: self, action: #selector(handlePencilContact(_:)))
        pencil.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pencil.minimumPressDuration = 0
        pencil.delegate = self
        view.addGestureRecognizer(pencil)
        readerGestures.append(pencil)

        for fingers in 1...3 {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            hold.numberOfTouchesRequired = fingers
            hold.minimumPressDuration = 0.6
            hold.delegate = self
            view.addGestureRecognizer(hold)
            readerGestures.append(hold)
            if fingers > 1 {
                // Keep multi-finger taps enabled during annotation for Undo and Redo.
                let multi = UITapGestureRecognizer(target: self, action: #selector(handleMultiTap(_:)))
                multi.numberOfTouchesRequired = fingers
                multi.delegate = self
                view.addGestureRecognizer(multi)
            }
        }

        curlPan.delegate = self
        view.addGestureRecognizer(curlPan)
        readerGestures.append(curlPan)

        for (direction, selector) in [
            (UISwipeGestureRecognizer.Direction.left, #selector(handleSwipeLeft)),
            (.right, #selector(handleSwipeRight)),
        ] {
            let swipe = UISwipeGestureRecognizer(target: self, action: selector)
            swipe.direction = direction
            swipe.delegate = self
            swipe.require(toFail: curlPan)
            view.addGestureRecognizer(swipe)
            readerGestures.append(swipe)
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Let the marker consume the touch, including long presses on its delete menu.
        var target = touch.view
        while let candidate = target {
            if candidate is PageMarker { return false }
            target = candidate.superview
        }
        return true
    }

    @objc private func handleSecondaryClick(_ click: UITapGestureRecognizer) {
        guard !options.performanceMode, options.contextualMenus else { return }
        pageMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: click.location(in: view)))
    }

    private var wheelDirection: TurnDirection?

    @objc private func handleWheel(_ wheel: UIPanGestureRecognizer) {
        guard let canvas, !canvas.isZoomed else { wheelDirection = nil; return }
        switch wheel.state {
        case .began:
            let velocity = wheel.velocity(in: view)
            let horizontal = abs(velocity.x) > abs(velocity.y)
            let motion = horizontal ? velocity.x : velocity.y
            let atBoundary = motion < 0 ? canvas.isAtBottom : canvas.isAtTop
            // A vertical scroll that started inside the page should stop at the edge.
            wheelDirection = motion != 0 && (horizontal || atBoundary) ? (motion < 0 ? .next : .previous) : nil
        case .ended:
            if let wheelDirection { turn(wheelDirection) }
            wheelDirection = nil
        case .cancelled, .failed: wheelDirection = nil
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let hold = gestureRecognizer as? UILongPressGestureRecognizer, hold.minimumPressDuration == 0 {
            return !options.performanceMode && (UserDefaults.standard.object(forKey: SettingsKeys.pencilAutoAnnotate) as? Bool ?? true)
        }
        return gestureRecognizer !== curlPan || curlStart() != nil
    }

    private func curlStart() -> (direction: TurnDirection, origin: PageCurlView.Origin, target: ReadingPosition)? {
        guard allowsSwiping, options.pageTransition == .curl, curlTurn == nil, let canvas, !canvas.isZoomed,
              !layout(half: false).scrollsPages else { return nil }
        let translation = curlPan.translation(in: view)
        let location = curlPan.location(in: view)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        let bounds = view.bounds
        let nearTop = start.y < bounds.height * Self.curlCornerFraction
        guard nearTop || start.y > bounds.height * (1 - Self.curlCornerFraction) else { return nil }
        if start.x > bounds.width - Self.curlCornerWidth, translation.x < 0, let next = rules.next(after: position) {
            return (.next, nearTop ? .topRight : .bottomRight, next)
        }
        if start.x < Self.curlCornerWidth, translation.x > 0, let previous = rules.previous(before: position) {
            return (.previous, .bottomRight, previous)
        }
        return nil
    }

    @objc private func handleCurlPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            guard let start = curlStart() else { return }
            let returnTo = position
            show(start.target, direction: start.direction, draggedFrom: start.origin)
            if curlTurn != nil { draggedCurl = (start.direction, returnTo) }
            trackCurl(pan)
        case .changed:
            trackCurl(pan)
        case .ended, .cancelled, .failed:
            releaseCurl(pan)
        default:
            break
        }
    }

    private func trackCurl(_ pan: UIPanGestureRecognizer) {
        guard let draggedCurl, let curlView = curlTurn?.view else { return }
        let translation = pan.translation(in: view)
        switch draggedCurl.direction {
        case .next: curlView.track(translation: translation)
        case .previous: curlView.setProgress(1 - translation.x / max(1, view.bounds.width))
        }
    }

    private func releaseCurl(_ pan: UIPanGestureRecognizer) {
        guard let dragged = draggedCurl, let curlView = curlTurn?.view else { return }
        draggedCurl = nil
        let forward = dragged.direction == .next
        let fling = forward ? -pan.velocity(in: view).x : pan.velocity(in: view).x
        let turned = forward ? curlView.progress : 1 - curlView.progress
        let commits = pan.state == .ended && (fling > Motion.pageCurlCommitVelocity
            || (turned > Motion.pageCurlCommitProgress && fling > -Motion.pageCurlCommitVelocity))
        let target: CGFloat = forward == commits ? 1 : 0
        let duration = Motion.pageCurlSettle(remaining: abs(target - curlView.progress))
        curlView.animate(toProgress: target, duration: duration) { [weak self] in
            self?.curlTurn?.settle()
            if !commits { self?.show(dragged.returnTo, direction: nil) }
        }
    }

    private func fraction(of recognizer: UITapGestureRecognizer) -> CGFloat {
        recognizer.location(in: view).x / max(1, view.bounds.width)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        handleTap(atFraction: fraction(of: recognizer))
    }

    private func handleTap(atFraction fraction: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= suppressTapsUntil else { return }
        let zone = TapZone(fraction: fraction, performance: options.performanceMode)
        let tapEnabled = UserDefaults.standard.object(forKey: SettingsKeys.gestureTap) as? Bool ?? true
        guard zone == .centre || options.performanceMode || tapEnabled else { return }
        if canvas?.isZoomed == true {
            pendingTap?.cancel()
            pendingTap = Task { [weak self] in
                try? await Task.sleep(for: Self.zoomedTapDelay)
                guard !Task.isCancelled else { return }
                self?.perform(zone)
            }
            return
        }
        if zone == .centre {
            guard now - lastCentreToggle > Self.doubleTapWindow else { return }
            lastCentreToggle = now
        }
        perform(zone)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        handleDoubleTap(atFraction: fraction(of: recognizer))
    }

    private func handleDoubleTap(atFraction fraction: CGFloat) {
        guard !options.performanceMode else { return }
        pendingTap?.cancel()
        let suppressSecondTap = { self.suppressTapsUntil = ProcessInfo.processInfo.systemUptime + 0.05 }
        if canvas?.isZoomed == true {
            suppressSecondTap()
            canvas?.resetZoom()
        } else if TapZone(fraction: fraction) == .centre, UserDefaults.standard.string(forKey: SettingsKeys.gestureDoubleTap) != DoubleTapAction.off.rawValue {
            suppressSecondTap()
            lastCentreToggle = -.infinity
            model.onShowDisplayOptions()
        }
    }

    @objc private func handlePencilContact(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { model.beginAnnotating() }
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, !options.performanceMode else { return }
        let underTitleBar = reservesTitleBar && recognizer.location(in: nil).y < TitleBarMetrics.readerClearance + 36
        guard !underTitleBar else { return }
        let gesture: ReaderGesture = switch recognizer.numberOfTouchesRequired {
        case 2: .twoHold
        case 3: .threeHold
        default: .hold
        }
        performGesture(gesture)
    }

    @objc private func handleMultiTap(_ recognizer: UITapGestureRecognizer) {
        guard !options.performanceMode else { return }
        let two = recognizer.numberOfTouchesRequired == 2
        if let annotations, annotations.isEditing {
            guard UserDefaults.standard.bool(forKey: two ? SettingsKeys.gestureUndo : SettingsKeys.gestureRedo) else { return }
            if two { annotations.undoManager?.undo() } else { annotations.undoManager?.redo() }
        } else {
            performGesture(two ? .twoTap : .threeTap)
        }
    }

    private func performGesture(_ gesture: ReaderGesture) {
        guard let action = gesture.action else { return }
        if action == .annotate { model.beginAnnotating() } else { perform(action) }
    }

    private func perform(_ zone: TapZone) {
        switch zone {
        case .left: turn(.previous)
        case .right: turn(.next)
        case .centre: model.onToggleControls()
        }
    }

    @objc private func handleSwipeLeft() { handleSwipe(.next) }
    @objc private func handleSwipeRight() { handleSwipe(.previous) }

    private var allowsSwiping: Bool {
        UserDefaults.standard.object(forKey: SettingsKeys.gestureSwipe) as? Bool ?? true
    }

    private func handleSwipe(_ direction: TurnDirection) {
        guard allowsSwiping else { return }
        if canvas?.isZoomed != true { turn(direction) }
    }

    // MARK: Keyboard and pedals

    override var canBecomeFirstResponder: Bool { true }

    @objc private func reclaimFocus() { becomeFirstResponder() }

    override var keyCommands: [UIKeyCommand]? {
        guard editor?.isEditingText != true else { return nil }
        return ShortcutStore.shared.allBindings.compactMap { binding in
            guard let action = ShortcutStore.shared.action(for: binding), action.isAvailable,
                  !options.performanceMode || action.allowedDuringPerformance else { return nil }
            let command = UIKeyCommand(input: binding.input, modifierFlags: binding.modifierFlags, action: #selector(handleShortcut(_:)))
            command.discoverabilityTitle = action.title
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    @objc private func handleShortcut(_ command: UIKeyCommand) {
        let binding = KeyBinding(command.input ?? "", flags: command.modifierFlags)
        guard let action = ShortcutStore.shared.action(for: binding) else { return }
        perform(action)
    }

    private func perform(_ action: ShortcutAction) {
        guard !options.performanceMode || action.allowedDuringPerformance else { return }
        let turning: Set<ShortcutAction> = [.previousPage, .nextPage, .partialTurns]
        if turning.contains(action), editor != nil, !ShortcutStore.shared.allowsTurnsWhileEditing { return }
        switch action {
        case .nextPage, .partialTurns: turn(.next)
        case .previousPage: turn(.previous)
        case .nextScore: _ = model.onFlip(.next, nil)
        case .previousScore: _ = model.onFlip(.previous, nil)
        case .flagPage: model.toggleFlag()
        default: ShortcutCenter.shared.shellHandler?(action)
        }
    }

}

private extension ShortcutAction {
    var allowedDuringPerformance: Bool {
        switch self {
        case .nextPage, .previousPage, .partialTurns, .perform: true
        default: false
        }
    }
}

extension ReaderViewController: @preconcurrency UIEditMenuInteractionDelegate {
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let actions: [ShortcutAction] = [.annotate, .newBookmark, .flagPage, .metadata, .share]
        return UIMenu(children: actions.map { action in
            UIAction(title: action.title) { [weak self] _ in self?.perform(action) }
        })
    }
}
