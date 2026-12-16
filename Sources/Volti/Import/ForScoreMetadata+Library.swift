import Foundation

extension ForScoreMetadata {
    init(_ score: Score) {
        self.init(composer: score.composer, genres: score.genres, tags: score.tags,
                  labels: score.labels, reference: score.reference,
                  rating: score.rating == 0 ? nil : score.rating,
                  difficulty: score.difficulty == 0 ? nil : score.difficulty,
                  tempo: score.tempo, musicalKey: score.musicalKey, durationSeconds: score.durationSeconds)
    }

    func apply(to score: inout Score) {
        if let composer { score.composer = composer }
        if let genres { score.genres = genres }
        if let tags { score.tags = tags }
        if let labels { score.labels = labels }
        if let reference { score.reference = reference }
        if let rating { score.rating = rating }
        if let difficulty { score.difficulty = difficulty }
        if let tempo { score.tempo = tempo }
        if let musicalKey { score.musicalKey = musicalKey }
        if let durationSeconds { score.durationSeconds = durationSeconds }
    }
}

extension ForScoreScoreRecord {
    func apply(to score: inout Score) -> [String] {
        if let title, !title.isEmpty { score.title = title }
        if let added { score.addedAt = added }
        let decoded = ForScoreMetadata.decode(fields, backup: true)
        decoded.metadata.apply(to: &score)
        return decoded.unmapped
    }
}
