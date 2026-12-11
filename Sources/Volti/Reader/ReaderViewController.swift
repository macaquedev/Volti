import UIKit

@MainActor
final class ReaderViewController: UIViewController, UIGestureRecognizerDelegate {
    private let model: ReaderModel
    private let renderer: PageRenderer
    private var pageView: PageScrollView?
    private var pageIndex: Int
    private var laidOutSize: CGSize = .zero
    private var loadTask: Task<Void, Never>?

    init(model: ReaderModel, renderer: PageRenderer) {
        self.model = model
        self.renderer = renderer
        pageIndex = model.currentPage
        super.init(nibName: nil, bundle: nil)
        model.jump = { [weak self] in self?.go(to: $0) }
        model.turn = { [weak self] in self?.turn($0) }
        model.reclaimKeyboardFocus = { [weak self] in self?.becomeFirstResponder() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        installGestures()
        NotificationCenter.default.addObserver(
            self, selector: #selector(reclaimFocus), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != laidOutSize, view.bounds.width > 0 else { return }
        laidOutSize = view.bounds.size
        showPage(pageIndex, anchor: pageView?.isAtBottom == true && pageView?.fitsWholePage == false ? .bottom : .top)
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: Paging

    private enum Anchor { case top, bottom }

    private var isLandscape: Bool { view.bounds.width > view.bounds.height }

    private func pixelSize(for index: Int) -> CGSize {
        let size = PageScrollView.pageSize(
            aspect: renderer.aspect(of: index), in: view.bounds.size, fitsWholePage: !isLandscape)
        let scale = view.window?.screen.scale ?? UITraitCollection.current.displayScale
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    private func showPage(_ index: Int, anchor: Anchor) {
        loadTask?.cancel()
        pageIndex = index

        let newView = PageScrollView(frame: view.bounds, aspect: renderer.aspect(of: index), fitsWholePage: !isLandscape)
        newView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(newView, at: 0)
        pageView?.removeFromSuperview()
        pageView = newView
        newView.layoutIfNeeded()
        if anchor == .bottom { newView.scrollToBottom(animated: false) }

        let size = pixelSize(for: index)
        if let cached = renderer.cachedImage(index: index, pixelSize: size) {
            newView.imageView.image = cached
        } else {
            if let preview = renderer.cachedPreview(index: index) { newView.imageView.image = preview }
            loadTask = Task { [renderer] in
                if newView.imageView.image == nil {
                    let preview = await renderer.preview(index: index, pixelSize: size)
                    if !Task.isCancelled, newView === pageView, newView.imageView.image == nil { newView.imageView.image = preview }
                }
                let image = await renderer.image(index: index, pixelSize: size)
                guard !Task.isCancelled, newView === pageView else { return }
                newView.imageView.image = image
            }
        }
        model.pageDidChange(to: index)
        prefetchNeighbours()
    }

    private func prefetchNeighbours() {
        renderer.prefetch([pageIndex + 1, pageIndex - 1, pageIndex + 2].map { ($0, pixelSize(for: $0)) })
    }

    func go(to index: Int) {
        let clamped = max(0, min(renderer.pageCount - 1, index))
        guard clamped != pageIndex else { return }
        showPage(clamped, anchor: .top)
    }

    func turn(_ direction: TurnDirection) {
        guard let pageView else { return }
        switch direction {
        case .next:
            if !pageView.fitsWholePage && !pageView.isAtBottom {
                pageView.scrollToBottom(animated: true)
            } else if pageIndex < renderer.pageCount - 1 {
                showPage(pageIndex + 1, anchor: .top)
            }
        case .previous:
            if !pageView.fitsWholePage && !pageView.isAtTop {
                pageView.scrollToTop(animated: true)
            } else if pageIndex > 0 {
                showPage(pageIndex - 1, anchor: pageView.fitsWholePage ? .top : .bottom)
            }
        }
    }

    // MARK: Touch

    private func installGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)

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

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let fraction = recognizer.location(in: view).x / view.bounds.width
        switch fraction {
        case ..<(1.0 / 3): turn(.previous)
        case (2.0 / 3)...: turn(.next)
        default: model.isOverlayVisible.toggle()
        }
    }

    @objc private func handleSwipeLeft() { turn(.next) }
    @objc private func handleSwipeRight() { turn(.previous) }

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
