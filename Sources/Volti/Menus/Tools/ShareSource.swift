import Foundation

/// All share entry points use the same snapshot and option rules.
enum ShareSource {
    case score(Score)
    case setlist(Setlist)
    case placeholder(String)

    var title: String {
        switch self {
        case .score(let score): score.title
        case .setlist(let list): list.title
        case .placeholder(let title): title
        }
    }

    var id: String {
        switch self {
        case .score(let score): "share-\(score.id ?? 0)"
        case .setlist(let list): "share-setlist-\(list.id ?? 0)"
        case .placeholder(let title): "share-placeholder-\(title)"
        }
    }

    var rangeScore: Score? {
        guard case .score(let score) = self, !score.isBookmark || score.isItemBookmark else { return nil }
        return score
    }

    var links: [LibraryLink] {
        switch self {
        case .score(let score): LibraryLink.links(for: score)
        case .setlist(let list): [.setlist(list.title)]
        case .placeholder: []
        }
    }

    func formats(printing: Bool) -> [ShareFormat] {
        let formats: [ShareFormat] = switch self {
        case .score, .placeholder:
            printing ? [.plain, .annotated] : [.plain, .annotated, .score]
        case .setlist:
            printing ? [.merged, .marked, .text] : [.setlist, .include, .merged, .marked, .text]
        }
        return printing || links.isEmpty ? formats : formats + [.automation]
    }
}

enum ShareFormat: String, Hashable, Sendable {
    case plain = "PDF", annotated = "Annotated PDF"
    case score = "4SC", setlist = "Setlist Only", include = "Include Scores"
    case merged = "Merged PDF", marked = "Annotated Merged PDF"
    case text = "Text List", automation = "Automation"

    var id: String { "share." + String(describing: self) }
    var annotatedPDF: Bool { self == .annotated || self == .marked }

    enum ArchiveKind: Equatable { case score, setlist, text }
    enum Options: Equatable {
        case pdf
        case archive(ArchiveKind)
    }

    func options(for source: ShareSource) -> Options? {
        switch self {
        case .plain: source.rangeScore == nil ? nil : .pdf
        case .annotated, .marked: .pdf
        case .score, .include: .archive(.score)
        case .setlist: .archive(.setlist)
        case .text: .archive(.text)
        case .merged, .automation: nil
        }
    }
}

struct ShareSelection: Equatable {
    let format: ShareFormat
    var pages: Range<Int>?
    var aspect: PDFExportAspect = .standard
    var preferences = ArchivePreferences()
}

extension ShareSource {
    /// Capture the order and the actual library records at the time Share is pressed.
    /// Every PDF action uses the same assembler, including single placeholders.
    @MainActor
    func prepare(_ choice: ShareSelection, in app: AppModel) async throws -> ShareDelivery.Content {
        let store = app.store
        let list: SetlistExport?
        let byID = app.library.scoresByID
        let items: [PDFExportItem]
        switch self {
        case .score(let score):
            list = nil
            items = [.score(score, pages: choice.pages)]
        case .placeholder(let label):
            list = nil
            items = [.placeholder(label)]
        case .setlist(let setlist):
            let snapshot = try SetlistExport(setlist: setlist, library: app.library)
            list = snapshot
            items = snapshot.entries.map { entry in
                if let score = entry.scoreID.flatMap({ byID[$0] }) { return .score(score) }
                return .placeholder(entry.title)
            }
        }

        switch choice.format {
        case .plain, .annotated, .merged, .marked:
            let file = try await store.exportPDF(items: items, named: title,
                                                 annotated: choice.format.annotatedPDF, aspect: choice.aspect)
            return .file(file)
        case .text:
            guard let list else { throw PDFError("Choose a setlist.") }
            return .text(list.text(choice.preferences) { byID[$0]?.composer })
        case .score, .setlist, .include:
            return .file(try await store.archive(items: items, title: title, list: list, choice: choice))
        case .automation:
            throw PDFError("Choose a link to copy.")
        }
    }
}

private extension ScoreStore {
    func archive(items: [PDFExportItem], title: String, list: SetlistExport?, choice: ShareSelection) async throws -> ExportedFile {
        let preferences = choice.preferences
        guard !preferences.limitSharing else {
            throw PDFError("Volti cannot enforce sharing limits on this file. No file was shared.")
        }
        if let list {
            let include = choice.format == .include
            var files: [Int64: ForScoreFile] = [:]
            if include {
                for case let .score(score, _) in items {
                    guard let id = score.id, files[id] == nil else { continue }
                    try Task.checkCancellation()
                    files[id] = try await archiveScore(score, extras: preferences.extras)
                }
            }
            let format: SetlistExport.Format = include ? .includeScores : (preferences.editable ? .editable : .mostCompatible)
            let data = try list.data(for: format, filesByID: files)
            return try ExportedFile(data: data, title: title, kind: .setlist)
        }
        guard let item = items.first else { throw PDFError("Select a score to export.") }
        let name: String, file: ForScoreFile
        switch item {
        case .score(let score, _):
            name = score.exportPDFFilename
            file = try await archiveScore(score, extras: preferences.extras)
        case .placeholder(let label):
            name = GeneratedPDF.filename(named: label)
            let pdf = try await renderPDF(items: [item], title: label, annotated: false, aspect: .original).data
            file = ForScoreFile(pdf: pdf)
        }
        let data = try file.data(filename: name, title: title)
        return try ExportedFile(data: data, title: title, kind: .score)
    }

    func archiveScore(_ score: Score, extras: Bool) async throws -> ForScoreFile {
        let buttons = extras ? try await archiveButtons(for: score) : []
        let pdf = try await renderPDF(items: [.score(score)], title: score.title, annotated: extras,
                                      aspect: .original, preserveUnmarked: true).data
        return ForScoreFile(pdf: pdf, metadata: extras ? ForScoreMetadata(score) : nil, buttons: buttons)
    }
}
