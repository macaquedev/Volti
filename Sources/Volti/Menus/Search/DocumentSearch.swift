import SwiftUI
@preconcurrency import PDFKit

struct DocumentMatch: Identifiable, Sendable {
    let id: Int
    let page: Int
    let snippet: String
    let area: CGRect?
}

enum DocumentSearch {
    static let maximumMatches = 500

    static func find(_ query: String, in source: PDFSource) async throws -> [DocumentMatch] {
        let search = Task.detached(priority: .userInitiated) { () throws -> [DocumentMatch] in
            guard let document = try source.document() else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            let selections = document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            return try selections.prefix(maximumMatches).enumerated().compactMap { index, selection in
                try Task.checkCancellation()
                guard let page = selection.pages.first else { return nil }
                let area = normalizedArea(selection.bounds(for: page), on: page)
                let context = selection.copy() as? PDFSelection ?? selection
                context.extendForLineBoundaries()
                let snippet = (context.string ?? selection.string ?? query)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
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
    @State private var matches: [DocumentMatch]?

    var body: some View {
        Group {
            if let matches {
                if matches.isEmpty {
                    Text("No results found")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.primaryText)
                        .panelListRow()
                }
                ForEach(matches) { row($0) }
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
            matches = results
        } catch {
            if !Task.isCancelled {
                app.errorMessage = error.localizedDescription
                matches = []
            }
        }
    }

    @ViewBuilder
    private func row(_ match: DocumentMatch) -> some View {
        if let physical = model.score.physicalPage(forRelativePage: match.page) {
            SearchPageRow(title: "Page \(match.page + 1)", snippet: match.snippet, query: query,
                          current: model.physicalPage == physical) {
                guard app.store.pdfSource(for: model.score) == source else { return }
                model.show(physicalPage: physical, at: match.area.map { CGPoint(x: $0.midX, y: $0.midY) })
                // Dismissing the search sheet can replace the canvas while refitting
                // the page. Highlight on the final canvas once that transition ends.
                withAnimation(Motion.sheetClose, completionCriteria: .removed) {
                    shell.dismissForReading()
                    shell.controlsVisible = false
                } completion: {
                    if let area = match.area, app.store.pdfSource(for: model.score) == source {
                        model.highlightText(physical, area)
                    }
                }
            }
            .accessibilityIdentifier("menu.search.match.\(match.id)")
        }
    }
}

struct SearchPageRow: View {
    let title: String
    let snippet: String
    let query: String
    let current: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(current ? Theme.panel.accent : Theme.panel.primaryText)
            highlightedSearchText(snippet, query: query, current: current)
                .font(.system(size: 15))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 68.5, alignment: .leading)
        .contentShape(Rectangle())
        .rowAction(action)
        .panelListRow()
    }
}

private func highlightedSearchText(_ snippet: String, query: String, current: Bool) -> Text {
    guard !query.isEmpty else { return Text(snippet) }
    var attributed = AttributedString(snippet)
    attributed.foregroundColor = current ? Theme.panel.accent : Theme.panel.secondaryText
    var searchStart = attributed.startIndex
    while let range = attributed[searchStart...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
        attributed[range].foregroundColor = Theme.panel.accent
        guard range.upperBound > searchStart else { break }
        searchStart = range.upperBound
    }
    return Text(attributed)
}
