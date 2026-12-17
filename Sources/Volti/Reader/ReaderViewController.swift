import Metal
import UIKit
import SwiftUI

@MainActor
final class ReaderViewController: UIViewController, UIGestureRecognizerDelegate {
    weak var app: AppModel?
    var panelStyle = UIUserInterfaceStyle.unspecified
    private static let zoomedTapDelay: Duration = .milliseconds(280)
    private static let maximumPixelEdge: CGFloat = 4096
    private var flapPreparation: DispatchWorkItem?
    private var preparedPrevious: (position: ReadingPosition, canvas: PageCanvas)?
    private static let curlCornerWidth: CGFloat = 140
    private static let curlCornerFraction: CGFloat = 0.3

    private let model: ReaderModel
    private let renderer: PageRenderer
    private var options: ViewingOptions
    private var preserveSplitOnGesture = false
    private var turnedWhileAnnotating = false
    private let host = UIView()
    private var canvas: PageCanvas?
    private var position: ReadingPosition
    private var laidOutSize: CGSize = .zero
    private var pendingTap: Task<Void, Never>?
    private var taps = ReaderTapSequence()
    private var readerGestures: [UIGestureRecognizer] = []
    private var reservesTitleBar = false
    private var showsTabs = false
    private var bestFitControls = false
    private var resizeGhost: PageCanvas?
    private var curlTurn: (view: PageCurlView, settle: () -> Void)?
    private var draggedCurl: (direction: TurnDirection, returnTo: ReadingPosition)?
    private struct FingerDrag {
        weak var canvas: PageCanvas?
        let start: CGPoint
        let time: TimeInterval
    }
    private var fingerDrag: FingerDrag?
    private lazy var pagePan = UIPanGestureRecognizer(target: self, action: #selector(handlePagePan(_:)))
    private var editor: AnnotationEditorView?
    private var ruler: AnnotationRuler?
    private var annotations: AnnotationModel? { model.annotations }

    init(model: ReaderModel, renderer: PageRenderer, options: ViewingOptions) {
        self.model = model
        self.renderer = renderer
        self.options = options
        position = ReadingPosition(page: min(model.currentPage, renderer.pageCount - 1), half: model.isHalfStep)
        super.init(nibName: nil, bundle: nil)
        model.jump = { [weak self] in self?.go(to: $0) }
        model.revealTextMatch = { [weak self] page, area in
            let point = area.map { CGPoint(x: $0.midX, y: $0.midY) }
            guard let self, let target = self.renderer.virtualPage(of: page, containing: point) else { return }
            self.go(to: target, animated: true)
            guard let area, let canvas = self.canvas else { return }
            canvas.highlightText(page: page, area: area, frames: canvas.pages.map(self.renderer.frame(of:)))
        }
        model.onMarkersChange = { [weak self] in
            guard let self, let canvas = self.canvas else { return }
            self.preparedPrevious = nil
            self.showLinks(on: canvas)
        }
        model.arrive = { [weak self] page, x, y in
            guard let self, let canvas = self.canvas, let index = canvas.pages.firstIndex(of: page) else { return }
            canvas.flashArrival(on: index, x: x, y: y, frame: self.renderer.frame(of: page))
        }
        model.onIndicatorChange = { [weak self] in
            guard let self, let canvas = self.canvas, canvas.geometry.indicatorPoint != nil,
                  let point = self.geometry(for: self.position).geometry.indicatorPoint else { return }
            canvas.moveTurnIndicator(to: point)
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
        installGestures()
        PageCurlPipeline.warmUp()
        annotations?.onContentChange = { [weak self] in self?.refreshAnnotations() }
        annotations?.onSessionChange = { [weak self] in self?.syncAnnotationSession() }
        annotations?.onToolChange = { [weak self] in
            self?.updateRuler()
            self?.editor?.applyTool()
            self?.updateMarkerTool()
        }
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

    func apply(reservesTitleBar reserves: Bool, showsTabs: Bool, bestFit: Bool, animated: Bool) {
        guard reserves != reservesTitleBar ||
                (reserves && (self.showsTabs != showsTabs || bestFitControls != bestFit)) else { return }
        reservesTitleBar = reserves
        self.showsTabs = showsTabs
        bestFitControls = bestFit
        guard isViewLoaded, laidOutSize != .zero else { return }
        refit(animated: animated && annotations?.isEditing != true)
    }

    private var safeAreaInsets: UIEdgeInsets { view.window?.safeAreaInsets ?? view.safeAreaInsets }

    private var pageScrollsVertically: Bool { canvas?.geometry.scrollsVertically == true }

    private var fitBelowControls: Bool {
        reservesTitleBar && annotations?.isEditing != true &&
            ViewingOptions.fitsBelowControls(bestFit: bestFitControls, halfPageTurns: options.halfPageTurns,
                                             in: view.bounds.size)
    }

    private var contentInsets: UIEdgeInsets {
        let portraitFit = view.bounds.width <= view.bounds.height
        let pageTop = portraitFit ? safeAreaInsets.top : 0
        if let annotations, annotations.isEditing {
            let bar = AnnotationToolbarMetrics.height
            return annotations.barAtBottom
                ? UIEdgeInsets(top: pageTop, left: 0, bottom: safeAreaInsets.bottom + bar, right: 0)
                : UIEdgeInsets(top: portraitFit || pageScrollsVertically ? pageTop : safeAreaInsets.top + bar, left: 0, bottom: 0, right: 0)
        }
        guard reservesTitleBar else { return UIEdgeInsets(top: pageTop, left: 0, bottom: 0, right: 0) }
        let tabHeight: CGFloat = portraitFit && showsTabs ? 60 : 0
        if fitBelowControls {
            return UIEdgeInsets(top: pageTop + TitleBarMetrics.height + tabHeight, left: 0,
                                bottom: safeAreaInsets.bottom + 44, right: 0)
        }
        let padsPageTop = view.bounds.width > view.bounds.height && (options.landscapeScroll || options.twoUp)
        let top = safeAreaInsets.top + TitleBarMetrics.readerClearance + tabHeight - (padsPageTop ? SpreadLayout.landscapeScrollTopPad : 0)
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
        guard !old.isResettingZoom else { return }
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
        UIView.animate(withDuration: Motion.chromeDuration, delay: 0, options: [Motion.chromeCurve, .allowUserInteraction]) {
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
        if options.halfPageTurns != newOptions.halfPageTurns {
            if !newOptions.halfPageTurns && !preserveSplitOnGesture { position.half = false }
            preserveSplitOnGesture = false
        }
        options = newOptions
        guard laidOutSize != .zero else { return }
        show(position, direction: nil)
    }

    // MARK: Layout helpers

    private func layout(half: Bool) -> SpreadLayout {
        var effective = options
        // A one-off partial turn uses the split layout until either adjacent full page is reached.
        if half { effective.halfPageTurns = true }
        if annotations?.isEditing == true && UserDefaults.standard.bool(forKey: SettingsKeys.exitTwoUp) {
            effective.twoUp = false
        }
        let clearsBar = turnedWhileAnnotating && annotations?.barAtBottom == false
        return SpreadLayout(container: host.bounds.size, options: effective, isHalfStep: half,
                            viewport: view.bounds.size, fitBelowControls: fitBelowControls,
                            annotationTopClearance: clearsBar ? AnnotationToolbarMetrics.height : 0)
    }

    private var rules: PagingRules { layout(half: position.half).rules(pageCount: renderer.pageCount) }

    private func geometry(for position: ReadingPosition, anchor: ScrollAnchor = .top) -> (pages: [Int], geometry: SpreadGeometry) {
        layout(half: position.half).geometry(for: position, pageCount: renderer.pageCount, anchor: anchor,
                                             aspect: renderer.aspect(of:), guide: model.halfTurnGuide(for:))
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
        let target = layout(half: requested.half).rules(pageCount: renderer.pageCount).normalized(requested)
        if let annotations, annotations.isEditing {
            guard annotations.moveEditing(to: renderer.physical(of: target.page)) else { return }
            if direction != nil, target.page != position.page { turnedWhileAnnotating = true }
        }
        position = target

        let spread = geometry(for: target, anchor: anchor)
        // While the incoming top half is visible, the title and Up Next
        // still refer to the lower sheet until the turn completes.
        model.visiblePageCount = target.half ? 1 : spread.pages.count
        let prepared = direction == .previous ? matchingPrevious(target, geometry: spread.geometry) : nil
        preparedPrevious = nil
        let newCanvas = prepared ?? makeCanvas(pages: spread.pages, geometry: spread.geometry)
        // A prepared previous page may still be waiting for its full-resolution image.
        canvas?.renderToken.cancel()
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
        let token = target.renderToken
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

    private func updateMarkerTool() {
        guard let annotations, annotations.canEditMarkers else {
            canvas?.markerTool = nil
            return
        }
        canvas?.markerTool = annotations.tool == .eraser ? .erase(position.page) : .move(position.page)
    }

    private func markerEditor(on target: PageCanvas?) -> AnnotationModel? {
        guard let target, canvas === target, let app, app.isActive, app.tabs.active === model,
              !options.performanceMode, let annotations, annotations.canEditMarkers,
              let id = model.score.documentID, app.canEdit([id]) else { return nil }
        return annotations
    }

    private func showLinks(on target: PageCanvas) {
        guard !options.performanceMode else { return }
        let actions = MarkerActions(
            follow: { [weak self, weak target] link in
                guard let self, let target, self.canvas === target, let app = self.app,
                      app.isActive, app.tabs.active === self.model, !self.options.performanceMode,
                      self.annotations?.isEditing != true else { return }
                self.pendingTap?.cancel()
                self.model.follow(link)
            },
            deleteLink: { [weak self, weak target] link in
                guard let self, let target, self.canvas === target, let app = self.app,
                      app.isActive, app.tabs.active === self.model, !app.blocksExternalNavigation,
                      !self.options.performanceMode, self.model.links.contains(link),
                      app.canEdit([link.scoreID]) else { return }
                self.model.deleteLink(link)
            },
            press: { [weak self, weak target] button in
                guard let self, let target, self.canvas === target, self.annotations?.isEditing != true else { return }
                self.pendingTap?.cancel()
                self.model.press(button) { self.turnPartial(.next) }
            },
            editButton: { [weak self, weak target] button in
                guard let self, let target, self.canvas === target else { return }
                self.editButton(button)
            },
            erase: { [weak self, weak target] marker in
                self?.markerEditor(on: target)?.erase(marker)
            },
            move: { [weak self, weak target] marker, point in
                self?.markerEditor(on: target)?.move(marker, to: point) == true
            })
        var links = model.links
        var buttons = model.buttons
        if let annotations, annotations.isEditing {
            links = links.compactMap { annotations.displayed($0) }
            buttons = buttons.compactMap { annotations.displayed($0) }
        }
        target.setMarkers(links: links, buttons: buttons, frames: target.pages.map(renderer.frame(of:)),
                          actions: actions, size: options.linkSize, contextualMenus: options.contextualMenus)
    }

    private func editButton(_ button: PageButton) {
        guard let app, app.tabs.active === model, !app.blocksExternalNavigation, !app.restoringLibrary,
              !options.performanceMode, model.buttons.contains(button),
              model.score.documentID == button.scoreID, model.score.documentRange.contains(button.page),
              model.score.sha256 == model.documentHash else { return }
        pendingTap?.cancel()
        app.shell.present(.editButton(button))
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
            overlay.image = annotations.overlayImage(
                frame: renderer.frame(of: page), size: overlay.bounds.size, scale: scale, editorShown: page == position.page,
                liftedStampIDs: editor?.liftedStampIDs ?? [])
        }
        if let editor {
            let hidden = annotations.activeLayer?.isVisible == false
            editor.isHidden = hidden
            updateMarkerTool()
            (editor.superview as? EditingClip)?.setHiddenLayer(hidden) { [weak annotations] in
                annotations?.hiddenLayerWarning = true
            }
            editor.reloadImage()
        }
    }

    private func syncAnnotationSession() {
        let isEditing = annotations?.isEditing == true
        let leavingAfterTurn = !isEditing && turnedWhileAnnotating
        if !isEditing { turnedWhileAnnotating = false }
        let normal = ReadingPosition(page: position.page)
        if (isEditing && position.half) || (options.twoUp && canvas?.pages != rules.spreadPages(at: normal)) {
            show(normal, direction: nil)
        }
        readerGestures.forEach { $0.isEnabled = !isEditing }
        canvas?.isEditingAnnotations = isEditing
        if !isEditing {
            removeEditor()
            if canvas?.isZoomed == true { canvas?.setZoomScale(1, animated: false) }
        }
        if view.bounds.inset(by: contentInsets) != host.frame {
            removeEditor()
            view.setNeedsLayout()
            view.layoutIfNeeded()
        } else if isEditing {
            editingPageDidAppear()
        } else if leavingAfterTurn || rules.isTwoUp, let canvas, canvas.geometry != geometry(for: position).geometry {
            // A lone final sheet can change slot width without changing the page list or host frame.
            show(position, direction: nil)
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
        updateRuler()
    }

    private func updateRuler() {
        guard let editor, annotations?.isEditing == true, annotations?.isRulerActive == true else {
            self.editor?.ruler = nil
            ruler?.removeFromSuperview()
            ruler = nil
            return
        }
        if ruler == nil {
            let guide = AnnotationRuler(frame: view.bounds)
            view.addSubview(guide)
            guide.layoutIfNeeded()
            ruler = guide
        }
        editor.ruler = ruler
    }

    private func rebuildEditor() {
        removeEditor()
        guard let annotations, let canvas, let layerID = annotations.activeLayerID,
              let slot = canvas.pages.firstIndex(of: position.page) else { return }
        canvas.undoManager?.removeAllActions()
        let frame = renderer.frame(of: position.page)
        let editor = AnnotationEditorView(
            frame: canvas.wholePageFrame(onSlot: slot, crop: frame.region), model: annotations, renderer: renderer,
            page: frame.physical, layerID: layerID)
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
                controller.overrideUserInterfaceStyle = self.panelStyle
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
        updateMarkerTool()
        canvas.addEditingOverlay(editor, onSlot: slot)
        self.editor = editor
        updateRuler()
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
        let distance = options.horizontalOffset(host.bounds.width)
        switch options.pageTransition {
        case .stack:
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
            let sign: CGFloat = direction == .next ? 1 : -1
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
            frame: host.bounds, texture: texture, scale: screenScale,
            origin: origin ?? .init(top: false, left: options.rightToLeft),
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
        guard let canvas, !canvas.isZoomed,
              case .page(let previous, let anchor) = turnPlan(.previous, on: canvas) else { return }
        let spread = geometry(for: previous, anchor: anchor)
        if let ready = matchingPrevious(previous, geometry: spread.geometry) {
            composeFlap(of: ready)
            return
        }
        let offscreen = makeCanvas(pages: spread.pages, geometry: spread.geometry)
        preparedPrevious = (previous, offscreen)
        populate(offscreen, zoom: 1)
    }

    private func matchingPrevious(_ target: ReadingPosition, geometry: SpreadGeometry) -> PageCanvas? {
        guard let ready = preparedPrevious, ready.position == target, ready.canvas.geometry == geometry,
              ready.canvas.bounds.size == host.bounds.size else { return nil }
        return ready.canvas
    }

    private func makeCanvas(pages: [Int], geometry: SpreadGeometry) -> PageCanvas {
        let canvas = PageCanvas(frame: host.bounds, pages: pages, geometry: geometry)
        if options.performanceMode { canvas.pinchGestureRecognizer?.isEnabled = false }
        canvas.onDividerMoved = { [weak self, weak canvas] fraction in
            guard let self, let canvas, self.canvas === canvas, let first = canvas.pages.first else { return }
            self.model.setHalfTurnGuide(fraction, for: first)
            self.scheduleFlapPreparation()
        }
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

    func go(to index: Int, animated: Bool = false) {
        let target = rules.normalized(ReadingPosition(page: index))
        guard target != position else { return }
        let direction: TurnDirection = target.page > position.page ? .next : .previous
        show(target, direction: animated && target.page != position.page ? direction : nil)
    }

    private func advance() {
        if let next = rules.next(after: position) {
            show(next, direction: .next)
        } else {
            flip(.next)
        }
    }

    private func turnPlan(_ direction: TurnDirection, on canvas: PageCanvas) -> SpreadLayout.Turn {
        layout(half: position.half).turn(direction, from: position, pageCount: renderer.pageCount,
                                         contentHeight: canvas.contentSize.height, zoomed: canvas.isZoomed,
                                         atEdge: direction == .next ? canvas.isAtBottom : canvas.isAtTop)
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
        switch turnPlan(direction, on: canvas) {
        case .scroll(.top): canvas.scrollToTop(animated: true)
        case .scroll(.bottom): canvas.scrollToBottom(animated: true)
        case .page(let target, let anchor): show(target, direction: direction, anchor: anchor)
        case .flip: flip(direction)
        }
    }

    private func flip(_ direction: TurnDirection) {
        guard options.flipBetweenScores else { return }
        _ = model.onFlip(direction, canvas.flatMap(snapshot))
    }

    // MARK: Touch

    private lazy var pageMenu = UIEditMenuInteraction(delegate: self)

    // Ask follows the paper's appearance independently of the reader's menu theme.
    private lazy var askMenu: UIEditMenuInteraction = {
        let anchor = UIView(frame: view.bounds)
        anchor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        anchor.overrideUserInterfaceStyle = .light
        anchor.isUserInteractionEnabled = false
        view.addSubview(anchor)
        let interaction = UIEditMenuInteraction(delegate: self)
        anchor.addInteraction(interaction)
        return interaction
    }()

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
            if fingers == 1 {
                // A short release fails the hold immediately. A completed hold owns the touch.
                tap.require(toFail: hold)
                doubleTap.require(toFail: hold)
                pagePan.require(toFail: hold)
            } else {
                // Keep multi-finger taps enabled during annotation for Undo and Redo.
                let multi = UITapGestureRecognizer(target: self, action: #selector(handleMultiTap(_:)))
                multi.numberOfTouchesRequired = fingers
                multi.delegate = self
                view.addGestureRecognizer(multi)
            }
        }

        pagePan.maximumNumberOfTouches = 1
        pagePan.delegate = self
        tap.require(toFail: pagePan)
        doubleTap.require(toFail: pagePan)
        view.addGestureRecognizer(pagePan)
        readerGestures.append(pagePan)

        for (direction, selector) in [
            (UISwipeGestureRecognizer.Direction.left, #selector(handleSwipeLeft)),
            (.right, #selector(handleSwipeRight)),
        ] {
            let swipe = UISwipeGestureRecognizer(target: self, action: selector)
            swipe.direction = direction
            swipe.delegate = self
            swipe.require(toFail: pagePan)
            view.addGestureRecognizer(swipe)
            readerGestures.append(swipe)
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !taps.menuVisible else { return false }
        if (gestureRecognizer === pagePan || gestureRecognizer is UISwipeGestureRecognizer),
           canvas?.isDividerTouch(touch.view) == true { return false }
        // Links keep the reader’s one-finger hold. Buttons own their edit gesture.
        var target = touch.view
        while let candidate = target {
            if let marker = candidate as? PageMarker {
                guard marker.isLink, let hold = gestureRecognizer as? UILongPressGestureRecognizer else { return false }
                return hold.minimumPressDuration > 0 && hold.numberOfTouchesRequired == 1 && touch.type != .pencil
            }
            target = candidate.superview
        }
        if gestureRecognizer === pagePan {
            fingerDrag = touch.type == .direct && pagePan.numberOfTouches == 0
                ? FingerDrag(canvas: canvas, start: touch.location(in: view), time: touch.timestamp)
                : nil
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
            let axis = horizontal ? options.horizontalOffset(motion) : motion
            wheelDirection = motion != 0 && (horizontal || atBoundary) ? (axis < 0 ? .next : .previous) : nil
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
        return gestureRecognizer !== pagePan || curlStart() != nil || canDragPage
    }

    private var canDragPage: Bool {
        guard allowsSwiping, let canvas, fingerDrag?.canvas === canvas, !canvas.isZoomed,
              let app, app.isActive, app.tabs.active === model, !app.blocksExternalNavigation else { return false }
        let layout = layout(half: position.half)
        return !layout.isLandscape && !layout.scrollsBeforeTurning(contentHeight: canvas.contentSize.height, zoomed: false)
    }

    private func finishPageDrag(_ pan: UIPanGestureRecognizer) {
        guard canDragPage, let drag = fingerDrag, !taps.menuVisible else { return }
        let end = pan.location(in: view)
        let delta = CGSize(width: end.x - drag.start.x, height: end.y - drag.start.y)
        let fraction = drag.start.x / max(1, view.bounds.width)
        let duration = ProcessInfo.processInfo.systemUptime - drag.time
        if let direction = options.fingerTurn(startFraction: fraction, translation: delta, duration: duration) {
            turn(direction)
        } else {
            handleTap(atFraction: fraction)
        }
    }

    private func curlStart() -> (direction: TurnDirection, origin: PageCurlView.Origin, target: ReadingPosition)? {
        guard allowsSwiping, options.pageTransition == .curl, curlTurn == nil, let canvas, !canvas.isZoomed,
              !layout(half: false).scrollsPages else { return nil }
        let translation = pagePan.translation(in: view)
        guard abs(translation.x) > abs(translation.y) else { return nil }
        let location = pagePan.location(in: view)
        let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        let bounds = view.bounds
        let nearTop = start.y < bounds.height * Self.curlCornerFraction
        guard nearTop || start.y > bounds.height * (1 - Self.curlCornerFraction) else { return nil }
        let x = options.rightToLeft ? bounds.width - start.x : start.x
        let dx = options.horizontalOffset(translation.x)
        if x > bounds.width - Self.curlCornerWidth, dx < 0, let next = rules.next(after: position) {
            return (.next, .init(top: nearTop, left: options.rightToLeft), next)
        }
        if x < Self.curlCornerWidth, dx > 0, let previous = rules.previous(before: position) {
            return (.previous, .init(top: false, left: options.rightToLeft), previous)
        }
        return nil
    }

    @objc private func handlePagePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            pendingTap?.cancel()
            guard let start = curlStart() else { return }
            fingerDrag = nil
            let returnTo = position
            show(start.target, direction: start.direction, draggedFrom: start.origin)
            if curlTurn != nil { draggedCurl = (start.direction, returnTo) }
            trackCurl(pan)
        case .changed:
            trackCurl(pan)
        case .ended, .cancelled, .failed:
            if pan.state == .ended, fingerDrag != nil { finishPageDrag(pan) }
            fingerDrag = nil
            releaseCurl(pan)
        default:
            break
        }
    }

    private func trackCurl(_ pan: UIPanGestureRecognizer) {
        guard let draggedCurl, let curlView = curlTurn?.view else { return }
        var translation = pan.translation(in: view)
        translation.x = options.horizontalOffset(translation.x)
        switch draggedCurl.direction {
        case .next: curlView.track(translation: translation)
        case .previous: curlView.setProgress(1 - translation.x / max(1, view.bounds.width))
        }
    }

    private func releaseCurl(_ pan: UIPanGestureRecognizer) {
        guard let dragged = draggedCurl, let curlView = curlTurn?.view else { return }
        draggedCurl = nil
        let forward = dragged.direction == .next
        let velocity = options.horizontalOffset(pan.velocity(in: view).x)
        let fling = forward ? -velocity : velocity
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
        guard taps.accepts(ProcessInfo.processInfo.systemUptime) else { return }
        if let app, app.tabs.active === model, !options.performanceMode,
           model.annotations?.isEditing != true,
           let canvas {
            for (index, slot) in canvas.slots.enumerated() {
                guard let unit = canvas.geometry.visibleUnitPoint(recognizer.location(in: slot), on: index),
                      let target = renderer.pdfLinkTarget(index: canvas.pages[index], at: unit) else { continue }
                pendingTap?.cancel()
                model.show(physicalPage: target)
                app.shell.hideControlsAfterNavigation()
                return
            }
            if !app.isSecondaryWindow, !app.shell.controlsVisible,
               let menu = app.shell.menus.topCorner(
                at: recognizer.location(in: view), in: view.bounds,
                enabled: UserDefaults.standard.bool(forKey: SettingsKeys.gestureTopCorners),
                blocked: app.blocksExternalNavigation || app.restoringLibrary) {
                pendingTap?.cancel()
                if menu == .audio { app.shell.controlsVisible = true }
                app.shell.present(menu)
                return
            }
        }
        handleTap(atFraction: fraction(of: recognizer))
    }

    private var doubleTapAction: DoubleTapAction {
        UserDefaults.standard.string(forKey: SettingsKeys.gestureDoubleTap)
            .flatMap(DoubleTapAction.init(rawValue:)) ?? .showViewOptions
    }

    private func tapZone(at fraction: CGFloat) -> TapZone {
        let enabled = UserDefaults.standard.object(forKey: SettingsKeys.gestureTap) as? Bool ?? true
        return options.tapZone(at: fraction, tapEnabled: enabled, zoomed: canvas?.isZoomed == true)
    }

    private func handleTap(atFraction fraction: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard taps.accepts(now) else { return }
        let zone = tapZone(at: fraction)
        if zone == .centre && doubleTapAction == .toggleNavigationBar { return }
        if let canvas, canvas.isZoomed {
            // Wait for a possible zoom reset, but never replay the tap on another sheet or overlay.
            let controls = app?.shell.controlsVisible
            pendingTap?.cancel()
            pendingTap = Task { [weak self, weak canvas] in
                try? await Task.sleep(for: Self.zoomedTapDelay)
                guard !Task.isCancelled, let self, let canvas, self.canvas === canvas, canvas.isZoomed,
                      let app = self.app, app.isActive, app.tabs.active === self.model,
                      !app.restoringLibrary, !app.blocksExternalNavigation, !self.taps.menuVisible,
                      app.shell.controlsVisible == controls else { return }
                self.perform(zone)
            }
            return
        }
        if zone == .centre, !taps.beginCentre(position: position, controls: app?.shell.controlsVisible ?? reservesTitleBar, now: now) {
            return
        }
        perform(zone)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        handleDoubleTap(atFraction: fraction(of: recognizer))
    }

    private func handleDoubleTap(atFraction fraction: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !options.performanceMode, taps.accepts(now) else { return }
        pendingTap?.cancel()
        if canvas?.isZoomed == true {
            taps.consume(at: now)
            canvas?.resetZoom()
            app?.shell.hideControlsAfterNavigation()
        } else if tapZone(at: fraction) == .centre {
            let action = doubleTapAction
            guard action != .off else { return }
            let restore = taps.initialControls(position: position, now: now)
            taps.consume(at: now)
            if action == .toggleNavigationBar { model.onToggleControls() }
            else { model.onShowDisplayOptions(restore) }
        }
    }

    @objc private func handlePencilContact(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { model.beginAnnotating(pencil: true) }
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
        performGesture(gesture, at: recognizer.location(in: view))
    }

    @objc private func handleMultiTap(_ recognizer: UITapGestureRecognizer) {
        guard !options.performanceMode else { return }
        let two = recognizer.numberOfTouchesRequired == 2
        if let annotations, annotations.isEditing {
            guard UserDefaults.standard.bool(forKey: two ? SettingsKeys.gestureUndo : SettingsKeys.gestureRedo) else { return }
            if two { annotations.undoManager?.undo() } else { annotations.undoManager?.redo() }
        } else {
            performGesture(two ? .twoTap : .threeTap, at: recognizer.location(in: view))
        }
    }

    private func performGesture(_ gesture: ReaderGesture, at point: CGPoint) {
        guard let app, app.isActive, !app.restoringLibrary, app.tabs.active === model,
              !app.blocksExternalNavigation else { return }
        switch gesture.selection {
        case .off: return
        case .ask:
            guard gesture == .hold else { return }
            askMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        case .metronome: app.showUtility(.metronome)
        case .toggleMultiPage:
            if layout(half: false).isLandscape {
                app.settings.twoUp.toggle()
            } else {
                // Disabling via the gesture lets the current split finish on the next turn.
                preserveSplitOnGesture = position.half && app.settings.halfPageTurns
                app.settings.halfPageTurns.toggle()
                model.pageNotice = .init(content: .turns(split: app.settings.halfPageTurns))
            }
        case .shortcut(.partialTurns):
            let zone = options.tapZone(at: point.x / max(1, view.bounds.width))
            turnPartial(zone == .left ? .previous : .next)
        case .shortcut(.newBookmark):
            ReaderMenuTarget(app: app, reader: model).perform(.newBookmark, fromGesture: true)
        case .shortcut(.annotate): model.beginAnnotating()
        case .shortcut(let action): perform(action)
        }
    }

    private func turnPartial(_ direction: TurnDirection) {
        guard annotations?.isEditing != true else { return turn(direction) }
        let partial = layout(half: true).rules(pageCount: renderer.pageCount)
        guard partial.isHalfPage else { return turn(direction) }
        let target = direction == .next ? partial.next(after: position) : partial.previous(before: position)
        if let target { show(target, direction: direction) }
        else { flip(direction) }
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
        if canvas?.isZoomed != true { turn(options.horizontalTurn(direction)) }
    }

    // MARK: Keyboard and pedals

    var cropHasKeyboard = false {
        didSet {
            guard cropHasKeyboard != oldValue else { return }
            if cropHasKeyboard { resignFirstResponder() }
            else { becomeFirstResponder() }
        }
    }

    override var canBecomeFirstResponder: Bool { !cropHasKeyboard }

    @objc private func reclaimFocus() { becomeFirstResponder() }

    private var annotationCommands: [AnnotationShortcut.Binding] {
        guard let annotations, annotations.isEditing, editor?.isEditingText == false,
              !annotations.showsDiscardPrompt, !annotations.hiddenLayerWarning, !annotations.showsLayers,
              annotations.brushEditorID == nil, !cropHasKeyboard, !options.performanceMode,
              let app, !app.restoringLibrary, app.tabs.active === model, app.shell.sheet == nil,
              !app.shell.showingImporter, !app.shell.panels.isPresented,
              app.shell.menus.overlay == nil else { return [] }
        return AnnotationShortcut.bindings(presetCount: annotations.presets.count, store: .shared)
    }

    override var keyCommands: [UIKeyCommand]? {
        guard !cropHasKeyboard, editor?.isEditingText != true else { return nil }
        let tools = annotationCommands
        let reserved = Set(tools.map { $0.key })
        var commands = tools.map { tool in
            let command = tool.key.keyCommand(action: #selector(handleAnnotationShortcut(_:)))
            command.discoverabilityTitle = tool.action.title
            return command
        }
        let store = ShortcutStore.shared
        for binding in store.allBindings where !reserved.contains(binding) {
            guard let action = store.action(for: binding), action.isAvailable,
                  !options.performanceMode || action.allowedDuringPerformance else { continue }
            // Cards handle Escape with their own Cancel action.
            if action == .closeScore, let panels = app?.shell.panels,
               panels.panel != nil, panels.sharing == nil { continue }
            let command = binding.keyCommand(action: #selector(handleShortcut(_:)))
            command.discoverabilityTitle = action.title
            commands.append(command)
        }
        return commands
    }

    @objc private func handleAnnotationShortcut(_ command: UIKeyCommand) {
        let binding = KeyBinding(command.input ?? "", flags: command.modifierFlags)
        guard viewIfLoaded?.window?.isKeyWindow == true, let annotations, let app,
              let tool = annotationCommands.first(where: { $0.key == binding })?.action else { return }
        switch tool {
        case .preset(let index):
            annotations.selectPreset(annotations.presets[index], in: app.shell, fromKeyboard: true)
        case .ruler: annotations.isRulerActive.toggle()
        case .lasso: annotations.tool = .lasso
        case .text: annotations.tool = .text
        case .eraser: annotations.tool = .eraser
        case .undo: if annotations.canUndo { annotations.undoManager?.undo() }
        case .redo: if annotations.canRedo { annotations.undoManager?.redo() }
        }
    }

    @objc private func handleShortcut(_ command: UIKeyCommand) {
        let binding = KeyBinding(command.input ?? "", flags: command.modifierFlags)
        guard let action = ShortcutStore.shared.action(for: binding) else { return }
        perform(action)
    }

    private func perform(_ action: ShortcutAction) {
        guard let app, app.tabs.active === model else { return }
        app.performShortcut(action, inReader: performReaderShortcut)
    }

    private func performReaderShortcut(_ action: ShortcutAction) {
        let turning: Set<ShortcutAction> = [.previousPage, .nextPage, .partialTurns]
        if turning.contains(action), editor != nil, !ShortcutStore.shared.allowsTurnsWhileEditing { return }
        switch action {
        case .nextPage: turn(.next)
        case .partialTurns: turnPartial(.next)
        case .previousPage: turn(.previous)
        case .nextScore: _ = model.onFlip(.next, nil)
        case .previousScore: _ = model.onFlip(.previous, nil)
        case .flagPage: model.toggleFlag()
        default: break
        }
    }

}

extension ShortcutAction {
    var allowedDuringPerformance: Bool {
        switch self {
        case .nextPage, .previousPage, .partialTurns, .perform: true
        default: false
        }
    }
}

extension ReaderViewController: @preconcurrency UIEditMenuInteractionDelegate {
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willPresentMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        pendingTap?.cancel()
        taps.menuVisible = true
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        animator.addCompletion { [weak self] in
            self?.taps.menuVisible = false
            self?.taps.consume(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let app else { return nil }
        let target = ReaderMenuTarget(app: app, reader: model)
        let page = model.physicalPage
        let asking = interaction !== pageMenu
        @MainActor func item(_ title: String, _ symbol: String? = nil,
                             _ perform: @escaping @MainActor (ReaderMenuTarget) -> Void) -> UIAction {
            UIAction(title: title, image: symbol.flatMap { UIImage(systemName: $0) }) { [weak self] _ in
                guard let self, self.viewIfLoaded?.window != nil, !self.options.performanceMode,
                      self.model.physicalPage == page, asking || self.options.contextualMenus else { return }
                perform(target)
            }
        }

        if asking {
            return UIMenu(children: ShortcutAction.askMenu.map { action in
                item(action.title) { $0.perform(action, fromGesture: true) }
            })
        }

        let flagged = model.isCurrentPageFlagged
        let palette = UIMenu(options: .displayInline, children: [
            item("Info", "info.circle") { $0.perform(.metadata) },
            item(flagged ? "Unflag" : "Flag", flagged ? "flag.slash" : "flag") { $0.toggleFlag(ifCurrently: flagged) },
            item("Share", "square.and.arrow.up") { $0.perform(.share) }
        ])
        palette.preferredElementSize = .small

        var navigation: [UIAction] = []
        if !app.isSecondaryWindow {
            navigation.append(item("Show In Library", "doc.text.magnifyingglass") { $0.perform(.showInLibrary) })
            navigation.append(item("New Tab", ReaderMenuTarget.tabSymbol) { $0.perform(.newTab) })
        }
        if UIApplication.shared.supportsMultipleScenes {
            navigation.append(item("New Window", ReaderMenuTarget.windowSymbol) {
                $0.withActiveReader(ReaderMenuTarget.openWindow)
            })
        }

        let editors = ReaderMenuTarget.editors.map { tool in
            item(tool.title, tool.readerMenuSymbol) { target in
                target.withActiveReader { app, _ in runTool(tool, in: app) }
            }
        }
        var setlists: [UIAction] = []
        if let recent = app.recentSetlist(for: model.score), let id = recent.id {
            setlists.append(item("Add To “\(recent.title)”", "text.badge.checkmark") { target in
                target.withActiveReader { app, reader in
                    guard let current = app.recentSetlist(for: reader.score), current.id == id else { return }
                    app.addToSetlist([reader.score], to: current)
                }
            })
        }
        setlists.append(item("Add To Setlist…", "text.badge.plus") { target in
            target.withActiveReader { app, reader in app.addToSetlist([reader.score]) }
        })
        let sections = [navigation, editors, setlists].filter { !$0.isEmpty }
        return UIMenu(children: [palette] + sections.map { UIMenu(options: .displayInline, children: $0) })
    }
}

/// The first tap toggles controls immediately. If UIKit recognizes a double
/// tap, closing Display Options restores the state from before that tap.
struct ReaderTapSequence {
    private var previous: (position: ReadingPosition, controls: Bool, time: TimeInterval)?
    private var suppressUntil: TimeInterval = 0
    var menuVisible = false

    func accepts(_ now: TimeInterval) -> Bool { !menuVisible && now >= suppressUntil }

    func initialControls(position: ReadingPosition, now: TimeInterval) -> Bool? {
        guard let previous, previous.position == position, now - previous.time <= 0.5 else { return nil }
        return previous.controls
    }

    mutating func beginCentre(position: ReadingPosition, controls: Bool, now: TimeInterval) -> Bool {
        guard initialControls(position: position, now: now) == nil else { return false }
        previous = (position, controls, now)
        return true
    }

    mutating func consume(at now: TimeInterval) {
        previous = nil
        // The native recognizer and the second single can fire in either order.
        suppressUntil = now + 0.05
    }
}
