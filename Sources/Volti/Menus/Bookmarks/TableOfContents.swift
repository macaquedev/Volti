@preconcurrency import PDFKit

struct TocEntry: Identifiable, Sendable {
    let id: Int
    let label: String
    let page: Int
    let depth: Int
}

enum TableOfContents {
    static func load(source: PDFSource) async -> [TocEntry] {
        await Task.detached(priority: .userInitiated) {
            guard let document = try? source.document(), let root = document.outlineRoot else { return [] }
            var entries: [TocEntry] = []
            func walk(_ node: PDFOutline, depth: Int) {
                for index in 0..<node.numberOfChildren {
                    guard let child = node.child(at: index) else { continue }
                    if let label = child.label, let page = child.destination?.page {
                        let index = document.index(for: page)
                        // A missing destination can return NSNotFound. Still visit its children.
                        if (0..<document.pageCount).contains(index) {
                            entries.append(TocEntry(id: entries.count, label: label, page: index, depth: depth))
                        }
                    }
                    walk(child, depth: depth + 1)
                }
            }
            walk(root, depth: 0)
            return entries
        }.value
    }
}
