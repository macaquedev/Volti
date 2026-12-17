import Foundation

extension AppModel {
    func moveToTrash(_ scores: [Score], preserving result: Score? = nil) async {
        let ids = Set(scores.compactMap(\.id))
        guard !Restrictions.preventsDeleting, canEdit(ids) else { return }
        services.removing.formUnion(ids)
        defer { services.removing.subtract(ids) }
        do {
            try await finishEdits(to: scores)
            try await store.moveToTrash(scores, preserving: result)
            for app in services.windows.all {
                for score in scores { app.tabs.forget(scoreID: score.id) }
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func duplicate(_ scores: [Score]) async {
        do { try await store.duplicate(scores) } catch { errorMessage = error.localizedDescription }
    }

    func save(_ scores: [Score], originals: [Score]) async {
        do { try await store.save(scores, originals: originals, renamePDFs: SettingsKeys.renamesEditedPDFs) }
        catch { errorMessage = error.localizedDescription }
    }

    /// Fills each score's title and composer from the PDF's embedded document properties.
    func fetchEmbeddedMetadata(_ scores: [Score]) async {
        let originals = scores.filter { !$0.isBookmark }
        guard !originals.isEmpty else { return }
        var updated: [Score] = []
        for score in originals {
            let info = await PDFDocumentInfo.load(store.fileURL(for: score))
            updated.append(info.applyingBulkFetch(to: score))
        }
        await save(updated, originals: originals)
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
        do { try await store.toggleFlag(on: score, page: page) } catch { errorMessage = error.localizedDescription }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
