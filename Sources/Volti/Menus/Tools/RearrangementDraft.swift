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
        let moving = Set(ids)
        guard let first = ids.first, moving.count == ids.count, !moving.contains(target),
              let from = location(of: first), let to = location(of: target) else { return false }
        var cards: [UUID: Card] = [:]
        for section in sections {
            for card in section.cards where moving.contains(card.id) { cards[card.id] = card }
        }
        guard cards.count == ids.count else { return false }
        let after = from < to
        for section in sections.indices {
            sections[section].cards.removeAll { moving.contains($0.id) }
        }
        // The target wasn't picked up, so it is still in this section.
        let offset = sections[to.0].cards.prefix { $0.id != target }.count + (after ? 1 : 0)
        sections[to.0].cards.insert(contentsOf: ids.compactMap { cards[$0] }, at: offset)
        sections.removeAll { $0.cards.isEmpty }
        return true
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
    static let card = CGSize(width: 190, height: 248)
    static let toolbarHeight: CGFloat = 44
    static let preview = CGSize(width: card.width * 2.5, height: card.height * 2.5)
    let count: Int
    let gap: CGFloat

    init(width: CGFloat) {
        let available = max(0, width - 8)
        count = max(1, Int(available / (Self.card.width + 60)))
        gap = max(0, available / CGFloat(count) - Self.card.width)
    }
}
