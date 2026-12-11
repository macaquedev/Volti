@preconcurrency import PDFKit

struct TocEntry: Identifiable, Sendable {
    let id: Int
    let label: String
    let page: Int
    let depth: Int
}

enum TableOfContents {
    static func load(url: URL) async -> [TocEntry] {
        await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: url), let root = document.outlineRoot else { return [] }
            var entries: [TocEntry] = []
            func walk(_ node: PDFOutline, depth: Int) {
                for index in 0..<node.numberOfChildren {
                    guard let child = node.child(at: index) else { continue }
                    if let label = child.label, let page = child.destination?.page {
                        entries.append(TocEntry(id: entries.count, label: label, page: document.index(for: page), depth: depth))
                    }
                    walk(child, depth: depth + 1)
                }
            }
            walk(root, depth: 0)
            return entries
        }.value
    }
}
