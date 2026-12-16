import Foundation

enum GeneratedPDF {
    static func temporaryURL(named title: String) -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var name = title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".pdf") { name.removeLast(4) }
        name = String(name.drop(while: { $0 == "." }))
        while name.utf8.count > 251 { name.removeLast() }
        return folder.appendingPathComponent((name.isEmpty ? "Score" : name) + ".pdf")
    }

    static var timestamp: String {
        Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
    }
}
