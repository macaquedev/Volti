import Foundation

/// Persist field IDs independently of their display names, symbols and order.
struct RowMetadata: OptionSet, Sendable {
    let rawValue: Int

    static let itemFields: [MetadataField] = [.rating, .difficulty, .key, .tempo, .duration]
    static let setlistFields: [MetadataField] = [.rating, .difficulty, .duration]
    static let items = Self(itemFields.map(bit))
    static let setlists = Self(setlistFields.map(bit))

    private static func bit(_ field: MetadataField) -> Self {
        switch field {
        case .rating: Self(rawValue: 1 << 0)
        case .difficulty: Self(rawValue: 1 << 1)
        case .key: Self(rawValue: 1 << 2)
        case .tempo: Self(rawValue: 1 << 3)
        case .duration: Self(rawValue: 1 << 4)
        default: []
        }
    }

    func shows(_ field: MetadataField) -> Bool { !isDisjoint(with: Self.bit(field)) }
    mutating func toggle(_ field: MetadataField) { formSymmetricDifference(Self.bit(field)) }
}

/// Individual scores and setlist summaries share badge order and formatting.
struct ScoreRowDetails {
    struct Badge: Identifiable {
        let field: MetadataField
        let value: String
        var id: MetadataField { field }
    }

    let subtitle: String
    let badges: [Badge]
    let minimumHeight: CGFloat

    var searchHeight: CGFloat {
        subtitle.isEmpty && badges.isEmpty ? 52 : max(68, minimumHeight)
    }

    private static func subtitle(_ reference: String?, _ detail: String?) -> String {
        [reference, detail]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    init(bookmark: PageBookmark, entry: Score?, visible: RowMetadata) {
        let item = bookmark.isItem ? entry : nil
        subtitle = Self.subtitle(item?.reference, bookmark.pageDescription)
        badges = Self.badges(
            rating: visible.shows(.rating) ? item?.rating ?? 0 : 0,
            difficulty: visible.shows(.difficulty) ? item?.difficulty ?? 0 : 0,
            duration: nil)
        minimumHeight = badges.isEmpty ? 56 : 72.5
    }

    init(_ score: Score?, visible: RowMetadata = .items) {
        subtitle = Self.subtitle(score?.reference, score?.composer)
        badges = Self.badges(
            rating: visible.shows(.rating) ? score?.rating ?? 0 : 0,
            difficulty: visible.shows(.difficulty) ? score?.difficulty ?? 0 : 0,
            key: visible.shows(.key) ? score?.displayKey ?? "" : "",
            tempo: visible.shows(.tempo) ? score?.tempo : nil,
            duration: visible.shows(.duration) ? score?.durationSeconds : nil)
        // A single metadata line fits under the title at standard height.
        minimumHeight = subtitle.isEmpty || badges.isEmpty ? 56 : 72.5
    }

    init(setlistCount count: Int, scores: [Score] = [], visible: RowMetadata = .setlists) {
        subtitle = count == 1 ? "1 Item" : "\(count) Items"
        func shared(_ field: KeyPath<Score, Int>) -> Int {
            let values = Set(scores.lazy.map { $0[keyPath: field] }.filter { $0 > 0 })
            return values.count == 1 ? (values.first ?? 0) : 0
        }
        // Placeholders count as entries, and repeated scores contribute once
        // per occurrence. A corrupt duration must not overflow the row total.
        let total = visible.shows(.duration) ? scores.reduce(0 as Int?) { sum, score in
            guard let seconds = score.durationSeconds, seconds > 0 else { return sum }
            guard let sum, sum <= Int.max - seconds else { return nil }
            return sum + seconds
        } : nil
        badges = Self.badges(
            rating: visible.shows(.rating) ? shared(\.rating) : 0,
            difficulty: visible.shows(.difficulty) ? shared(\.difficulty) : 0, duration: total)
        minimumHeight = badges.isEmpty ? 56 : 74.5
    }

    private static func badges(rating: Int, difficulty: Int, key: String = "", tempo: Int? = nil, duration: Int?) -> [Badge] {
        var values: [Badge] = []
        if rating > 0 { values.append(Badge(field: .rating, value: String(rating))) }
        if difficulty > 0 { values.append(Badge(field: .difficulty, value: String(difficulty))) }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { values.append(Badge(field: .key, value: key)) }
        if let tempo, tempo > 0 { values.append(Badge(field: .tempo, value: String(tempo))) }
        if let duration, duration > 0 {
            values.append(Badge(field: .duration, value: MetadataValues.clockDuration(duration)))
        }
        return values
    }
}
