import Foundation

extension ForScoreMetadata {
    init(_ score: Score) {
        self.init(composer: score.composer, genres: score.genres, tags: score.tags,
                  labels: score.labels, reference: score.reference,
                  rating: score.rating == 0 ? nil : score.rating,
                  difficulty: score.difficulty == 0 ? nil : score.difficulty,
                  tempo: score.tempo, musicalKey: score.musicalKey, durationSeconds: score.durationSeconds,
                  pitchSetting: score.pitchSetting)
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
        if let pitchSetting { score.pitchSetting = pitchSetting }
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

extension CollectionsStore {
    /// Importers can span many score writes. Bind each link to the original
    /// document snapshot and validate it inside the setlist transaction.
    func importBackupSetlist(_ list: ForScoreSetlist, matching scores: [String: Score]) async throws -> [String]? {
        let names = Set(list.entries.compactMap(\.filename))
        let matches = names.compactMap { scores[$0] }
        let ids = Dictionary(uniqueKeysWithValues: matches.compactMap { score in
            score.id.map { (score.filename, $0) }
        })
        let resolved = list.resolve(scoreIDs: ids)
        let created = try await importSetlistIfAbsent(title: list.name, entries: resolved.items) { db in
            try Task.checkCancellation()
            for score in matches { _ = try score.currentDocument(in: db) }
        }
        return created ? resolved.missing : nil
    }
}
