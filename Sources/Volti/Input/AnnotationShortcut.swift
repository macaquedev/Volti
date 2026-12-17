enum AnnotationShortcut: Equatable {
    case preset(Int)
    case ruler, lasso, text, eraser, undo, redo

    var title: String {
        switch self {
        case .preset(let index): "Preset \(index + 1)"
        case .ruler: "Ruler"
        case .lasso: "Select"
        case .text: "Text"
        case .eraser: "Eraser"
        case .undo: "Undo"
        case .redo: "Redo"
        }
    }

    typealias Binding = (key: KeyBinding, action: AnnotationShortcut)

    /// Numbers track toolbar positions even when the user reorders presets.
    /// An enabled page-turn key keeps its assignment during annotation.
    @MainActor
    static func bindings(presetCount: Int, store: ShortcutStore) -> [Binding] {
        var bindings: [Binding] = (0..<min(9, presetCount)).map {
            (.command(String($0 + 1)), .preset($0))
        }
        bindings += [
            (.command("r"), .ruler), (.command("l"), .lasso),
            (.command("t"), .text), (.command("e"), .eraser),
            (.command("z"), .undo), (.command("z", shift: true), .redo),
        ]
        guard store.allowsTurnsWhileEditing else { return bindings }
        return bindings.filter { binding in
            switch store.action(for: binding.key) {
            case .previousPage, .nextPage, .partialTurns: false
            default: true
            }
        }
    }
}
