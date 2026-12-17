import Foundation

/// Per-window tab operations, independent of Go Back. Only a closed tab
/// retains a snapshot. Closing on replay captures its latest page and queue.
struct TabHistory<Snapshot> {
    enum Direction { case undo, redo }

    private struct Step {
        var id: UUID
        let snapshot: Snapshot? // nil means remove this live reader
    }

    private var undo: [Step] = []
    private var redo: [Step] = []

    func title(_ direction: Direction, canClose: Bool) -> String? {
        guard let step = direction == .undo ? undo.last : redo.last,
              canClose || step.snapshot != nil else { return nil }
        switch direction {
        case .undo: return step.snapshot == nil ? "Undo Open Tab" : "Undo Close Tab"
        case .redo: return step.snapshot == nil ? "Redo Close Tab" : "Redo Open Tab"
        }
    }

    mutating func record(_ id: UUID, closed snapshot: Snapshot? = nil) {
        undo.append(Step(id: id, snapshot: snapshot))
        if undo.count > 32 { undo.removeFirst() }
        redo.removeAll()
    }

    /// A score change and a reopen both replace the reader of the same
    /// logical tab. Never match duplicate readers by score or array index.
    mutating func replace(_ id: UUID, with newID: UUID) {
        for i in undo.indices where undo[i].id == id { undo[i].id = newID }
        for i in redo.indices where redo[i].id == id { redo[i].id = newID }
    }

    mutating func forget(_ id: UUID) {
        undo.removeAll { $0.id == id }
        redo.removeAll { $0.id == id }
    }

    mutating func discardClosed(where invalid: (Snapshot) -> Bool) {
        for step in undo + redo {
            if let snapshot = step.snapshot, invalid(snapshot) { forget(step.id) }
        }
    }

    /// A failed annotation save must leave both stacks unchanged.
    mutating func replay(_ direction: Direction, close: (UUID) -> Snapshot?, reopen: (Snapshot) -> UUID?) {
        guard let step = direction == .undo ? undo.last : redo.last else { return }
        let inverse: Step
        if let snapshot = step.snapshot {
            guard let id = reopen(snapshot) else { return }
            replace(step.id, with: id)
            inverse = Step(id: id, snapshot: nil)
        } else {
            guard let snapshot = close(step.id) else { return }
            inverse = Step(id: step.id, snapshot: snapshot)
        }
        switch direction {
        case .undo:
            undo.removeLast()
            redo.append(inverse)
        case .redo:
            redo.removeLast()
            undo.append(inverse)
        }
    }
}
