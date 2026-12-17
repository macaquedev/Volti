import Foundation

@main
enum RearrangementDraftChecks {
    static func main() {
        let portrait = RearrangementGrid(width: 1024)
        precondition(portrait.count == 4 && portrait.gap == 64)
        precondition(RearrangementGrid.preview == CGSize(width: 475, height: 620))
        precondition(RearrangementGrid(width: 768).count == 3)
        precondition(RearrangementGrid(width: 300).count == 1)
        var draft = RearrangementDraft([1, 2, 3, 4])
        let ids = draft.sections[0].cards.map(\.id)
        func contents() -> [[Int]] { draft.output { source, _ in source } }
        func angles() -> [[Int]] { draft.output { _, angle in angle } }

        draft.split(before: ids[0])
        draft.remove(UUID())
        precondition(!draft.canUndo)
        draft.rotate(ids[2])
        draft.duplicate(ids[2])
        let copy = draft.sections[0].cards[3]
        precondition(copy.id != ids[2] && !copy.inserted)
        precondition(contents() == [[1, 2, 3, 3, 4]] && angles() == [[0, 0, 90, 90, 0]])
        draft.rotate(by: -90)
        precondition(angles() == [[270, 270, 0, 0, 270]])
        precondition(!draft.canUndo)
        draft.rotate(by: 90)
        precondition(angles() == [[0, 0, 90, 90, 0]])
        draft.split(before: ids[1])
        let second = draft.sections[1].id
        draft.split(before: ids[1])
        precondition(contents() == [[1], [2, 3, 3, 4]])
        draft.join(second)
        precondition(contents() == [[1, 2, 3, 3, 4]])
        draft.split(before: ids[1])
        precondition(!draft.move([ids[1], UUID()], onto: ids[0]))
        precondition(!draft.move([ids[0], ids[0]], onto: ids[3]))
        precondition(!draft.move([ids[0]], onto: ids[0]))
        precondition(draft.move([ids[3], ids[1]], onto: ids[0]))
        precondition(contents() == [[4, 2, 1], [3, 3]])
        draft.remove(ids[0])
        precondition(draft.canUndo)
        draft.rotate(ids[2])
        draft.undoDeletion()
        precondition(!draft.canUndo && contents() == [[4, 2], [3, 3]])
        draft.reset()
        draft.split(before: ids[1])
        draft.duplicate(ids[2])
        let newCopy = draft.sections[1].cards[2]
        draft.remove(ids[0])
        precondition(draft.canUndo && contents() == [[2, 3, 3, 4]])
        draft.undoDeletion()
        precondition(!draft.canUndo && contents() == [[1], [2, 3, 3, 4]])
        precondition(draft.move([ids[0]], onto: newCopy.id))
        precondition(contents() == [[2, 3, 3, 1, 4]])
        draft.append([5, 6])
        precondition(draft.sections[0].cards.suffix(2).allSatisfy(\.inserted))
        precondition(!draft.canUndo)
        draft.reset()
        precondition(!draft.canUndo && draft.sections[0].cards.map(\.id) == ids)
        for id in ids { draft.remove(id) }
        precondition(draft.sections.isEmpty)
        draft.append([5])
        precondition(contents() == [[5]])
        draft.reset()
        precondition(contents() == [[1, 2, 3, 4]] && angles() == [[0, 0, 0, 0]])
        print("PASS: rotations, independent copies, section boundaries, inserts, ordered drops, stale IDs and undo")
    }
}
