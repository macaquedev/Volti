import Foundation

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

    init(_ score: Score?) {
        subtitle = [score?.reference, score?.composer]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        badges = Self.badges(rating: score?.rating ?? 0, difficulty: score?.difficulty ?? 0,
                             key: score?.displayKey ?? "", tempo: score?.tempo, duration: score?.durationSeconds)
        // A single metadata line fits under the title at standard height.
        minimumHeight = subtitle.isEmpty || badges.isEmpty ? 56 : 72.5
    }

    init(setlistCount count: Int, scores: [Score] = []) {
        subtitle = count == 1 ? "1 Item" : "\(count) Items"
        func shared(_ field: KeyPath<Score, Int>) -> Int {
            let values = Set(scores.lazy.map { $0[keyPath: field] }.filter { $0 > 0 })
            return values.count == 1 ? (values.first ?? 0) : 0
        }
        // Placeholders count as entries, and repeated scores contribute once
        // per occurrence. A corrupt duration must not overflow the row total.
        let total = scores.reduce(0 as Int?) { sum, score in
            guard let seconds = score.durationSeconds, seconds > 0 else { return sum }
            guard let sum, sum <= Int.max - seconds else { return nil }
            return sum + seconds
        }
        badges = Self.badges(rating: shared(\.rating), difficulty: shared(\.difficulty), duration: total)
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
