import SwiftUI
@preconcurrency import PDFKit

struct DocumentMatch: Identifiable, Sendable {
    let id: Int
    let page: Int
    let snippet: String
}

enum DocumentSearch {
    static let maximumMatches = 500

    static func find(_ query: String, in url: URL) async -> [DocumentMatch] {
        await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: url) else { return [] }
            let selections = document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
            return selections.prefix(maximumMatches).enumerated().compactMap { index, selection in
                guard let page = selection.pages.first else { return nil }
                let context = selection.copy() as? PDFSelection ?? selection
                context.extendForLineBoundaries()
                let snippet = (context.string ?? selection.string ?? query)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return DocumentMatch(id: index, page: document.index(for: page), snippet: snippet)
            }
        }.value
    }
}

struct DocumentSearchResults: View {
    let model: ReaderModel
    let query: String
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var matches: [DocumentMatch]?

    var body: some View {
        List {
            Section {
                if let matches {
                    ForEach(matches) { row($0) }
                    if matches.isEmpty {
                        Text("No text matching \u{2018}\(query)\u{2019} was found. Scanned scores without a text layer cannot be searched.")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.panel.secondaryText)
                            .listRowSeparator(.hidden)
                            .panelListRow()
                    }
                } else {
                    ProgressView().tint(Theme.panel.primaryText).frame(maxWidth: .infinity).padding(.vertical, 30)
                        .listRowSeparator(.hidden)
                        .panelListRow()
                }
            } header: {
                PanelSectionHeader(title: matches.map { "\($0.count) \($0.count == 1 ? "Match" : "Matches") in \(model.title)" } ?? model.title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .background(Theme.panel.sidebar)
                    .listRowInsets(EdgeInsets())
            }
        }
        .darkPanelList()
        .contentMargins(.horizontal, 85, for: .scrollContent)
        .task(id: query) { matches = await DocumentSearch.find(query, in: app.store.fileURL(for: model.score)) }
    }

    private func row(_ match: DocumentMatch) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text("p. \(match.page + 1)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 56, alignment: .leading)
            highlightedSearchText(match.snippet, query: query)
                .font(.system(size: 17))
                .lineLimit(2)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .rowAction {
            model.show(physicalPage: match.page)
            shell.dismissMenu()
            shell.controlsVisible = false
        }
        .accessibilityIdentifier("menu.search.match.\(match.id)")
        .panelListRow()
    }
}

func highlightedSearchText(_ snippet: String, query: String) -> Text {
    guard !query.isEmpty else { return Text(snippet) }
    var attributed = AttributedString(snippet)
    attributed.foregroundColor = Theme.panel.primaryText
    var searchStart = attributed.startIndex
    while let range = attributed[searchStart...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
        attributed[range].foregroundColor = Theme.panel.accent
        attributed[range].font = .system(size: 17, weight: .semibold)
        guard range.upperBound > searchStart else { break }
        searchStart = range.upperBound
    }
    return Text(attributed)
}
