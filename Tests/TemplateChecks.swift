import Foundation

#if !PDF_HOST_BATCH
@main
#endif
struct TemplateChecks {
    static func main() throws {
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let original = try Data(contentsOf: urls[0])
        let files = TemplateFiles(directory: urls[1])
        let first = try files.add(verifiedPDF: original)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                              ofItemAtPath: files.url(first).path)
        let second = try files.add(verifiedPDF: original)
        try Data().write(to: urls[1].appendingPathComponent("unrelated.pdf"))
        let restored = TemplateFiles(directory: urls[1])
        let ids = try restored.list()
        precondition(ids == [second, first])
        try Data(contentsOf: restored.url(second)).write(to: urls[2])
        try restored.remove(second)
        try restored.document(first, count: 3).write(to: urls[3])
        let remaining = try restored.list()
        precondition(remaining == [first])
        for invalid in [-1, 0, TemplateFiles.maxPages + 1] {
            do {
                _ = try restored.document(first, count: invalid)
                preconditionFailure("Accepted invalid repeat count")
            } catch is PDFError {}
        }
        do {
            _ = try restored.add(verifiedPDF: Data("not a PDF".utf8))
            preconditionFailure("Saved an invalid template")
        } catch is PDFError {}
        // A second window may still hold the old ID after a template disappears.
        // A replacement at that path must not be read through a symlink or
        // recursively deleted if it is now a directory.
        let stale = restored.url(second)
        let manager = FileManager.default
        try manager.createDirectory(at: stale, withIntermediateDirectories: false)
        let other = stale.appendingPathComponent("unrelated.pdf")
        try original.write(to: other)
        do {
            try restored.remove(second)
            preconditionFailure("Removed an unrelated directory")
        } catch is PDFError {}
        let preserved = try Data(contentsOf: other)
        precondition(preserved == original)

        let alias = UUID()
        try manager.createSymbolicLink(at: restored.url(alias), withDestinationURL: urls[0])
        do {
            _ = try restored.document(alias, count: 1)
            preconditionFailure("Read a symbolic link as a template")
        } catch is PDFError {}
        do {
            try restored.remove(alias)
            preconditionFailure("Removed an unrelated link")
        } catch is PDFError {}
        let destination = try manager.destinationOfSymbolicLink(atPath: restored.url(alias).path)
        precondition(destination == urls[0].path)

        try restored.remove(first)
        let empty = try restored.list()
        let unchanged = try Data(contentsOf: urls[0])
        precondition(empty.isEmpty && unchanged == original)
    }
}
