import SwiftUI
@preconcurrency import PDFKit

struct DocumentMatch: Identifiable, Sendable {
    let id: Int
    let page: Int
    let snippet: DocumentSnippet
    let area: CGRect?
}

/// PDFKit reports offsets in UTF-16. Keep the selected occurrence separate
/// from other matches in the 20 characters of context on either side.
struct DocumentSnippet: Sendable {
    let text: String
    let focus: NSRange

    init(page: NSString?, match: NSRange?, fallback: @autoclosure () -> String) {
        let excerpt: String
        if let page, let match, match.location >= 0, match.length > 0,
           match.location <= page.length, match.length <= page.length - match.location {
            let start = max(0, match.location - 20)
            let end = min(page.length, NSMaxRange(match) + 20)
            let window = page.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
            let prefix = window.location > 0 ? "…" : ""
            let suffix = NSMaxRange(window) < page.length ? "…" : ""
            excerpt = prefix + page.substring(with: window) + suffix
            focus = NSRange(location: prefix.utf16.count + match.location - window.location, length: match.length)
        } else {
            excerpt = fallback()
            focus = NSRange(location: 0, length: excerpt.utf16.count)
        }
        text = excerpt.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }
}

enum DocumentSearch {
    static func find(_ query: String, in source: PDFSource) async throws -> [DocumentMatch] {
        let search = Task.detached(priority: .userInitiated) { () throws -> [DocumentMatch] in
            try Task.checkCancellation()
            guard let document = try source.document() else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            let selections = document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            try Task.checkCancellation()
            // Bookmark counts and choices use every occurrence. Only keep
            // extracted page text for the current run of matches.
            var currentPage: PDFPage?
            var pageText: NSString?
            return try selections.enumerated().compactMap { index, selection in
                try Task.checkCancellation()
                guard let page = selection.pages.first else { return nil }
                let area = normalizedArea(selection.bounds(for: page), on: page)
                if page !== currentPage {
                    currentPage = page
                    pageText = page.string as NSString?
                }
                let range = selection.numberOfTextRanges(on: page) == 1 ? selection.range(at: 0, on: page) : nil
                let snippet = DocumentSnippet(page: pageText, match: range, fallback: selection.string ?? query)
                return DocumentMatch(id: index, page: document.index(for: page), snippet: snippet, area: area)
            }
        }
        return try await withTaskCancellationHandler { try await search.value } onCancel: { search.cancel() }
    }

    /// PDFKit returns bottom-left page coordinates. Account for both an
    /// offset CropBox and the original PDF's rotation before entering reader space.
    private static func normalizedArea(_ area: CGRect, on page: PDFPage) -> CGRect? {
        guard let ref = page.pageRef, !area.isEmpty else { return nil }
        let paper = CGRect(origin: .zero, size: page.displayedCropSize)
        guard !paper.isEmpty else { return nil }
        let transform = ref.getDrawingTransform(.cropBox, rect: paper, rotate: 0, preserveAspectRatio: false)
        let rect = area.applying(transform).intersection(paper)
        guard !rect.isEmpty else { return nil }
        return CGRect(x: rect.minX / paper.width, y: 1 - rect.maxY / paper.height,
                      width: rect.width / paper.width, height: rect.height / paper.height)
    }
}

struct DocumentSearchResults: View {
    let model: ReaderModel
    let query: String
    let source: PDFSource
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var result: (query: String, matches: [DocumentMatch])?

    var body: some View {
        Group {
            // SwiftUI can reuse this section after a new Find on the same PDF.
            if let result, result.query == query {
                if result.matches.isEmpty {
                    Text("No results found")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.primaryText)
                        .panelListRow()
                }
                ForEach(result.matches) { row($0) }
            } else {
                ProgressView().tint(Theme.panel.primaryText)
                    .frame(maxWidth: .infinity)
                    .panelListRow()
                    .task(id: query) { await load() }
            }
        }
    }

    private func load() async {
        do {
            let results = try await DocumentSearch.find(query, in: source)
            try Task.checkCancellation()
            result = (query, results)
        } catch {
            if !Task.isCancelled {
                app.errorMessage = error.localizedDescription
                result = (query, [])
            }
        }
    }

    @ViewBuilder
    private func row(_ match: DocumentMatch) -> some View {
        if let physical = model.score.physicalPage(forRelativePage: match.page) {
            SearchPageRow(match: match, query: query, current: model.physicalPage == physical) {
                guard app.tabs.active === model, app.store.pdfSource(for: model.score) == source else { return }
                let origin = model.currentPage
                // Dismissing the search sheet can replace the canvas while refitting
                // the page. Highlight on the final canvas once that transition ends.
                withAnimation(Motion.sheetClose, completionCriteria: .removed) {
                    shell.dismissForReading()
                    shell.controlsVisible = false
                } completion: {
                    guard app.tabs.active === model, model.currentPage == origin, shell.menu != .search,
                          app.store.pdfSource(for: model.score) == source else { return }
                    model.revealTextMatch(physical, match.area)
                }
            }
            .panelListRow()
            .accessibilityIdentifier("menu.search.match.\(match.id)")
        }
    }
}

struct SearchPageRow: View {
    let title: String
    let snippet: String
    let query: String
    let current: Bool
    var focus: NSRange? = nil
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(current ? Theme.panel.accent : Theme.panel.primaryText)
            highlightedSearchText(snippet, query: query, current: current, focus: focus)
                .font(.system(size: 15))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 68.5, alignment: .leading)
        .contentShape(Rectangle())
        .rowAction(action)
    }
}

extension SearchPageRow {
    init(match: DocumentMatch, query: String, current: Bool, action: @escaping () -> Void) {
        self.init(title: "Page \(match.page + 1)", snippet: match.snippet.text, query: query,
                  current: current, focus: match.snippet.focus, action: action)
    }
}

private func highlightedSearchText(_ snippet: String, query: String, current: Bool, focus: NSRange?) -> Text {
    guard !query.isEmpty else { return Text(snippet) }
    var attributed = AttributedString(snippet)
    attributed.foregroundColor = current ? Theme.panel.accent : Theme.panel.secondaryText
    if let focus {
        if let selected = Range(focus, in: snippet), let range = Range(selected, in: attributed) {
            attributed[range].foregroundColor = Theme.panel.accent
        }
        return Text(attributed)
    }
    var searchStart = attributed.startIndex
    while let range = attributed[searchStart...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
        attributed[range].foregroundColor = Theme.panel.accent
        guard range.upperBound > searchStart else { break }
        searchStart = range.upperBound
    }
    return Text(attributed)
}
