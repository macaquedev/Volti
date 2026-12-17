import Foundation
import Observation

/// The picker, dropped files and Open In all use the same import decisions.
/// A session belongs to its presenting scene, even while another scene is active.
@MainActor
@Observable
final class ScoreImport {
    enum Question: Equatable {
        case list(String), scores(String), complete

        var title: String {
            switch self {
            case .list(let name): name
            case .scores: "Duplicate Scores"
            case .complete: "Import Complete"
            }
        }

        var message: String {
            switch self {
            case .list: "A setlist with that name already exists."
            case .scores(let name):
                "One or more scores included in the setlist “\(name)” have the same name as existing scores in your library. Would you like to use your version, replace it with the setlist version, or duplicate each score?"
            case .complete: "One or more files have been successfully imported into your library."
            }
        }
    }

    enum Choice { case duplicate, overwrite, existing, included, skip, cancel, ok }
    private(set) var question: Question?
    private(set) var progress: String?
    @ObservationIgnored private var answer: CheckedContinuation<Choice, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    var running: Bool { task != nil }

    func respond(_ choice: Choice) {
        let pending = answer
        answer = nil
        question = nil
        pending?.resume(returning: choice)
    }

    func cancel() {
        task?.cancel()
        respond(.cancel)
    }

    private func ask(_ question: Question) async throws -> Choice {
        try Task.checkCancellation()
        progress = nil
        let choice = await withCheckedContinuation { continuation in
            answer = continuation
            self.question = question
        }
        if choice == .cancel { throw CancellationError() }
        return choice
    }

    @discardableResult
    func receive(_ urls: [URL], in app: AppModel, dropped: Bool = false) -> Bool {
        guard !urls.isEmpty, !app.restoringLibrary, !running,
              urls.allSatisfy({ ScoreImportBatch.Kind($0) != nil }) else { return false }
        let directory = app.store.documentsURL
        let retained: ScoreImportBatch?
        do {
            retained = dropped ? try ScoreImportBatch(urls, documents: directory) : nil
        } catch {
            app.errorMessage = error.localizedDescription
            return false
        }
        task = app.services.libraryAccess.startImport { [self] in
            defer {
                task = nil
                progress = nil
                app.restoreLastScoreIfNeeded()
            }
            do {
                let batch: ScoreImportBatch
                if let retained { batch = retained }
                else { batch = try await ScoreImportBatch.prepare(urls, documents: directory) }
                defer { batch.cleanUp() }
                DebugLog.write("import staged \(batch.items.count)")
                try await process(batch, in: app)
            } catch is CancellationError {
                // Previously accepted imports remain in the library.
            } catch {
                DebugLog.write("import failed \((error as NSError).domain) \((error as NSError).code)")
                if !Task.isCancelled { app.errorMessage = error.localizedDescription }
            }
        }
        return task != nil
    }

    private func process(_ batch: ScoreImportBatch, in app: AppModel) async throws {
        var first: Score?
        var addedList = false
        var documents: [URL] = []
        func registerDocuments() async throws {
            guard !documents.isEmpty else { return }
            try Task.checkCancellation()
            let scores = try await app.store.importFiles(documents)
            guard scores.count == documents.count else { throw CocoaError(.fileWriteUnknown) }
            if first == nil { first = scores.first }
            documents.removeAll(keepingCapacity: true)
        }

        for (index, item) in batch.items.enumerated() {
            try Task.checkCancellation()
            progress = "\(index) of \(batch.items.count) files imported"
            switch item.kind {
            case .pdf:
                documents.append(item.url)
            case .text:
                let data = try await TextDocumentConverter.pdf(from: item.url)
                documents.append(try await item.writeConvertedPDF(data))
            case .score, .setlist:
                // A list-only share can refer to PDFs earlier in this batch.
                try await registerDocuments()
                guard let imported = try await importShare(item, into: app.store) else { continue }
                if imported.setlist != nil { addedList = true }
                else if first == nil { first = imported.scores.first }
            }
        }
        try await registerDocuments()
        try Task.checkCancellation()
        progress = nil
        if let first, app.tabs.active?.annotations?.finishEditing(saving: true) != false {
            if case .services = app.shell.panels.panel { app.shell.dismissPanel() }
            app.open(first)
        } else if addedList {
            _ = try await ask(.complete)
        }
    }

    private func importShare(_ item: ScoreImportBatch.Item, into store: ScoreStore) async throws -> ShareImportResult? {
        let share = try await item.parseShare()
        DebugLog.write("import parsed \(share.format)")
        let title = share.title ?? item.title
        var replacing: ShareListSnapshot?
        if share.format != .score, let existing = try await store.existingShareList(named: title) {
            switch try await ask(.list(title)) {
            case .overwrite: replacing = existing
            case .duplicate: break
            default: return nil
            }
        }
        var collision: ShareCollision = .keepBoth
        let matches = try await store.shareCollisions(share)
        if !matches.isEmpty {
            switch try await ask(.scores(item.url.lastPathComponent)) {
            case .existing: collision = .preferExisting
            case .included: collision = .preferIncluded
            case .duplicate: collision = .duplicateOccurrences
            default: return nil
            }
        }
        try Task.checkCancellation()
        return try await store.importShare(share, setlistTitle: title, collision: collision,
                                           replacing: replacing, promptedMatches: matches)
    }
}
