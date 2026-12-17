import Foundation

enum GeneratedPDF {
    /// Use the same comparison when reserving a name on disk or for sharing.
    static func filenameKey(_ filename: String) -> String {
        filename.folding(options: .caseInsensitive, locale: nil)
    }

    static func temporaryURL(named title: String, extension ext: String = "pdf") -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(filename(named: title, extension: ext))
    }

    static func filename(named title: String, extension ext: String = "pdf") -> String {
        var name = title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = "." + ext
        if name.lowercased().hasSuffix(suffix) { name.removeLast(suffix.count) }
        else if name.lowercased().hasSuffix(".pdf") { name.removeLast(4) }
        return filename(stem: name, extension: ext)
    }

    /// Reserve the entire suffix before shortening the stem. A prefix of Swift
    /// Characters cannot cut a combining sequence or joined emoji in half.
    static func filename(stem: String, extension ext: String, copyNumber: Int = 1) -> String {
        // A leading dot would hide the published file from a library rescan.
        // Drop the full character even when a combining mark follows the dot.
        let stem = String(stem.drop(while: { $0.unicodeScalars.first == "." }))
        let number = copyNumber == 1 ? "" : " \(copyNumber)"
        let suffix = number + (ext.isEmpty ? "" : "." + ext)
        var remaining = 255 - suffix.utf8.count
        if !stem.isEmpty, stem.utf8.count <= remaining { return stem + suffix }
        let fallback = "Score"
        guard remaining >= fallback.utf8.count else { return fallback + number + ".pdf" }
        let prefix = stem.prefix { character in
            remaining -= character.utf8.count
            return remaining >= 0
        }
        return (prefix.isEmpty ? fallback : String(prefix)) + suffix
    }

    static var timestamp: String {
        Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
    }
}
