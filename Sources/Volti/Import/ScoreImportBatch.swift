import Foundation

/// Drop providers may remove their files as soon as the drop callback returns.
/// Retain only private copies, except for PDFs already owned by the library.
struct ScoreImportBatch: Sendable {
    enum Kind: Sendable {
        case pdf, text, score, setlist

        init?(_ url: URL) {
            guard url.isFileURL else { return nil }
            switch url.pathExtension.lowercased() {
            case "pdf": self = .pdf
            case "txt", "rtf", "docx": self = .text
            case "4sc": self = .score
            case "4ss": self = .setlist
            default: return nil
            }
        }
    }

    struct Item: Sendable {
        let url: URL
        let kind: Kind
        var title: String { url.deletingPathExtension().lastPathComponent }

        var inPlace: DiskFile? = nil

        func validatedPDF() throws -> URL {
            if let inPlace, try DiskFile(url: url) != inPlace { throw CocoaError(.fileReadUnknown) }
            return url
        }

        func parseShare() async throws -> ForScoreShare {
            try Task.checkCancellation()
            let share = try ForScoreShare.parse(Data(contentsOf: url, options: .mappedIfSafe))
            guard kind == .score ? share.format == .score : kind == .setlist && share.format != .score else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return share
        }

        func writeConvertedPDF(_ data: Data) async throws -> URL {
            try Task.checkCancellation()
            let filename = GeneratedPDF.filename(named: title)
            let pdf = url.deletingLastPathComponent().appendingPathComponent(filename)
            try data.write(to: pdf, options: .withoutOverwriting)
            return pdf
        }
    }

    let items: [Item]
    private let folder: URL

    static func prepare(_ urls: [URL], documents: URL) async throws -> Self {
        try Self(urls, documents: documents)
    }

    init(_ urls: [URL], documents: URL) throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            items = try urls.enumerated().map { index, source in
                try Task.checkCancellation()
                guard let kind = Kind(source) else { throw CocoaError(.fileReadUnsupportedScheme) }
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let file = try DiskFile(url: source)
                switch kind {
                case .pdf:
                    if ScoreDestinations.isLibraryPDF(source, in: documents) {
                        return Item(url: source, kind: kind, inPlace: file)
                    }
                case .score, .setlist:
                    guard file.size <= ForScoreShare.maxBytes else { throw CocoaError(.fileReadTooLarge) }
                case .text:
                    guard file.size <= TextDocument.maxBytes else { throw CocoaError(.fileReadTooLarge) }
                }
                let folder = directory.appendingPathComponent(String(index), isDirectory: true)
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                let copy = folder.appendingPathComponent(file.name)
                try manager.copyItem(at: source, to: copy)
                guard try DiskFile(url: copy).size == file.size, try DiskFile(url: source) == file else {
                    throw CocoaError(.fileReadUnknown)
                }
                return Item(url: copy, kind: kind)
            }
            folder = directory
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }
}
