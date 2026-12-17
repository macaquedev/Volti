import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Observe contacts without claiming a gesture or requesting coalesced samples.
@MainActor
private final class PencilActivityTracker: UIGestureRecognizer {
    weak var reader: ReaderModel?
    private var contacts = 0

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let reader, view === reader.pencilSurface else { state = .failed; return }
        let pencil = touches.contains { $0.type == .pencil }
        let editing = reader.annotations?.isEditing == true ? reader.annotations : nil
        let protection = editing?.pencilProtection ?? .disabled
        guard pencil || reader.pencilActivity.exit != .never || protection == .pending || protection.showsHand
        else { state = .failed; return }
        contacts += touches.count
        reader.pencilActivity.touching = true
        if pencil { editing?.pencilProtection.pencilContact() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        contacts -= touches.count
        if contacts <= 0 { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let reader, view === reader.pencilSurface { reader.pencilActivity.exit = .never }
        state = .failed
    }

    override func reset() {
        super.reset()
        contacts = 0
        if let reader, view === reader.pencilSurface, reader.pencilActivity.touching {
            reader.pencilActivity.touching = false
        }
    }
}

/// One delegate per reader. No interaction may target a background window or a hidden tab.
@MainActor
final class ReaderPencilInteraction: NSObject, UIPencilInteractionDelegate {
    private let reader: ReaderModel
    private let shell: ShellModel
    private let tabs: TabsModel
    private let settings: ViewingSettings
    private var current: AnnotationTool?
    private var previous: AnnotationTool?

    init(reader: ReaderModel, shell: ShellModel, tabs: TabsModel, settings: ViewingSettings) {
        self.reader = reader
        self.shell = shell
        self.tabs = tabs
        self.settings = settings
    }

    func attach(to view: UIView) {
        if reader.pencilActivity.touching || reader.pencilActivity.hovering || reader.pencilActivity.exit != .never {
            reader.pencilActivity = PencilActivity()
        }
        reader.pencilSurface = view
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        view.addInteraction(interaction)

        let contact = PencilActivityTracker(target: nil, action: nil)
        contact.reader = reader
        contact.delaysTouchesEnded = false
        contact.cancelsTouchesInView = false
        view.addGestureRecognizer(contact)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        view.addGestureRecognizer(hover)
    }

    @objc private func hoverChanged(_ gesture: UIHoverGestureRecognizer) {
        guard gesture.view === reader.pencilSurface else { return }
        let active = gesture.state == .began || gesture.state == .changed
        if reader.pencilActivity.hovering != active { reader.pencilActivity.hovering = active }
    }

    func remember(_ tool: AnnotationTool?) {
        if tool != current {
            previous = current
            current = tool
        }
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        perform(UIPencilInteraction.preferredTapAction, in: interaction)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction, in: interaction) }
    }

    private func perform(_ action: UIPencilPreferredAction, in interaction: UIPencilInteraction) {
        guard action == .switchEraser || action == .switchPrevious,
              interaction.view === reader.pencilSurface, tabs.placeholderTitle == nil,
              let window = interaction.view?.window, window.isKeyWindow,
              window.windowScene?.activationState == .foregroundActive,
              window.rootViewController?.presentedViewController == nil,
              tabs.active === reader, !settings.performanceMode, shell.menus.overlay == nil,
              !shell.panels.isPresented, !shell.showsScoreOptions, !shell.showsDisplayOptions,
              let annotations = reader.annotations else { return }
        if !annotations.isEditing {
            guard UserDefaults.standard.bool(forKey: PencilPreferences.anyTime) else { return }
            reader.beginAnnotating()
        }
        guard annotations.isEditing, !annotations.showsDiscardPrompt, !annotations.showsLayers else { return }
        remember(annotations.tool)
        let presets = annotations.presets
        let fallback = presets.first { $0.kind == .pen }.map { AnnotationTool.preset($0.id) } ?? .eraser
        if action == .switchEraser && annotations.tool != .eraser {
            annotations.tool = .eraser
        } else if case .preset(let id) = previous, !presets.contains(where: { $0.id == id }) {
            annotations.tool = fallback
        } else {
            annotations.tool = previous ?? fallback
        }
        remember(annotations.tool)
    }
}
