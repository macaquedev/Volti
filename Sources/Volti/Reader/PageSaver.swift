import Foundation

/// A physical page plus which half of it (0 unless the page is split) was on screen.
struct LastPosition: Hashable, Sendable {
    var page: Int
    var half: Int
}

/// All windows in one library share a single writer for each revision of a PDF.
/// A tab or an outstanding write owns the saver. The registry does not retain
/// every score the reader has ever visited.
@MainActor
final class PageSavers {
    private struct Entry {
        weak var saver: PageSaver?
    }

    private var entries: [Entry] = []
    fileprivate private(set) var generation = 0
    fileprivate private(set) var restoring = false
    fileprivate let save: @Sendable (PageSaver.Update, AnnotationDocument) async -> Void

    init(save: @escaping @Sendable (PageSaver.Update, AnnotationDocument) async -> Void) {
        self.save = save
    }

    func saver(for document: AnnotationDocument) -> PageSaver {
        entries.removeAll { $0.saver == nil }
        if let existing = entries.first(where: { $0.saver?.document == document })?.saver { return existing }
        let saver = PageSaver(document: document, owner: self)
        entries.append(Entry(saver: saver))
        return saver
    }

    func drain(scoreIDs: Set<Int64>? = nil) async {
        for saver in entries.compactMap(\.saver) where scoreIDs?.contains(saver.document.scoreID) != false {
            await saver.drain()
        }
    }

    /// Stop admitting turns before draining, including from readers no longer
    /// in any tab. A failed replacement leaves existing readers usable.
    func replacingLibrary(_ replace: @MainActor () async throws -> Void) async throws {
        precondition(!restoring)
        restoring = true
        defer { restoring = false }
        await drain()
        try await replace()
        generation += 1
        entries.removeAll()
    }
}

@MainActor
final class PageSaver {
    struct Update: Sendable {
        var openedAt: Date?
        var position: LastPosition?
    }

    fileprivate let document: AnnotationDocument
    private let owner: PageSavers
    private let generation: Int
    private var pending: Update?
    private var writer: Task<Void, Never>?

    fileprivate init(document: AnnotationDocument, owner: PageSavers) {
        self.document = document
        self.owner = owner
        generation = owner.generation
    }

    func markOpened(at position: LastPosition? = nil) {
        enqueue(Update(openedAt: Date(), position: position))
    }

    func schedule(_ position: LastPosition) { enqueue(Update(position: position)) }

    private func enqueue(_ update: Update) {
        guard !owner.restoring, generation == owner.generation else { return }
        if writer != nil {
            // Keep only the latest of each field. Opening another tab must
            // neither erase a queued turn nor reset the current page.
            pending = Update(openedAt: update.openedAt ?? pending?.openedAt,
                             position: update.position ?? pending?.position)
            return
        }
        writer = Task {
            var next: Update? = update
            while let current = next {
                await owner.save(current, document)
                next = pending
                pending = nil
            }
            writer = nil
        }
    }

    fileprivate func drain() async {
        while let writer { await writer.value }
    }
}
