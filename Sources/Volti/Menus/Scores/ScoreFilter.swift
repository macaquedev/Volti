import Foundation

struct ScoreFilter: Equatable {
    var composers: Set<String> = []
    var genres: Set<String> = []
    var tags: Set<String> = []
    var labels: Set<String> = []
    var minimumRating = 0
    var difficulties: Set<Int> = []
    var keys: Set<String> = []

    var isActive: Bool { self != ScoreFilter() }

    func matches(_ score: Score) -> Bool {
        Self.overlaps(composers, score.composerList)
            && Self.overlaps(genres, score.genreList)
            && Self.overlaps(tags, score.tagList)
            && Self.overlaps(labels, score.labelList)
            && score.rating >= minimumRating
            && (difficulties.isEmpty || difficulties.contains(score.difficulty))
            && (keys.isEmpty || score.musicalKey.map(keys.contains) == true)
    }

    private static func overlaps(_ wanted: Set<String>, _ values: [String]) -> Bool {
        wanted.isEmpty || values.contains(where: wanted.contains)
    }
}
