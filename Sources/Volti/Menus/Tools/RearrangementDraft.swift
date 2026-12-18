import Foundation

/// Editable occurrences have their own identity. Two copies of the same page
/// can be turned, moved and removed independently without changing its label.
struct RearrangementDraft<Source> {
    struct Card: Identifiable {
        let id = UUID()
        let source: Source
        let inserted: Bool
        var rotation = 0

        mutating func rotate(by delta: Int) {
            rotation = (rotation + delta) % 360
        }
    }

    struct Section: Identifiable {
        let id = UUID()
        var cards: [Card]
    }

    /// A temporary stack of page occurrences. Its first card represents the
    /// whole stack until placement is committed.
    struct Pickup {
        private(set) var ids: [UUID] = []
        private var anchor: (section: UUID, offset: Int)?

        init() {}

        mutating func add(_ newIDs: [UUID], in draft: RearrangementDraft) {
            guard let first = newIDs.first else { return }
            let currentIDs = Set(draft.sections.flatMap { $0.cards.map(\.id) })
            guard newIDs.allSatisfy(currentIDs.contains) else { return }
            if ids.isEmpty, let (section, index) = draft.location(of: first) {
                anchor = (draft.sections[section].id, index)
            }
            var seen = Set(ids)
            ids.append(contentsOf: newIDs.filter { seen.insert($0).inserted })
        }

        func preview(in draft: RearrangementDraft) -> [Section] {
            layout(in: draft, compressed: true) ?? draft.sections
        }

        /// The offset is measured after removing the stack from the section.
        mutating func place(in sectionID: UUID, at offset: Int) {
            guard !ids.isEmpty else { return }
            anchor = (sectionID, offset)
        }

        mutating func commit(to draft: inout RearrangementDraft) {
            defer { self = .init() }
            guard let result = layout(in: draft, compressed: false) else { return }
            let unchanged = result.count == draft.sections.count && zip(result, draft.sections).allSatisfy {
                $0.id == $1.id && $0.cards.map(\.id) == $1.cards.map(\.id)
            }
            if !unchanged { draft.sections = result }
        }

        private func layout(in draft: RearrangementDraft, compressed: Bool) -> [Section]? {
            guard let anchor,
                  let section = draft.sections.firstIndex(where: { $0.id == anchor.section }),
                  let (unpicked, picked) = draft.separating(ids) else { return nil }
            var remaining = unpicked
            let offset = min(max(0, anchor.offset), remaining[section].cards.count)
            let cards = compressed ? picked.prefix(1) : picked[...]
            remaining[section].cards.insert(contentsOf: cards, at: offset)
            // Keep the empty source section as a drop target until release.
            // Collapsing it during the drag moves other cards under the finger.
            return compressed ? remaining : remaining.filter { !$0.cards.isEmpty }
        }
    }

    // The single arrow restores an immediately deleted page. Any other
    // successful edit clears that opportunity. Reset always uses the opening layout.
    private let original: [Section]
    private var beforeDeletion: [Section]?
    private(set) var sections: [Section] {
        didSet { beforeDeletion = nil }
    }
    var canUndo: Bool { beforeDeletion != nil }

    init(_ originals: [Source]) {
        let cards = originals.map { Card(source: $0, inserted: false) }
        original = cards.isEmpty ? [] : [Section(cards: cards)]
        sections = original
    }

    func output<Page>(_ makePage: (Source, Int) -> Page) -> [[Page]] {
        sections.map { section in section.cards.map { makePage($0.source, $0.rotation) } }
    }

    mutating func append(_ sources: [Source]) {
        guard !sources.isEmpty else { return }
        let cards = sources.map { Card(source: $0, inserted: true) }
        if sections.isEmpty { sections.append(Section(cards: cards)) }
        else { sections[sections.count - 1].cards += cards }
    }

    mutating func remove(_ id: UUID) {
        guard let (section, index) = location(of: id) else { return }
        let previous = sections
        sections[section].cards.remove(at: index)
        if sections[section].cards.isEmpty { sections.remove(at: section) }
        beforeDeletion = previous
    }

    mutating func duplicate(_ id: UUID) {
        guard let (section, index) = location(of: id) else { return }
        let card = sections[section].cards[index]
        let copy = Card(source: card.source, inserted: card.inserted, rotation: card.rotation)
        sections[section].cards.insert(copy, at: index + 1)
    }

    mutating func rotate(_ id: UUID? = nil, by degrees: Int = 90) {
        guard !sections.isEmpty, degrees.isMultiple(of: 90), !degrees.isMultiple(of: 360) else { return }
        let delta = (degrees % 360 + 360) % 360
        if let id {
            guard let (section, index) = location(of: id) else { return }
            sections[section].cards[index].rotate(by: delta)
        } else {
            for section in sections.indices {
                for index in sections[section].cards.indices {
                    sections[section].cards[index].rotate(by: delta)
                }
            }
        }
    }

    mutating func split(before id: UUID) {
        guard let (section, index) = location(of: id), index > 0 else { return }
        let following = Array(sections[section].cards[index...])
        sections[section].cards.removeSubrange(index...)
        sections.insert(Section(cards: following), at: section + 1)
    }

    mutating func join(_ id: UUID) {
        guard let index = sections.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let following = sections.remove(at: index)
        sections[index - 1].cards += following.cards
    }

    /// Only a completed local drop changes the draft. Preserve pickup order
    /// and reject stale or foreign IDs instead of applying a partial move.
    @discardableResult
    mutating func move(_ ids: [UUID], onto target: UUID) -> Bool {
        guard let first = ids.first, !ids.contains(target),
              let from = location(of: first), let to = location(of: target),
              let (unpicked, picked) = separating(ids) else { return false }
        var remaining = unpicked
        // The target wasn't picked up, so it is still in this section.
        let offset = remaining[to.0].cards.prefix { $0.id != target }.count + (from < to ? 1 : 0)
        remaining[to.0].cards.insert(contentsOf: picked, at: offset)
        sections = remaining.filter { !$0.cards.isEmpty }
        return true
    }

    /// Keep empty section slots until the caller has inserted the picked cards.
    private func separating(_ ids: [UUID]) -> ([Section], [Card])? {
        let moving = Set(ids)
        guard moving.count == ids.count else { return nil }
        var picked: [UUID: Card] = [:]
        let remaining = sections.map { section in
            var section = section
            section.cards.removeAll { card in
                guard moving.contains(card.id) else { return false }
                picked[card.id] = card
                return true
            }
            return section
        }
        guard picked.count == ids.count else { return nil }
        return (remaining, ids.compactMap { picked[$0] })
    }

    mutating func undoDeletion() {
        if let beforeDeletion { sections = beforeDeletion }
    }

    mutating func reset() { sections = original }

    private func location(of id: UUID) -> (Int, Int)? {
        for (section, group) in sections.enumerated() {
            if let index = group.cards.firstIndex(where: { $0.id == id }) { return (section, index) }
        }
        return nil
    }
}

/// Keep the card and the preview at the same aspect, with equal gutters
/// between columns and a half gutter on each side.
struct RearrangementGrid {
    /// The stack stays in its slot until the pan starts. Consume the movement
    /// that started the pan, including when the first event was a large jump.
    struct Drag {
        static let threshold: CGFloat = 10
        let start: CGPoint
        let center: CGPoint?
        private(set) var panStart: CGPoint?

        mutating func movedCenter(at point: CGPoint) -> CGPoint? {
            guard let center else { return nil }
            if panStart == nil, hypot(point.x - start.x, point.y - start.y) >= Self.threshold {
                panStart = point
            }
            guard let panStart else { return nil }
            return CGPoint(x: center.x + point.x - panStart.x, y: center.y + point.y - panStart.y)
        }
    }

    static let card = CGSize(width: 190, height: 248)
    static let toolbarHeight: CGFloat = 44
    static let preview = CGSize(width: card.width * 2.5, height: card.height * 2.5)
    static let rowGap: CGFloat = 30
    static let dividerHeight: CGFloat = 60
    let count: Int
    let gap: CGFloat

    /// Hit testing follows the fixed slots while the views animate into place.
    struct Slot {
        let frame: CGRect
        let section: UUID
        let index: Int
    }

    struct Slots {
        var cards: [UUID: Slot] = [:]
        var ends: [Slot] = []

        func destination(at point: CGPoint) -> Slot? {
            if let card = cards.values.first(where: { $0.frame.contains(point) }) { return card }
            for end in ends where point.y >= end.frame.minY {
                if point.y < end.frame.maxY, point.x >= end.frame.maxX { return end }
            }
            if let last = ends.last, point.y >= last.frame.maxY { return last }
            return nil
        }
    }

    func slots<Source>(for sections: [RearrangementDraft<Source>.Section]) -> Slots {
        var result = Slots()
        let stride = Self.card.height + Self.rowGap
        var top = Self.rowGap
        for section in sections {
            // Empty sections still occupy one row. The entire row accepts a drop.
            var last = CGRect(x: 0, y: top, width: 0, height: Self.card.height)
            for (index, card) in section.cards.enumerated() {
                let x = 4 + gap / 2 + CGFloat(index % count) * (Self.card.width + gap)
                let y = top + CGFloat(index / count) * stride
                last = CGRect(origin: CGPoint(x: x, y: y), size: Self.card)
                result.cards[card.id] = Slot(frame: last, section: section.id, index: index)
            }
            result.ends.append(Slot(frame: last, section: section.id, index: section.cards.count))
            top = last.maxY + Self.dividerHeight
        }
        return result
    }

    init(width: CGFloat) {
        let available = max(0, width - 8)
        count = max(1, Int(available / (Self.card.width + 60)))
        gap = max(0, available / CGFloat(count) - Self.card.width)
    }
}
