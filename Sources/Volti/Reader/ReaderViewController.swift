import UIKit

private enum TapZone {
    case left, centre, right

    static let sideFraction: CGFloat = 0.25

    init(fraction: CGFloat) {
        if fraction < Self.sideFraction { self = .left }
        else if fraction > 1 - Self.sideFraction { self = .right }
        else { self = .centre }
    }
}

@MainActor
final class ReaderViewController: UIViewController, UIGestureRecognizerDelegate {
    private static let centreTapDelay: Duration = .milliseconds(280)
    private static let maximumPixelEdge: CGFloat = 4096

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

    init(model: ReaderModel, renderer: PageRenderer, options: ViewingOptions) {
        self.model = model
        self.renderer = renderer
        self.options = options
        position = ReadingPosition(page: min(model.currentPage, renderer.pageCount - 1), half: model.isHalfStep)
        super.init(nibName: nil, bundle: nil)
        model.jump = { [weak self] in self?.go(to: $0) }
        model.turn = { [weak self] in self?.turn($0) }
        model.tap = { [weak self] in self?.handleTap(atFraction: $0) }
        model.doubleTap = { [weak self] in self?.handleDoubleTap(atFraction: $0) }
        model.swipe = { [weak self] in self?.handleSwipe($0) }
        model.reclaimKeyboardFocus = { [weak self] in self?.becomeFirstResponder() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(white: 0.86, alpha: 1) }
        host.frame = view.bounds
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.clipsToBounds = true
        view.addSubview(host)
        sepiaOverlay.backgroundColor = UIColor(red: 0.96, green: 0.86, blue: 0.68, alpha: 1)
        sepiaOverlay.layer.compositingFilter = "multiplyBlendMode"
        sepiaOverlay.isUserInteractionEnabled = false
        sepiaOverlay.isHidden = !options.sepia
        sepiaOverlay.frame = view.bounds
        sepiaOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(sepiaOverlay)
        installGestures()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reclaimFocus), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != laidOutSize, view.bounds.width > 0 else { return }
        let wasAtBottom = canvas?.isAtBottom == true && canvas?.geometry.scrollsVertically == true
        laidOutSize = view.bounds.size
        show(position, direction: nil, anchor: wasAtBottom ? .bottom : .top)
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
        SpreadLayout(container: view.bounds.size, options: options, isHalfStep: half)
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

    private func show(_ requested: ReadingPosition, direction: TurnDirection?, anchor: ScrollAnchor = .top) {
        var target = requested
        let current = layout(half: false)
        target.page = max(0, min(renderer.pageCount - 1, target.page))
        if !current.usesHalfPage || target.page + 1 >= renderer.pageCount { target.half = false }
        position = target

        let spread = geometry(for: target, anchor: anchor)
        let newCanvas = PageCanvas(frame: host.bounds, pages: spread.pages, geometry: spread.geometry)
        newCanvas.onZoomSettled = { [weak self] canvas in self?.populate(canvas, zoom: canvas.zoomScale) }
        renderToken.cancel()
        renderToken = RenderToken()
        populate(newCanvas, zoom: 1)
        transition(to: newCanvas, direction: direction)
        model.positionDidChange(target)
        prefetchNeighbours()
    }

    private func populate(_ target: PageCanvas, zoom: CGFloat) {
        let token = renderToken
        for (slot, page) in zip(target.slots, target.pages) {
            let size = pixelSize(slot.bounds.size, zoom: zoom)
            if let cached = renderer.cachedImage(index: page, pixelSize: size) {
                slot.image = cached
                continue
            }
            if slot.image == nil { slot.image = renderer.cachedPreview(index: page) }
            Task { [renderer, weak slot] in
                if slot?.image == nil {
                    let preview = await renderer.preview(index: page, pixelSize: size, token: token)
                    if slot?.image == nil { slot?.image = preview }
                }
                if let full = await renderer.image(index: page, pixelSize: size, token: token) { slot?.image = full }
            }
        }
    }

    private func transition(to newCanvas: PageCanvas, direction: TurnDirection?) {
        let old = canvas
        canvas = newCanvas
        newCanvas.frame = host.bounds
        guard let old, let direction, options.pageTransition != .none else {
            host.addSubview(newCanvas)
            old?.removeFromSuperview()
            return
        }
        let sign: CGFloat = direction == .next ? 1 : -1
        switch options.pageTransition {
        case .fade:
            newCanvas.alpha = 0
            host.addSubview(newCanvas)
            UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut]) {
                newCanvas.alpha = 1
            } completion: { _ in old.removeFromSuperview() }
        case .slide:
            let distance = host.bounds.width
            newCanvas.transform = CGAffineTransform(translationX: sign * distance, y: 0)
            host.addSubview(newCanvas)
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                newCanvas.transform = .identity
                old.transform = CGAffineTransform(translationX: -sign * distance, y: 0)
            } completion: { _ in old.removeFromSuperview() }
        case .curl:
            let curl: UIView.AnimationOptions = direction == .next ? .transitionCurlUp : .transitionCurlDown
            UIView.transition(with: host, duration: 0.4, options: curl) {
                self.host.addSubview(newCanvas)
                old.removeFromSuperview()
            }
        case .none:
            break
        }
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
        let clamped = max(0, min(renderer.pageCount - 1, index))
        guard clamped != position.page || position.half else { return }
        show(ReadingPosition(page: clamped), direction: nil)
    }

    func turn(_ direction: TurnDirection) {
        guard let canvas else { return }
        let scrolls = layout(half: false).scrollsLandscape
        switch direction {
        case .next:
            if scrolls && !canvas.isAtBottom {
                canvas.scrollToBottom(animated: true)
            } else if let next = rules.next(after: position) {
                show(next, direction: .next)
            } else {
                flip(.next)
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
        _ = model.onFlip(direction)
    }

    // MARK: Touch

    private func installGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        view.addGestureRecognizer(doubleTap)

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.6
        hold.delegate = self
        view.addGestureRecognizer(hold)

        for (direction, selector) in [
            (UISwipeGestureRecognizer.Direction.left, #selector(handleSwipeLeft)),
            (.right, #selector(handleSwipeRight)),
        ] {
            let swipe = UISwipeGestureRecognizer(target: self, action: selector)
            swipe.direction = direction
            swipe.delegate = self
            view.addGestureRecognizer(swipe)
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    private func fraction(of recognizer: UITapGestureRecognizer) -> CGFloat {
        recognizer.location(in: view).x / max(1, view.bounds.width)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        handleTap(atFraction: fraction(of: recognizer))
    }

    private func handleTap(atFraction fraction: CGFloat) {
        guard ProcessInfo.processInfo.systemUptime >= suppressTapsUntil else { return }
        let zone = TapZone(fraction: fraction)
        if canvas?.isZoomed != true, zone != .centre {
            perform(zone)
            return
        }
        pendingTap?.cancel()
        pendingTap = Task { [weak self] in
            try? await Task.sleep(for: Self.centreTapDelay)
            guard !Task.isCancelled else { return }
            self?.perform(zone)
        }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        handleDoubleTap(atFraction: fraction(of: recognizer))
    }

    private func handleDoubleTap(atFraction fraction: CGFloat) {
        pendingTap?.cancel()
        suppressTapsUntil = ProcessInfo.processInfo.systemUptime + 0.05
        if canvas?.isZoomed == true {
            canvas?.resetZoom()
        } else if TapZone(fraction: fraction) == .centre {
            model.onShowDisplayOptions()
        }
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { model.onAnnotate() }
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

    private func handleSwipe(_ direction: TurnDirection) {
        if canvas?.isZoomed != true { turn(direction) }
    }

    // MARK: Keyboard and pedals

    override var canBecomeFirstResponder: Bool { true }

    @objc private func reclaimFocus() { becomeFirstResponder() }

    override var keyCommands: [UIKeyCommand]? {
        let next = [UIKeyCommand.inputRightArrow, UIKeyCommand.inputDownArrow, " ", "\r", UIKeyCommand.inputPageDown]
        let previous = [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp]
        return next.map { makeCommand($0, #selector(handleNextKey)) }
            + previous.map { makeCommand($0, #selector(handlePreviousKey)) }
    }

    private func makeCommand(_ input: String, _ action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func handleNextKey() { turn(.next) }
    @objc private func handlePreviousKey() { turn(.previous) }
}
