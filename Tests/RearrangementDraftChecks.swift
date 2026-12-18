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
        let frames = portrait.slots(for: draft.sections).cards
        precondition(frames[ids[0]]?.frame == CGRect(x: 36, y: 30, width: 190, height: 248))
        precondition(frames[ids[3]]?.frame.midX == 893)
        precondition(RearrangementGrid(width: 768).slots(for: draft.sections).cards[ids[3]]?.frame.minY == 308)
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
        precondition(portrait.slots(for: draft.sections).cards[ids[1]]?.frame.minY == 338)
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
        checkSelectionMove()
        checkDrag()
        checkPickupOrder()
        checkPickupSections()
        checkSectionTargets()
        checkStalePickup()
    }

    static func checkSelectionMove() {
        var draft = RearrangementDraft([1, 2, 3, 4])
        let ids = draft.sections[0].cards.map(\.id)
        let original = ids[1]
        draft.duplicate(original)
        let laterCopy = draft.sections[0].cards[2].id
        draft.duplicate(original)
        let anchor = draft.sections[0].cards[2].id
        draft.rotate(laterCopy, by: 180)
        draft.rotate(anchor)
        draft.split(before: laterCopy)

        let selection = [laterCopy, original]
        func occurrenceOrder() -> [[UUID]] { draft.sections.map { $0.cards.map(\.id) } }
        let beforeDeletion = [[ids[0], original, anchor], [laterCopy, ids[2], ids[3]]]
        draft.remove(ids[3])
        let afterDeletion = [[ids[0], original, anchor], [laterCopy, ids[2]]]
        precondition(occurrenceOrder() == afterDeletion && draft.canUndo)
        precondition(!draft.move(selection, onto: ids[3]), "A deleted target must refuse the entire move")
        precondition(occurrenceOrder() == afterDeletion && draft.canUndo)
        precondition(!draft.move([laterCopy, ids[3]], onto: anchor), "A stale selection must refuse the entire move")
        precondition(occurrenceOrder() == afterDeletion && draft.canUndo)
        draft.undoDeletion()
        precondition(occurrenceOrder() == beforeDeletion && !draft.canUndo)

        precondition(draft.move(selection, onto: anchor), "Distinct occurrences of one source page can move together")
        precondition(occurrenceOrder() == [[ids[0], laterCopy, original, anchor], [ids[2], ids[3]]])
        precondition(draft.output { source, _ in source } == [[1, 2, 2, 2], [3, 4]])
        precondition(draft.output { _, rotation in rotation } == [[0, 180, 0, 90], [0, 0]])
        print("PASS: occurrence pickup order and deletion undo after refused multi-card moves")
    }

    static func checkDrag() {
        let center = CGPoint(x: 131, y: 154)
        let start = CGPoint(x: 130, y: 100)
        var drag = RearrangementGrid.Drag(start: start, center: center)
        precondition(drag.movedCenter(at: CGPoint(x: 138, y: 100)) == nil)
        precondition(drag.movedCenter(at: CGPoint(x: 140, y: 100)) == center)
        precondition(drag.movedCenter(at: CGPoint(x: 144, y: 100)) == CGPoint(x: 135, y: 154))
        precondition(drag.movedCenter(at: CGPoint(x: 188, y: 62)) == CGPoint(x: 179, y: 116))
        precondition(drag.movedCenter(at: start) == CGPoint(x: 121, y: 154))
        var diagonal = RearrangementGrid.Drag(start: start, center: center)
        precondition(diagonal.movedCenter(at: CGPoint(x: 154, y: 118)) == center)
        precondition(diagonal.movedCenter(at: CGPoint(x: 156, y: 120)) == CGPoint(x: 133, y: 156))
    }

    static func checkPickupOrder() {
        var draft = RearrangementDraft([1, 2, 3, 4])
        let section = draft.sections[0].id
        let ids = draft.sections[0].cards.map(\.id)
        var pickup = RearrangementDraft<Int>.Pickup()
        func preview() -> [[Int]] { pickup.preview(in: draft).map { $0.cards.map(\.source) } }

        pickup.add([ids[2]], in: draft)
        pickup.add([ids[2]], in: draft)
        pickup.add([ids[0]], in: draft)
        precondition(pickup.ids == [ids[2], ids[0]])
        precondition(preview() == [[2, 4, 3]])
        precondition(draft.output { source, _ in source } == [[1, 2, 3, 4]])
        pickup.commit(to: &draft)
        precondition(draft.output { source, _ in source } == [[2, 4, 3, 1]])
        precondition(pickup.ids.isEmpty)

        draft.reset()
        pickup.add([ids[0], ids[2], ids[0]], in: draft)
        precondition(preview() == [[1, 2, 4]])
        pickup.place(in: section, at: Int.max)
        precondition(preview() == [[2, 4, 1]])
        pickup.commit(to: &draft)
        precondition(draft.output { source, _ in source } == [[2, 4, 1, 3]])

        pickup.add([ids[3], ids[2]], in: draft)
        pickup.place(in: section, at: Int.min)
        precondition(preview() == [[4, 2, 1]])
        pickup = .init()
        precondition(preview() == [[2, 4, 1, 3]])
        print("PASS: anchored stacks, ordered range pickup, drop offsets and cancellation")
    }

    static func checkPickupSections() {
        var draft = RearrangementDraft([1, 2, 2, 4])
        let ids = draft.sections[0].cards.map(\.id)
        draft.rotate(ids[1], by: 90)
        draft.rotate(ids[2], by: 180)
        draft.split(before: ids[1])
        let sections = draft.sections.map(\.id)
        var pickup = RearrangementDraft<Int>.Pickup()
        pickup.add([ids[0], ids[2], ids[1]], in: draft)
        precondition(pickup.preview(in: draft).map { $0.cards.map(\.id) } == [[ids[0]], [ids[3]]])
        pickup.place(in: sections[1], at: 1)
        let preview = pickup.preview(in: draft)
        precondition(preview.map(\.id) == sections)
        precondition(preview.map { $0.cards.map(\.id) } == [[], [ids[3], ids[0]]])
        pickup.commit(to: &draft)
        precondition(draft.sections.map(\.id) == [sections[1]])
        precondition(draft.sections[0].cards.map(\.id) == [ids[3], ids[0], ids[2], ids[1]])
        precondition(draft.output { _, angle in angle } == [[0, 0, 180, 90]])
        print("PASS: cross-section placement retains occurrence identity and rotation")
    }

    static func checkSectionTargets() {
        for count in [4, 6] {
            let grid = RearrangementGrid(width: 1024)
            var draft = RearrangementDraft(Array(1...count))
            let ids = draft.sections[0].cards.map(\.id)
            draft.split(before: ids[1])
            let sectionIDs = draft.sections.map(\.id)
            let slots = grid.slots(for: draft.sections)
            let end = slots.destination(at: CGPoint(x: 770, y: 154))
            precondition(end?.section == sectionIDs[0] && end?.index == 1)
            var pickup = RearrangementDraft<Int>.Pickup()
            pickup.add([ids[0]], in: draft)

            // Moving and releasing at the same coordinates must keep the same destination.
            let point = CGPoint(x: 131, y: 462)
            for _ in 0..<2 {
                let current = grid.slots(for: pickup.preview(in: draft))
                let target = current.destination(at: point)!
                precondition(target.section == sectionIDs[1] && target.index == 0)
                pickup.place(in: target.section, at: target.index)
            }
            let current = grid.slots(for: pickup.preview(in: draft))
            let back = current.destination(at: CGPoint(x: 770, y: 154))
            precondition(back?.section == sectionIDs[0] && back?.index == 0)
            pickup.commit(to: &draft)
            precondition(draft.sections.count == 1 && draft.sections[0].cards.map(\.id) == ids)
        }
        print("PASS: cross-section release stays in place and the empty row accepts a return")
    }

    static func checkStalePickup() {
        var draft = RearrangementDraft([1, 2, 3, 4])
        let ids = draft.sections[0].cards.map(\.id)
        draft.remove(ids[3])
        var pickup = RearrangementDraft<Int>.Pickup()
        pickup.add([ids[1]], in: draft)
        pickup.add([ids[2], ids[3]], in: draft)
        precondition(pickup.ids == [ids[1]], "Reject an add containing any stale IDs")
        pickup.commit(to: &draft)
        precondition(draft.canUndo && draft.sections[0].cards.map(\.id) == Array(ids.prefix(3)))

        pickup.add([ids[2], ids[0]], in: draft)
        pickup.place(in: UUID(), at: 0)
        precondition(pickup.preview(in: draft)[0].cards.map(\.id) == Array(ids.prefix(3)))
        pickup.commit(to: &draft)
        precondition(pickup.ids.isEmpty && draft.canUndo)
        precondition(draft.sections[0].cards.map(\.id) == Array(ids.prefix(3)))

        pickup.add([ids[2], ids[0]], in: draft)
        draft.remove(ids[0])
        pickup.commit(to: &draft)
        precondition(pickup.ids.isEmpty && draft.canUndo)
        precondition(draft.sections[0].cards.map(\.id) == [ids[1], ids[2]])
        print("PASS: unchanged or stale pickups preserve deletion undo")
    }
}
