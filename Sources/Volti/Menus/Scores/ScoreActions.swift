import Foundation
@preconcurrency import PDFKit

extension AppModel {
    func moveToTrash(_ scores: [Score]) async {
        for score in scores { await delete(score) }
    }

    func duplicate(_ scores: [Score]) async {
        do { try await store.duplicate(scores) } catch { errorMessage = error.localizedDescription }
    }

    func save(_ scores: [Score]) async {
        do { try await store.save(scores) } catch { errorMessage = error.localizedDescription }
    }

    /// Fills each score's title and composer from the PDF's embedded document properties.
    func fetchEmbeddedMetadata(_ scores: [Score]) async {
        let urls = scores.map { store.fileURL(for: $0) }
        let embedded = await Task.detached(priority: .userInitiated) {
            urls.map { url -> (title: String?, author: String?) in
                let attributes = PDFDocument(url: url)?.documentAttributes
                func text(_ key: PDFDocumentAttribute) -> String? {
                    (attributes?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                }
                return (text(.titleAttribute), text(.authorAttribute))
            }
        }.value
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
    func merge(_ scores: [Score]) async -> Score? {
        guard scores.count > 1 else { return nil }
        let urls = scores.map { store.fileURL(for: $0) }
        let name = "\(scores[0].title) (merged).pdf"
        let destination = store.uniqueDestination(for: name.replacingOccurrences(of: "/", with: "-"))
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            let merged = PDFDocument()
            for url in urls {
                guard let document = PDFDocument(url: url) else { continue }
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index) { merged.insert(page, at: merged.pageCount) }
                }
            }
            return merged.pageCount > 0 && merged.write(to: destination)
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
