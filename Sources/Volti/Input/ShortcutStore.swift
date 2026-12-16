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

/// Key bindings per action. Defaults apply until an action is edited; removing a default stores an empty override.
@MainActor
@Observable
final class ShortcutStore {
    static let shared = ShortcutStore()
    private static let defaultsKey = "shortcuts.bindings"
    private static let annotationTurnsKey = "setting.turnsInAnnotationMode"

    private var overrides: [String: [KeyBinding]]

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

    func bindings(for action: ShortcutAction) -> [KeyBinding] { overrides[action.rawValue] ?? action.defaultBindings }

    func isCustomised(_ action: ShortcutAction) -> Bool { overrides[action.rawValue] != nil }

    func owner(of binding: KeyBinding) -> ShortcutAction? {
        ShortcutAction.allCases.first { bindings(for: $0).contains(binding) }
    }

    /// Returns the action already using the binding, in which case nothing changes.
    @discardableResult
    func add(_ binding: KeyBinding, to action: ShortcutAction) -> ShortcutAction? {
        if let owner = owner(of: binding) { return owner }
        store(bindings(for: action) + [binding], for: action)
        return nil
    }

    func removeAll(from action: ShortcutAction) { store([], for: action) }

    func reset() {
        overrides = [:]
        allowsTurnsWhileEditing = false
        persist()
    }

    func action(for binding: KeyBinding) -> ShortcutAction? { owner(of: binding) }

    var allBindings: [KeyBinding] { ShortcutAction.allCases.flatMap { bindings(for: $0) } }

    private func store(_ bindings: [KeyBinding], for action: ShortcutAction) {
        if bindings == action.defaultBindings { overrides[action.rawValue] = nil } else { overrides[action.rawValue] = bindings }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(overrides), forKey: Self.defaultsKey)
    }
}

/// Where the reader sends actions it cannot perform itself (menus, tabs, tools).
@MainActor
final class ShortcutCenter {
    static let shared = ShortcutCenter()
    var shellHandler: ((ShortcutAction) -> Void)?
}
