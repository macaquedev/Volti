import Foundation

/// The Scores-menu and Search filter: forScore's include/exclude rules, plus a snapshot of which
/// setlists each score is in so rules on the Setlists category can be evaluated per score.
struct ScoreFilter: Equatable {
    let rules: SetlistContentFilter
    let setlistTitlesByScore: [Int64: [String]]

    // Building membership visits every setlist item. Only setlist clauses need it.
    init(rules: SetlistContentFilter = SetlistContentFilter(),
         setlistTitlesByScore: @autoclosure () -> [Int64: [String]] = [:]) {
        self.rules = rules
        self.setlistTitlesByScore = rules.clauses.contains { $0.category == .setlists } ? setlistTitlesByScore() : [:]
    }

    var isActive: Bool { rules.isActive }

    /// Placeholders and unavailable setlist entries are visible only without a filter.
    func matches(_ score: Score?) -> Bool {
        guard isActive else { return true }
        guard let score else { return false }
        return rules.matches(score, setlistTitles: setlistTitlesByScore[score.id ?? 0] ?? [])
    }
}
