import Foundation

func checkTabHistory() {
    // Two independent readers of the same PDF at different pages.
    let original = UUID(), second = UUID()
    var tabs = [original]
    var pages = [original: 4, second: 4]
    var history = TabHistory<Int>()
    func close(_ id: UUID) -> Int? {
        guard let index = tabs.firstIndex(of: id), tabs.count > 1 else { return nil }
        tabs.remove(at: index)
        return pages.removeValue(forKey: id)
    }
    func reopen(_ page: Int) -> UUID {
        let id = UUID()
        tabs.append(id)
        pages[id] = page
        return id
    }
    func undo() { history.replay(.undo, close: close, reopen: reopen) }
    func redo() { history.replay(.redo, close: close, reopen: reopen) }
    var undoTitle: String? { history.title(.undo, canClose: tabs.count > 1) }
    var redoTitle: String? { history.title(.redo, canClose: tabs.count > 1) }

    tabs.append(second)
    history.record(second)
    pages[second] = 3
    history.replay(.undo, close: { _ in nil }, reopen: reopen)
    precondition(undoTitle == "Undo Open Tab" && redoTitle == nil)
    undo()
    precondition(tabs == [original] && redoTitle == "Redo Open Tab")
    redo()
    precondition(tabs.map { pages[$0]! } == [4, 3])

    // Closing the inactive first tab, then undoing twice, must remove
    // the second logical tab even after the first reopens at the end.
    history.record(original, closed: close(original)!)
    precondition(undoTitle == "Undo Close Tab")
    history.replay(.undo, close: close, reopen: { _ in nil })
    precondition(undoTitle == "Undo Close Tab")
    undo()
    precondition(tabs.map { pages[$0]! } == [3, 4])
    precondition(undoTitle == "Undo Open Tab" && redoTitle == "Redo Close Tab")
    undo()
    precondition(tabs.count == 1 && pages[tabs[0]] == 4)
    redo()

    // Same logical tab now displays a different score on page 1.
    let old = tabs[1], replacement = UUID()
    history.replace(old, with: replacement)
    tabs[1] = replacement
    pages[replacement] = 1
    undo()
    redo()
    precondition(tabs.map { pages[$0]! } == [4, 1] && redoTitle == "Redo Close Tab")
    redo()
    precondition(tabs.count == 1 && pages[tabs[0]] == 1)

    history.discardClosed { $0 == 4 }
    precondition(undoTitle == nil && redoTitle == nil) // can't close the last tab
    let third = reopen(2)
    history.record(third)
    undo()
    history.record(reopen(3))
    precondition(redoTitle == nil)
    history.forget(tabs[1])
    precondition(history.title(.undo, canClose: true) == "Undo Open Tab")
    history.forget(tabs[0])
    precondition(history.title(.undo, canClose: true) == nil)
    print("PASS: tab undo and redo track duplicate pages, replacement, inactive close, failed saves and pruning")
}
