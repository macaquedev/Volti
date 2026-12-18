import Foundation
import Observation
import SwiftUI

enum BookmarkKindMemory {
    private static let key = "bookmark.lastKindIsPage"

    static var lastKindIsPage: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

@MainActor
@Observable
final class BookmarkDraft: Identifiable {
    nonisolated let id = UUID()
    let score: Score
    let pageCount: Int
    private(set) var existing: PageBookmark?
    var title = ""
    var fromText: String
    private(set) var isItem: Bool
    // Keep the draft range when switching to Page and back. Only an Item
    // exposes an end page for persistence.
    private var itemEnd: String
    var toText: String? { isItem ? itemEnd : nil }
    private(set) var previewPage: Int

    init(score: Score, pageCount: Int, page: Int) {
        self.score = score
        self.pageCount = max(pageCount, 1)
        existing = nil
        let start = min(max(page, 0), self.pageCount - 1)
        previewPage = start
        fromText = String(start + 1)
        itemEnd = String(start + 1)
        isItem = !BookmarkKindMemory.lastKindIsPage
    }

    init(score: Score, pageCount: Int, bookmark: PageBookmark) {
        self.score = score
        self.pageCount = max(pageCount, 1)
        existing = bookmark
        title = bookmark.title
        previewPage = min(max(bookmark.startPage, 0), self.pageCount - 1)
        fromText = String(bookmark.startPage + 1)
        itemEnd = bookmark.endPage.map { String($0 + 1) } ?? ""
        isItem = bookmark.isItem
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    // SwiftUI may still read or commit the focused field as it disappears.
    // Its binding must stay valid without turning a Page back into an Item.
    var endField: String {
        get { toText ?? "" }
        set { if isItem { itemEnd = newValue } }
    }
    var startPage: Int? { pageIndex(fromText) }
    var endPage: Int? { toText.flatMap(pageIndex) }

    private func pageIndex(_ text: String) -> Int? {
        guard let number = Int(text), (1...pageCount).contains(number) else { return nil }
        return number - 1
    }

    func selectItem(_ item: Bool) {
        guard item != isItem else { return }
        isItem = item
        if existing == nil { BookmarkKindMemory.lastKindIsPage = !item }
    }

    /// The arrows browse the PDF without changing the entered range.
    func preview(_ page: Int) {
        guard (0..<pageCount).contains(page) else { return }
        previewPage = page
    }

    /// Picking a text occurrence starts a one-page range, even if To is hidden.
    func selectPage(_ page: Int) {
        guard (0..<pageCount).contains(page) else { return }
        setFields(at: page)
    }

    private func setFields(at page: Int) {
        // After + the suggested range can start just beyond the last page.
        // Only the preview must stay on an existing sheet.
        previewPage = min(page, pageCount - 1)
        fromText = String(page + 1)
        itemEnd = fromText
    }

    struct Issue {
        let message: String
        var title = false
        var from = false
        var to = false
    }

    var isValid: Bool { issue == nil }

    var issue: Issue? {
        if trimmedTitle.isEmpty { return Issue(message: "A title is required.", title: true) }
        let from = Int(fromText) ?? 0
        // New bookmarks still report an out-of-document To after switching
        // to Page. Blank and reversed ranges only affect Item validation.
        let to = isItem || existing == nil ? Int(itemEnd) ?? 0 : 0
        if !isItem && from < 1 {
            return Issue(message: "A “from” page number is required.", from: true)
        }
        if isItem && (from < 1 || to < 1) {
            return Issue(message: "“From” and “To” fields can only contain positive numbers.",
                         from: from < 1, to: to < 1)
        }
        if from > pageCount || to > pageCount {
            return Issue(message: "Page numbers cannot be greater than the file’s page count.",
                         from: from > pageCount, to: from <= pageCount)
        }
        if isItem && to < from {
            return Issue(message: "The last page is less than the first page.", from: true, to: true)
        }
        return nil
    }

    private(set) var isSaving = false
    var saveError: String?

    /// Claim the submission before creating the task. Save and + share this
    /// gate, so a second tap cannot insert the same bookmark while awaiting SQL.
    @discardableResult
    func save(in store: CollectionsStore, addAnother: Bool, onSuccess: @escaping () -> Void) -> Task<Void, Never>? {
        guard isValid, let start = startPage, !isSaving else { return nil }
        guard let scoreID = score.id else {
            saveError = "This score is no longer available."
            return nil
        }
        let document = AnnotationDocument(scoreID: scoreID, sha256: score.sha256, addedAt: score.addedAt)
        let name = trimmedTitle
        let end = endPage
        // + advances from To, including the retained To on a new Page draft.
        // An edited Page has no To and starts the next draft on page one.
        let next = existing != nil && !isItem ? 0 : (pageIndex(itemEnd).map { $0 + 1 } ?? 0)
        isSaving = true
        saveError = nil
        return Task {
            defer { isSaving = false }
            do {
                try await store.saveBookmark(existing, for: document, title: name, startPage: start, endPage: end)
            } catch {
                saveError = error.localizedDescription
                return
            }
            if existing?.isItem == false && isItem { BookmarkKindMemory.lastKindIsPage = false }
            if addAnother {
                existing = nil
                title = ""
                setFields(at: min(next, Int.max - 1))
            }
            onSuccess()
        }
    }
}

struct BookmarkCard: View {
    @AppStorage(SearchCategory.bookmarkTextKey) private var textSearch = false
    private struct Lookup: Equatable {
        let draftID: UUID
        let query: String
        let source: PDFSource
    }

    @State private var result: (lookup: Lookup, rows: [DocumentMatch])?
    @State private var choosing = false
    @State private var afterPlus = false
    @Bindable var draft: BookmarkDraft
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    private enum Field { case title, from, to }
    @FocusState private var focus: Field?

    private var lookup: Lookup? {
        guard textSearch, draft.existing == nil, !draft.trimmedTitle.isEmpty else { return nil }
        return Lookup(draftID: draft.id, query: draft.trimmedTitle, source: app.store.pdfSource(for: draft.score))
    }

    var body: some View {
        let request = lookup
        let showing = choosing && request != nil && result?.lookup == request
        VStack(spacing: 0) {
            CardHeader(title: showing ? "" : (draft.existing?.title ?? "New Bookmark"),
                       topInset: 10, horizontalInset: 10, height: 65) {
                CircleIconButton(symbol: "xmark", label: showing ? "Close" : "Cancel", iconSize: 22,
                                 fill: Theme.panel.headerControl) {
                    if showing { choosing = false } else { shell.dismissPanel() }
                }
                .accessibilityIdentifier(showing ? "menu.bookmark.matches.close" : "menu.bookmark.cancel")
            } trailing: {
                if !showing { saveButtons }
            }
            if showing, let result {
                List(result.rows) { match in
                    SearchPageRow(match: match, query: result.lookup.query, current: false) {
                        guard choosing, lookup == result.lookup else { return }
                        draft.selectPage(match.page)
                        choosing = false
                    }
                    .panelListRow(highlight: Theme.panel.card)
                    .accessibilityIdentifier("menu.bookmark.match.\(match.id)")
                }
                .darkPanelList()
                .background(Theme.panel.card)
                .padding(.horizontal, 32)
            } else {
                editor
            }
        }
        .disabled(draft.isSaving)
        .alert("Could Not Save Bookmark", isPresented: Binding(
            get: { draft.saveError != nil }, set: { if !$0 { draft.saveError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(draft.saveError ?? "") }
        .onChange(of: afterPlus) { _, active in
            if active { focus = .title }
        }
        .onChange(of: draft.title) { if !draft.title.isEmpty { afterPlus = false } }
        .onChange(of: choosing) { _, active in
            focus = active ? nil : .title
        }
        .task(id: request) {
            guard !Task.isCancelled else { return }
            result = nil
            choosing = false
            guard let request else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled,
                  let rows = try? await DocumentSearch.find(request.query, in: request.source),
                  !Task.isCancelled, request == lookup, !rows.isEmpty else { return }
            result = (request, rows)
        }
        .task(id: draft.id) {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, !choosing, focus == nil else { return }
            focus = .title
        }
    }

    @ViewBuilder private var saveButtons: some View {
        CircleIconButton(symbol: "plus", label: "Save and Add Another",
                         iconSize: 22, tint: draft.isValid ? Theme.panel.primaryText : Theme.panel.disabledText,
                         fill: Theme.panel.headerControl) {
            save(addAnother: true)
        }
        .disabled(!draft.isValid)
        .background(Theme.panel.headerControl, in: Circle())
        .accessibilityIdentifier("menu.bookmark.saveAndNew")
        PillTextButton(title: "Save", isEnabled: draft.isValid, isProminent: true,
                       disabledFill: Theme.panel.disabledAction) { save(addAnother: false) }
            .accessibilityIdentifier("menu.bookmark.save")
    }

    @ViewBuilder private var editor: some View {
        kindPicker.padding(.top, 2)
        fields.padding(.horizontal, 16).padding(.top, 10)
        GeometryReader { geometry in
            let height = max(0, min(300, geometry.size.height - 24, (geometry.size.width - 128) * 1.3))
            if height > 0 {
                let bottom = min(50, max(0, geometry.size.height - height - 24))
                preview(size: CGSize(width: height * 23 / 30, height: height))
                    .padding(.bottom, bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var kindPicker: some View {
        HStack(spacing: 0) {
            kindButton("Item", selected: draft.isItem) { draft.selectItem(true) }
            kindButton("Page", selected: !draft.isItem) {
                if focus == .to { focus = .from }
                draft.selectItem(false)
            }
        }
        .padding(3)
        .background(Theme.panel.selectedRow, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
        .accessibilityIdentifier("menu.bookmark.kind")
    }

    private func kindButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? Theme.panel.sidebar : Theme.panel.primaryText)
                .frame(width: 45, height: 32)
                .background(selected ? Theme.panel.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static let pageNote = "No errors. This will create a simple page reference that will allow you to navigate to this page without making any other changes."
    private static let itemNote = "No errors. This will create a virtual score in your library from the specified pages. The original PDF file will not be affected."

    private var fields: some View {
        let issue = draft.issue
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom, spacing: 8) {
                labelled("Title:") {
                    HStack(spacing: 4) {
                        TextField("", text: $draft.title)
                            .focused($focus, equals: .title)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.panel.primaryText)
                            .accessibilityIdentifier("menu.bookmark.title")
                        if let result, result.lookup == lookup {
                            matchBadge(result.rows.count)
                        }
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 34)
                    .background { fieldBackground }
                    .overlay(alignment: .topTrailing) { errorDot(issue?.title == true && focus != .title && !afterPlus) }
                }
                labelled(draft.isItem ? "From:" : "Page:") {
                    pageField($draft.fromText, field: .from, invalid: issue?.from == true)
                }
                .frame(width: 50)
                if draft.isItem {
                    labelled("To:") {
                        pageField($draft.endField, field: .to, invalid: issue?.to == true)
                    }
                    .frame(width: 50)
                }
            }
            Text(afterPlus ? " " : issue?.message ?? (draft.isItem ? Self.itemNote : Self.pageNote))
                .font(.system(size: 15)).foregroundStyle(Theme.panel.primaryText)
                .frame(minHeight: 36, alignment: .topLeading)
        }
    }

    private func matchBadge(_ count: Int) -> some View {
        Button { choosing = true } label: {
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .bold))
                Text(count, format: .number).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Theme.panel.sidebar)
            .padding(.horizontal, 4)
            .frame(minWidth: 30, minHeight: 20)
            .background(Theme.panel.accent, in: RoundedRectangle(cornerRadius: 5))
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Find in document")
        .accessibilityValue(Text(count, format: .number))
        .accessibilityIdentifier("menu.bookmark.matches")
    }

    private var fieldBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        return shape.fill(Theme.panel.inset)
            .overlay(shape.strokeBorder(Theme.panel.hairline, lineWidth: 0.5))
    }

    @ViewBuilder
    private func errorDot(_ invalid: Bool) -> some View {
        if invalid {
            Circle().fill(.red).frame(width: 14, height: 14)
                .offset(x: 3, y: -5).allowsHitTesting(false)
        }
    }

    private func labelled<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
            field()
        }
    }

    private func pageField(_ text: Binding<String>, field: Field, invalid: Bool) -> some View {
        TextField("", text: text)
            .focused($focus, equals: field)
            .keyboardType(.numberPad)
            .font(.system(size: 15))
            .foregroundStyle(Theme.panel.primaryText)
            .padding(.horizontal, 6)
            .frame(height: 34)
            .background { fieldBackground }
            .overlay(alignment: .topTrailing) { errorDot(invalid) }
            .accessibilityIdentifier(field == .from ? "menu.bookmark.from" : "menu.bookmark.to")
    }

    private func preview(size: CGSize) -> some View {
        HStack(spacing: 18) {
            Button { draft.preview(draft.previewPage - 1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(draft.previewPage > 0 ? Theme.panel.accent : Theme.panel.disabledText)
                    .frame(width: 44, height: 60)
            }
            .buttonStyle(.plain)
            .disabled(draft.previewPage == 0)
            .accessibilityLabel("Previous page")
            PageThumbnail(score: draft.score, page: draft.previewPage, size: size, showsAnnotations: true)
                .shadow(color: Theme.shadow.opacity(0.4), radius: 4)
            Button { draft.preview(draft.previewPage + 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(draft.previewPage < draft.pageCount - 1 ? Theme.panel.accent : Theme.panel.disabledText)
                    .frame(width: 44, height: 60)
            }
            .buttonStyle(.plain)
            .disabled(draft.previewPage >= draft.pageCount - 1)
            .accessibilityLabel("Next page")
        }
    }

    private func save(addAnother: Bool) {
        draft.save(in: app.collections, addAnother: addAnother) {
            guard case .bookmark(let current) = shell.panels.panel, current.id == draft.id else { return }
            if addAnother {
                result = nil
                afterPlus = true
            } else {
                shell.dismissPanel()
            }
        }
    }
}
