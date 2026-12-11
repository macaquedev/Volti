import Foundation

enum SortKey {
    private static let leadingArticles = ["the ", "a ", "an "]

    static func title(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        for article in leadingArticles where lowered.hasPrefix(article) && lowered.count > article.count {
            return String(trimmed.dropFirst(article.count))
        }
        return trimmed
    }

    static func sectionLetter(_ title: String) -> String {
        guard let first = SortKey.title(title)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .uppercased().first, first.isLetter else { return "#" }
        return String(first)
    }
}
