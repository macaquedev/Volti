import Foundation

func checkIndexBrowser() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Documents", isDirectory: true)
    let nested = folder.appendingPathComponent("Nested.csv", isDirectory: true)
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let browser = DelimitedFileDirectory(directory: folder)
    func create(_ name: String, in directory: URL, modified: TimeInterval = 0) throws -> DiskFile {
        let url = directory.appendingPathComponent(name)
        try Data("Row,1".utf8).write(to: url, options: .withoutOverwriting)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000 + modified)], ofItemAtPath: url.path)
        return try DiskFile(url: url)
    }
    func mustFail(_ body: () throws -> Void) {
        do { try body(); preconditionFailure("Unexpected index file access") } catch {}
    }

    let old = try create("0Index.csv", in: folder)
    let newest = try create("0Span.tsv", in: folder, modified: 1)
    let second = try create("Air 2.CSV", in: folder)
    let tenth = try create("Air 10.TSV", in: folder)
    let external = try create("Outside.csv", in: root)
    let other = try create("Nested.tsv", in: nested)
    let pdf = try create("Book.pdf", in: folder)
    let hidden = try create(".Private.csv", in: folder)
    try fm.createSymbolicLink(at: folder.appendingPathComponent("Alias.csv"), withDestinationURL: external.url)
    let flat = try browser.files()
    precondition(flat.sorted(by: DelimitedFileDirectory.Sort.filename.precedes) == [old, newest, second, tenth])
    precondition(flat.sorted(by: DelimitedFileDirectory.Sort.newest.precedes) == [newest, old, second, tenth])
    let read = try browser.read(newest)
    precondition(read.format == .tsv && read.data == Data("Row,1".utf8))
    let sections = try browser.list()
    precondition(sections.map(\.id) == ["#", "A"])
    precondition(sections.flatMap(\.files) == [newest, old, second, tenth])
    // Model the sandbox alias in an ancestor, not a symlink at the Documents boundary.
    let prefix = root.appendingPathComponent("Sandbox", isDirectory: true)
    try fm.createSymbolicLink(at: prefix, withDestinationURL: root)
    let alternate = prefix.appendingPathComponent("Documents", isDirectory: true)
    let scoped = DelimitedFileDirectory(directory: alternate)
    let listed = try scoped.list().flatMap(\.files)
    precondition(listed.map(\.name) == [newest, old, second, tenth].map(\.name))
    for file in listed {
        precondition(file.url == alternate.appendingPathComponent(file.name, isDirectory: false))
        try scoped.validate(file)
    }
    mustFail { try scoped.validate(old) }
    for excluded in [external, other, pdf, hidden] {
        mustFail { try browser.remove(excluded) }
        let current = try DiskFile(url: excluded.url)
        precondition(current == excluded)
    }

    try fm.moveItem(at: old.url, to: root.appendingPathComponent("Original.csv"))
    let replacement = try create(old.name, in: folder)
    mustFail { _ = try browser.read(old) }
    mustFail { try browser.validate(old) }
    mustFail { try browser.remove(old) }
    try browser.validate(replacement)
    try fm.removeItem(at: second.url)
    try fm.createSymbolicLink(at: second.url, withDestinationURL: external.url)
    mustFail { _ = try browser.read(second) }
    mustFail { try browser.remove(second) }
    let link = root.appendingPathComponent("Alias", isDirectory: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: folder)
    let alias = DelimitedFileDirectory(directory: link)
    mustFail { _ = try alias.list() }
    try browser.remove(newest)
    precondition(!fm.fileExists(atPath: newest.url.path))
    try browser.validate(tenth)
    print("PASS: CSV/TSV sections, newest first, natural ties, stale paths, symlinks and scoped deletion")
}
