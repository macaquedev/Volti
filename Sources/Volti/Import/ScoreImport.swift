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
    @ObservationIgnored private var pending: [(batch: ScoreImportBatch, generation: UInt64)] = []
    @ObservationIgnored private var failures: [String] = []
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

    func disconnect() {
        discardPending()
        cancel()
    }

    private func discardPending() {
        pending.forEach { $0.batch.cleanUp() }
        pending.removeAll()
        failures.removeAll()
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

    enum Source { case picker, drop, openIn }

    /// Only Open In can submit another file without interacting with this scene's importer.
    @discardableResult
    func receive(_ urls: [URL], in app: AppModel, source: Source = .picker) -> Bool {
        guard !urls.isEmpty, urls.allSatisfy({ ScoreImportBatch.Kind($0) != nil }) else {
            if source == .openIn { report(CocoaError(.fileReadUnsupportedScheme).localizedDescription, in: app) }
            return false
        }
        let handoff = source == .openIn && urls.count == 1 && ScoreImportBatch.Kind(urls[0]) == .pdf
        guard !app.restoringLibrary, !running || handoff else {
            if source == .openIn { report("The library is busy. Try opening this file again.", in: app) }
            return false
        }

        do {
            // Retain provider bytes while the callback owns access, never a delayed scoped URL.
            let retained = source == .drop || handoff ? try ScoreImportBatch(urls, documents: app.store.documentsURL) : nil
            if source == .openIn { app.invalidateNavigation() }
            if running, let retained {
                pending.append((retained, app.navigationGeneration))
                return true
            }
            return start(urls, retained: retained, generation: app.navigationGeneration, in: app)
        } catch {
            report(error.localizedDescription, in: app)
            return false
        }
    }

    private func report(_ message: String, in app: AppModel) {
        if running { failures.append(message) }
        else { app.errorMessage = message }
    }

    private func start(_ urls: [URL], retained: ScoreImportBatch?, generation: UInt64, in app: AppModel) -> Bool {
        task = app.services.libraryAccess.startImport { [self] in
            defer {
                task = nil
                progress = nil
                // Reserve the next import before releasing this gate. Cancelling one
                // request must not cancel a later Open In from the same scene.
                if !pending.isEmpty {
                    let next = pending.removeFirst()
                    _ = start([], retained: next.batch, generation: next.generation, in: app)
                }
                if !running {
                    app.restoreLastScoreIfNeeded()
                    if !failures.isEmpty {
                        app.errorMessage = failures.joined(separator: "\n")
                        failures.removeAll()
                    }
                }
            }
            do {
                let batch: ScoreImportBatch
                if let retained { batch = retained }
                else { batch = try await ScoreImportBatch.prepare(urls, documents: app.store.documentsURL) }
                defer { batch.cleanUp() }
                DebugLog.write("import staged \(batch.items.count)")
                try await process(batch, generation: generation, in: app)
            } catch is CancellationError {
                // Previously accepted imports remain in the library.
            } catch {
                DebugLog.write("import failed \((error as NSError).domain) \((error as NSError).code)")
                if !Task.isCancelled { report(error.localizedDescription, in: app) }
            }
        }
        guard task != nil else {
            retained?.cleanUp()
            discardPending()
            app.errorMessage = "The library is busy. Try opening this file again."
            return false
        }
        return true
    }

    private func process(_ batch: ScoreImportBatch, generation: UInt64, in app: AppModel) async throws {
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
                documents.append(try item.validatedPDF())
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
        if let first, generation == app.navigationGeneration, app.tabs.active?.annotations?.finishEditing(saving: true) != false {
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
