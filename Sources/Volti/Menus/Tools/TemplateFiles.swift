import Foundation

/// Only isolated, single-page PDFs live here. A template outlives its source
/// score and never references its filename, annotations database or score ID.
struct TemplateFiles: Sendable {
    static let shared = TemplateFiles(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CustomTemplates", isDirectory: true))
    static let maxPages = 40
    let directory: URL

    func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("pdf")
    }

    private static let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]

    private func templateAttributes(_ file: URL) throws -> URLResourceValues? {
        let attributes = try file.resourceValues(forKeys: Self.fileKeys)
        guard attributes.isRegularFile == true, attributes.isSymbolicLink == false else { return nil }
        return attributes
    }

    func list() throws -> [UUID] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(Self.fileKeys))
        let entries = try files.compactMap { file -> (UUID, Date)? in
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  file.lastPathComponent == url(id).lastPathComponent else { return nil }
            guard let attributes = try templateAttributes(file) else { return nil }
            return (id, attributes.contentModificationDate ?? .distantPast)
        }
        return entries.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func add(verifiedPDF data: Data) throws -> UUID {
        var page = PDFPageAssembly()
        try page.append(file: PDFFile(bytes: Array(data)), pages: 0..<1)
        let id = UUID()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The source's Info.Title would override the user's new Save as name.
        try page.document(includeSourceInfo: false).write(to: url(id), options: .atomic)
        return id
    }

    // A picker can outlive the directory listing that supplied its IDs.
    private func existingTemplate(_ id: UUID) throws -> URL {
        let file = url(id)
        guard try templateAttributes(file) != nil else { throw PDFError("Invalid template file.") }
        return file
    }

    func remove(_ id: UUID) throws {
        let file = try existingTemplate(id)
        // Never recursively remove a directory, even if the entry changes after validation.
        guard unlink(file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    func document(_ id: UUID, count: Int) throws -> Data {
        guard (1...Self.maxPages).contains(count) else { throw PDFError("Invalid template page count.") }
        let source = try PDFPageAssembly.Source(PDFFile(url: existingTemplate(id)))
        var output = PDFPageAssembly()
        try output.append(source, selecting: Array(repeating: (page: 0, rotation: 0), count: count))
        return try output.document(includeSourceInfo: false)
    }
}
