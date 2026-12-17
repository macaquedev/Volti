import Observation
import UIKit

struct KeyBinding: Codable, Hashable {
    var input: String
    var flags: Int = 0

    init(_ input: String, flags: UIKeyModifierFlags = []) {
        self.input = input
        self.flags = flags.rawValue
    }

    static let arrowLeft = KeyBinding(UIKeyCommand.inputLeftArrow)
    static let arrowRight = KeyBinding(UIKeyCommand.inputRightArrow)
    static let arrowUp = KeyBinding(UIKeyCommand.inputUpArrow)
    static let arrowDown = KeyBinding(UIKeyCommand.inputDownArrow)
    static let pageUp = KeyBinding(UIKeyCommand.inputPageUp)
    static let pageDown = KeyBinding(UIKeyCommand.inputPageDown)

    static func command(_ key: String, shift: Bool = false) -> KeyBinding {
        KeyBinding(key, flags: shift ? [.command, .shift] : .command)
    }

    var modifierFlags: UIKeyModifierFlags { UIKeyModifierFlags(rawValue: flags) }

    @MainActor func keyCommand(action: Selector) -> UIKeyCommand {
        let command = UIKeyCommand(input: input, modifierFlags: modifierFlags, action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    var display: String {
        let modifiers = modifierFlags
        var text = ""
        if modifiers.contains(.control) { text += "^" }
        if modifiers.contains(.alternate) { text += "\u{2325}" }
        if modifiers.contains(.shift) { text += "\u{21E7}" }
        if modifiers.contains(.command) { text += "\u{2318}" }
        let glyphs: [String: String] = [
            UIKeyCommand.inputLeftArrow: "\u{2190}", UIKeyCommand.inputRightArrow: "\u{2192}",
            UIKeyCommand.inputUpArrow: "\u{2191}", UIKeyCommand.inputDownArrow: "\u{2193}",
            UIKeyCommand.inputPageUp: "\u{21DE}", UIKeyCommand.inputPageDown: "\u{21DF}",
            UIKeyCommand.inputEscape: "\u{238B}", UIKeyCommand.inputDelete: "\u{232B}",
            "\t": "\u{21E5}", "\r": "\u{21A9}\u{FE0E}", " ": "\u{2423}",
        ]
        return text + (glyphs[input] ?? input.uppercased())
    }
}

/// Recheck the mode at dispatch. A key can arrive after a panel or text
/// field has replaced the reader that registered it.
enum ReaderKeyMode: Equatable {
    case reader, performance, card, annotation(turns: Bool), blocked

    func accepts(_ action: ShortcutAction) -> Bool {
        switch self {
        case .reader: true
        case .performance: action.allowedDuringPerformance
        case .card: action == .search
        case .annotation(let turns): turns && action.isPageTurn
        case .blocked: false
        }
    }
}

/// Key bindings per action. Defaults apply until an action is edited; removing a default stores an empty override.
@MainActor
@Observable
final class ShortcutStore {
    static let shared = ShortcutStore()
    private static let defaultsKey = "shortcuts.bindings"
    private static let annotationTurnsKey = "setting.turnsInAnnotationMode"

    private var routing: (bindings: [KeyBinding], owners: [KeyBinding: ShortcutAction]) = ([], [:])
    private var overrides: [String: [KeyBinding]] {
        didSet { rebuildRouting() }
    }

    var rightToLeft = false {
        didSet { if oldValue != rightToLeft { rebuildRouting() } }
    }

    var allowsTurnsWhileEditing: Bool {
        didSet { UserDefaults.standard.set(allowsTurnsWhileEditing, forKey: Self.annotationTurnsKey) }
    }

    private init() {
        overrides = [:]
        allowsTurnsWhileEditing = false
        reload()
    }

    func reload() {
        let data = UserDefaults.standard.data(forKey: Self.defaultsKey)
        overrides = data.flatMap { try? JSONDecoder().decode([String: [KeyBinding]].self, from: $0) } ?? [:]
        allowsTurnsWhileEditing = UserDefaults.standard.bool(forKey: Self.annotationTurnsKey)
    }

    func bindings(for action: ShortcutAction) -> [KeyBinding] {
        overrides[action.rawValue] ?? defaults(for: action)
    }

    // Only the two unmodified horizontal defaults follow the reading direction.
    // An explicit assignment always wins, even after a profile or direction change.
    private func defaults(for action: ShortcutAction) -> [KeyBinding] {
        guard action == .previousPage || action == .nextPage else { return action.defaultBindings }
        return action.defaultBindings.compactMap { key in
            guard key == .arrowLeft || key == .arrowRight else { return key }
            let opposite: KeyBinding = key == .arrowLeft ? .arrowRight : .arrowLeft
            let choices = rightToLeft ? [opposite, key] : [key, opposite]
            return choices.first { candidate in
                !overrides.contains { owner, keys in owner != action.rawValue && keys.contains(candidate) }
            }
        }
    }

    func isCustomised(_ action: ShortcutAction) -> Bool { overrides[action.rawValue] != nil }

    // Build once per edit or profile reload. Keep the first owner in display order
    // if a saved override collides with another binding or a newly added default.
    private func rebuildRouting() {
        var keys: [KeyBinding] = []
        var owners: [KeyBinding: ShortcutAction] = [:]
        for action in ShortcutAction.allCases {
            for key in bindings(for: action) where owners[key] == nil {
                keys.append(key)
                owners[key] = action
            }
        }
        routing = (keys, owners)
    }

    /// Returns the action already using the binding, in which case nothing changes.
    @discardableResult
    func add(_ binding: KeyBinding, to action: ShortcutAction) -> ShortcutAction? {
        if let owner = self.action(for: binding) { return owner }
        store(bindings(for: action) + [binding], for: action)
        return nil
    }

    func removeAll(from action: ShortcutAction) { store([], for: action) }

    func reset() {
        overrides = [:]
        allowsTurnsWhileEditing = false
        persist()
    }

    func action(for binding: KeyBinding) -> ShortcutAction? { routing.owners[binding] }

    var allBindings: [KeyBinding] { routing.bindings }

    private func store(_ bindings: [KeyBinding], for action: ShortcutAction) {
        if bindings == defaults(for: action) { overrides[action.rawValue] = nil } else { overrides[action.rawValue] = bindings }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(overrides), forKey: Self.defaultsKey)
    }
}
