import Foundation

/// The Scores-menu and Search filter: forScore's include/exclude rules, plus a snapshot of which
/// setlists each score is in so rules on the Setlists category can be evaluated per score.
struct ScoreFilter: Equatable {
    var rules = SetlistContentFilter()
    var setlistTitlesByScore: [Int64: [String]] = [:]

    var isActive: Bool { rules.isActive }

    func matches(_ score: Score) -> Bool {
        !rules.isActive || rules.matches(score, setlistTitles: setlistTitlesByScore[score.id ?? 0] ?? [])
    }
}
