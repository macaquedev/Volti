import Foundation
@preconcurrency import PDFKit

extension AppModel {
    func moveToTrash(_ scores: [Score]) async {
        for score in scores { await delete(score) }
    }

    func duplicate(_ scores: [Score]) async {
        do { try await store.duplicate(scores) } catch { errorMessage = error.localizedDescription }
    }

    func save(_ scores: [Score], originals: [Score] = []) async {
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
        await save(updated)
    }

    /// Concatenates the PDFs in order into a new score and returns it.
    @discardableResult
    func merge(_ scores: [Score], title: String) async -> Score? {
        guard scores.count > 1 else { return nil }
        let urls = scores.map { store.fileURL(for: $0) }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = trimmed.lowercased().hasSuffix(".pdf") ? trimmed : trimmed + ".pdf"
        let destination = store.uniqueDestination(for: name.replacingOccurrences(of: "/", with: "-"))
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            let merged = PDFDocument()
            for url in urls {
                guard let document = PDFDocument(url: url), document.pageCount > 0 else { return false }
                for index in 0..<document.pageCount {
                    guard let page = document.page(at: index)?.copy() as? PDFPage else { return false }
                    merged.insert(page, at: merged.pageCount)
                }
            }
            guard let data = merged.dataRepresentation() else { return false }
            do {
                try data.write(to: destination, options: .withoutOverwriting)
                return true
            } catch { return false }
        }.value
        guard written else {
            errorMessage = "The selected PDFs could not be merged."
            return nil
        }
        return await importCopiedFilesReturning([destination.lastPathComponent]).first
    }

    func importCopiedFilesReturning(_ filenames: [String]) async -> [Score] {
        do { return try await store.registerImported(filenames: filenames) } catch {
            errorMessage = error.localizedDescription
            return []
        }
    }

    func toggleFlag(on score: Score, page: Int) async {
        guard let id = score.id else { return }
        do { try await store.toggleFlag(scoreID: id, page: page) } catch { errorMessage = error.localizedDescription }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
