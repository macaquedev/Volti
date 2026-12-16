import SwiftUI

enum BookmarkKindMemory {
    private static let key = "bookmark.lastKindIsPage"

    static var lastKindIsPage: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

struct BookmarkDraft: Identifiable {
    let id = UUID()
    let score: Score
    let pageCount: Int
    var existing: PageBookmark?
    var title = ""
    var startPage: Int
    var endPage: Int?

    init(score: Score, pageCount: Int, page: Int) {
        self.score = score
        self.pageCount = max(pageCount, 1)
        startPage = page
        endPage = BookmarkKindMemory.lastKindIsPage ? nil : page
    }

    init(score: Score, pageCount: Int, bookmark: PageBookmark) {
        self.score = score
        self.pageCount = max(pageCount, 1)
        existing = bookmark
        title = bookmark.title
        startPage = bookmark.startPage
        endPage = bookmark.endPage
    }
}

struct BookmarkCard: View {
    @AppStorage("setting.bookmarkTextSearch") private var textSearch = true
    @State private var matchingPages: [Int] = []
    @State private var draft: BookmarkDraft
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @FocusState private var titleFocused: Bool

    init(draft: BookmarkDraft) {
        _draft = State(initialValue: draft)
    }

    private var isItem: Bool { draft.endPage != nil }
    private var trimmedTitle: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { !trimmedTitle.isEmpty && (draft.endPage ?? draft.startPage) >= draft.startPage }

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: draft.existing == nil ? "New Bookmark" : "Edit Bookmark") {
                CircleIconButton(symbol: "xmark", label: "Cancel", action: shell.dismissPanel)
                    .accessibilityIdentifier("menu.bookmark.cancel")
            } trailing: {
                if draft.existing == nil {
                    CircleIconButton(symbol: "plus", label: "Save and Add Another", tint: isValid ? Theme.panel.primaryText : Theme.panel.disabledLabel) {
                        saveAndContinue()
                    }
                    .disabled(!isValid)
                    .accessibilityIdentifier("menu.bookmark.saveAndNew")
                }
                PillTextButton(title: "Save", isEnabled: isValid, isProminent: true) { saveAndClose() }
                    .accessibilityIdentifier("menu.bookmark.save")
            }
            kindPicker.padding(.top, 2)
            fields.padding(.horizontal, 20).padding(.top, 18)
            Spacer(minLength: 12)
            preview
            Spacer(minLength: 24)
        }
        .task(id: trimmedTitle) {
            matchingPages = []
            let query = trimmedTitle
            guard textSearch, !query.isEmpty, draft.existing == nil else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let results = await DocumentSearch.find(query, in: app.store.fileURL(for: draft.score))
            guard !Task.isCancelled else { return }
            matchingPages = Set(results.map(\.page)).sorted()
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            titleFocused = true
        }
    }

    private var kindPicker: some View {
        HStack(spacing: 0) {
            kindButton("Item", selected: isItem) {
                draft.endPage = max(draft.startPage, draft.endPage ?? draft.startPage)
                remember(isPage: false)
            }
            kindButton("Page", selected: !isItem) {
                draft.endPage = nil
                remember(isPage: true)
            }
        }
        .padding(3)
        .background(Theme.panel.recessed, in: Capsule())
        .accessibilityIdentifier("menu.bookmark.kind")
    }

    private func remember(isPage: Bool) {
        if draft.existing == nil { BookmarkKindMemory.lastKindIsPage = isPage }
    }

    private func kindButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(selected ? Theme.panel.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static let pageNote = "No errors. This will create a simple page reference that will allow you to navigate to this page without making any other changes."
    private static let itemNote = "No errors. This will create a virtual score in your library from the specified pages. The original PDF file will not be affected."

    private var fields: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 10) {
                labelled("Title:") {
                    TextField("", text: $draft.title)
                        .focused($titleFocused)
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.primaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 44)
                        .background(Theme.panel.inset)
                        .accessibilityIdentifier("menu.bookmark.title")
                }
                labelled(draft.endPage == nil ? "Page:" : "From:") { pageField(Binding(get: { draft.startPage }, set: setStart), identifier: "from") }
                    .frame(width: 66)
                if let end = draft.endPage {
                    labelled("To:") {
                        pageField(Binding(get: { end }, set: { draft.endPage = clamp($0) }), identifier: "to")
                    }
                    .frame(width: 66)
                }
            }
            if !matchingPages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(matchingPages, id: \.self) { page in
                            Button("Page \(page + 1)") { setStart(page) }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("menu.bookmark.match.\(page + 1)")
                        }
                    }
                }
                .frame(height: 40)
            }
            if trimmedTitle.isEmpty {
                Text("A title is required.").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            } else if let end = draft.endPage, end < draft.startPage {
                Text("The last page must come after the first.").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            } else {
                Text(draft.endPage == nil ? Self.pageNote : Self.itemNote)
                    .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            }
        }
    }

    private func labelled<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
            field()
        }
    }

    private func pageField(_ page: Binding<Int>, identifier: String) -> some View {
        TextField("", value: Binding(get: { page.wrappedValue + 1 }, set: { page.wrappedValue = $0 - 1 }), format: .number)
            .keyboardType(.numberPad)
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(Theme.panel.inset)
            .accessibilityIdentifier("menu.bookmark.\(identifier)")
    }

    private var preview: some View {
        HStack(spacing: 40) {
            Button { setStart(draft.startPage - 1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 26, weight: .medium))
                    .foregroundStyle(draft.startPage > 0 ? Theme.panel.accent : Theme.panel.disabledText)
                    .frame(width: 44, height: 60)
            }
            .buttonStyle(.plain)
            .disabled(draft.startPage == 0)
            .accessibilityLabel("Previous page")
            PageThumbnail(score: draft.score, page: draft.startPage, size: CGSize(width: 230, height: 300))
                .shadow(color: Theme.shadow.opacity(0.4), radius: 4)
            Button { setStart(draft.startPage + 1) } label: {
                Image(systemName: "chevron.right").font(.system(size: 26, weight: .medium))
                    .foregroundStyle(draft.startPage < draft.pageCount - 1 ? Theme.panel.accent : Theme.panel.disabledText)
                    .frame(width: 44, height: 60)
            }
            .buttonStyle(.plain)
            .disabled(draft.startPage >= draft.pageCount - 1)
            .accessibilityLabel("Next page")
        }
    }

    private func clamp(_ page: Int) -> Int { min(max(page, 0), draft.pageCount - 1) }

    private func setStart(_ page: Int) {
        let start = clamp(page)
        if let end = draft.endPage, end == draft.startPage || end < start { draft.endPage = start }
        draft.startPage = start
    }

    private func persist() {
        guard isValid, let scoreID = draft.score.id else { return }
        let collections = app.collections
        let value = draft
        let title = trimmedTitle
        Task {
            if var existing = value.existing {
                existing.title = title
                existing.startPage = value.startPage
                existing.endPage = value.endPage
                try? await collections.updateBookmark(existing)
            } else {
                try? await collections.addBookmark(scoreID: scoreID, title: title, startPage: value.startPage, endPage: value.endPage)
            }
        }
    }

    private func saveAndClose() {
        persist()
        shell.dismissPanel()
    }

    private func saveAndContinue() {
        persist()
        let next = clamp((draft.endPage ?? draft.startPage) + 1)
        draft.title = ""
        draft.startPage = next
        if draft.endPage != nil { draft.endPage = next }
        titleFocused = true
    }
}
