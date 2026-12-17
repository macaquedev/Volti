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

/// Each profile stores custom keys alongside any inherited shortcuts.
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

    struct Bindings {
        let defaults: [KeyBinding]
        var custom: [KeyBinding]
    }

    func bindings(for action: ShortcutAction) -> Bindings {
        let defaults = action.defaultBindings
        var directed = defaults
        if let first = defaults.first, first == .arrowLeft || first == .arrowRight {
            directed[0] = first == .arrowLeft ? .arrowRight : .arrowLeft
        }
        let current = rightToLeft ? directed : defaults
        guard let saved = overrides[action.rawValue] else {
            return Bindings(defaults: current, custom: [])
        }
        // Existing profiles store the defaults at the time of assignment as a prefix.
        // Prefix-free overrides (including an empty list) explicitly disable them.
        guard overrides[disabledKey(for: action)] == nil,
              saved.starts(with: defaults) || saved.starts(with: directed) else {
            return Bindings(defaults: [], custom: saved)
        }
        return Bindings(defaults: current, custom: Array(saved.dropFirst(defaults.count)))
    }

    private func rebuildRouting() {
        var keys: [KeyBinding] = []
        var owners: [KeyBinding: ShortcutAction] = [:]
        func claim(_ key: KeyBinding, for action: ShortcutAction) {
            guard owners[key] == nil else { return }
            keys.append(key)
            owners[key] = action
        }
        let groups = ShortcutAction.allCases.map { ($0, bindings(for: $0)) }
        for (action, bindings) in groups {
            for key in bindings.custom { claim(key, for: action) }
        }
        for (action, bindings) in groups {
            for key in bindings.defaults { claim(key, for: action) }
        }
        // Old profiles can disable just one turn direction. Use a free opposite
        // arrow only if the remaining default has been claimed by a shortcut.
        for (action, bindings) in groups where action == .previousPage || action == .nextPage {
            if let arrow = bindings.defaults.first, owners[arrow] != action {
                claim(arrow == .arrowLeft ? .arrowRight : .arrowLeft, for: action)
            }
        }
        routing = (keys, owners)
    }

    /// An explicit assignment can shadow a default, but never another assignment.
    @discardableResult
    func add(_ binding: KeyBinding, to action: ShortcutAction) -> ShortcutAction? {
        if let owner = self.action(for: binding), bindings(for: owner).custom.contains(binding) { return owner }
        var group = bindings(for: action)
        group.custom.append(binding)
        store(group, for: action)
        return nil
    }

    func remove(_ key: KeyBinding?, from action: ShortcutAction, expected: [KeyBinding]) {
        var group = bindings(for: action)
        guard group.custom == expected, !expected.isEmpty else { return }
        if let key {
            group.custom.removeAll { $0 == key }
        } else {
            group.custom.removeAll()
        }
        store(group, for: action)
    }

    func reset() {
        overrides = [:]
        allowsTurnsWhileEditing = false
        persist()
    }

    func action(for binding: KeyBinding) -> ShortcutAction? { routing.owners[binding] }

    var allBindings: [KeyBinding] { routing.bindings }

    // Older readers ignore unknown dictionary keys. Mark explicit-only groups
    // so adding their original key back cannot silently re-enable defaults.
    private func disabledKey(for action: ShortcutAction) -> String { "disabled." + action.rawValue }

    private func store(_ group: Bindings, for action: ShortcutAction) {
        let inherits = !group.defaults.isEmpty || action.defaultBindings.isEmpty
        var updated = overrides
        updated[action.rawValue] = inherits && group.custom.isEmpty ? nil : group.defaults + group.custom
        updated[disabledKey(for: action)] = inherits || group.custom.isEmpty ? nil : []
        overrides = updated
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(overrides), forKey: Self.defaultsKey)
    }
}
