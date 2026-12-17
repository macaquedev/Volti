import Foundation

/// Bookmark indexes and metadata imports share the CSV and TSV files in Documents.
struct DelimitedFileDirectory: Sendable {
    let directory: URL

    enum Sort: String, Sendable {
        case filename, newest

        func precedes(_ lhs: DiskFile, _ rhs: DiskFile) -> Bool {
            if self == .newest, lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
        }
    }

    private func checkDirectory() throws {
        var info = stat()
        guard directory.isFileURL, lstat(directory.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    private func format(of url: URL) -> DelimitedText? {
        let name = url.lastPathComponent
        guard let format = DelimitedText(rawValue: url.pathExtension.lowercased()),
              !name.hasPrefix("."), !name.contains("\\"), !name.contains("\0"),
              url.absoluteURL == directory.appendingPathComponent(name, isDirectory: false).absoluteURL else { return nil }
        return format
    }

    func files() throws -> [DiskFile] {
        try checkDirectory()
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                              options: .skipsHiddenFiles)
        // Enumeration can return another spelling of the sandbox path (/private/var vs /var).
        // Use only each direct child's name and retain the trusted Documents URL for all checks.
        return urls.compactMap { child -> DiskFile? in
            let url = directory.appendingPathComponent(child.lastPathComponent, isDirectory: false)
            guard format(of: url) != nil else { return nil }
            return try? DiskFile(url: url)
        }
    }

    func read(_ file: DiskFile) throws -> (format: DelimitedText, data: Data) {
        let format = try validate(file)
        let data = try Data(contentsOf: file.url)
        try validate(file)
        return (format, data)
    }

    @discardableResult
    func validate(_ file: DiskFile) throws -> DelimitedText {
        try checkDirectory()
        guard let format = format(of: file.url), try DiskFile(url: file.url) == file else {
            throw CocoaError(.fileReadUnknown)
        }
        return format
    }

    func remove(_ file: DiskFile) throws {
        try validate(file)
        // Never recurse if a folder replaces a listed file.
        guard unlink(file.url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
