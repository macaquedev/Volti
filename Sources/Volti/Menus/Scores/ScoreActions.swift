import Foundation

extension AppModel {
    func moveToTrash(_ scores: [Score], preserving result: Score? = nil) async {
        guard !Restrictions.preventsDeleting else { return }
        do {
            try await prepareForTrash(scores)
            try await store.moveToTrash(scores, preserving: result)
            for score in scores { tabs.forget(scoreID: score.id) }
        } catch { errorMessage = error.localizedDescription }
    }

    func duplicate(_ scores: [Score]) async {
        do { try await store.duplicate(scores) } catch { errorMessage = error.localizedDescription }
    }

    func save(_ scores: [Score], originals: [Score]) async {
        do { try await store.save(scores, originals: originals) } catch { errorMessage = error.localizedDescription }
    }

    /// Fills each score's title and composer from the PDF's embedded document properties.
    func fetchEmbeddedMetadata(_ scores: [Score]) async {
        var embedded: [PDFDocumentInfo] = []
        for score in scores { embedded.append(await PDFDocumentInfo.load(store.fileURL(for: score))) }
        let updated = zip(scores, embedded).map { score, values in
            var copy = score
            if let title = values.title { copy.title = title }
            if let author = values.author { copy.composer = author }
            return copy
        }
        await save(updated, originals: scores)
    }

    func merge(_ scores: [Score], title: String) async -> ScoreMerge? {
        do {
            let result = try await store.merge(scores, title: title)
            return ScoreMerge(result: result, originals: scores)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func trashOriginals(of merge: ScoreMerge) async {
        await moveToTrash(merge.originals, preserving: merge.result)
    }

    func toggleFlag(on score: Score, page: Int) async {
        guard let id = score.id else { return }
        do { try await store.toggleFlag(scoreID: id, page: page) } catch { errorMessage = error.localizedDescription }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
