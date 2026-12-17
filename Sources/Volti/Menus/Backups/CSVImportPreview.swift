import SwiftUI

/// Keep the preview and the commit on one snapshot, even if another window edits the library.
private struct CSVReview: Sendable {
    let plan: MetadataCSV.Plan
    let originals: [Score]
    let activeID: Int64?
    let renamePDFs: Bool
    let hasFilenameChanges: Bool

    var hasChanges: Bool { !plan.edits.isEmpty || !plan.additions.isEmpty || !plan.removals.isEmpty }

    @concurrent static func load(_ file: DiskFile, from directory: DelimitedFileDirectory,
                                 entries: [Score], activeID: Int64?, renamePDFs: Bool) async throws -> Self {
        let data = try directory.read(file).data
        try Task.checkCancellation()
        let plan = try MetadataCSV.plan(data, to: entries)
        let byID = Dictionary(entries.compactMap { score in score.id.map { ($0, score) } },
                              uniquingKeysWith: { first, _ in first })
        let hasFilenameChanges = plan.edits.contains { edit in
            guard let id = edit.id, let original = byID[id] else { return false }
            return edit.requiresPDFRename(from: original)
        }
        return Self(plan: plan, originals: entries, activeID: activeID, renamePDFs: renamePDFs,
                    hasFilenameChanges: hasFilenameChanges)
    }

    var removalNotice: String {
        let items = plan.removals.map { item -> String in
            guard let start = item.bookmarkStart, let end = item.bookmarkEnd else { return item.title }
            return "\(item.documentFilename) · \(item.title) (\(start + 1)–\(end + 1))"
        }
        return "These bookmarks are missing from the file. Saving will permanently remove them.\n\n"
            + items.joined(separator: "\n")
    }

    func save(to store: ScoreStore, confirmed: Set<Int64>) async throws {
        if plan.isForScore {
            _ = try await store.saveCSV(plan.edits, originals: originals, activeID: activeID, renamePDFs: renamePDFs,
                                        matchedParentIDs: plan.matchedParentIDs, additions: plan.additions,
                                        removals: plan.removals, confirmedRemovalIDs: confirmed)
        } else {
            _ = try await store.saveCSV(plan.edits, originals: originals, activeID: activeID, renamePDFs: renamePDFs)
        }
    }
}

struct CSVImportPreview: View {
    let file: DiskFile

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var back
    @State private var review: CSVReview?
    @State private var confirming = false
    @State private var saving = false
    @State private var failure: String?
    @State private var isVisible = false

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: file.name, topInset: 10, horizontalInset: 10, height: 64) {
                GlassCircleButton(symbol: "chevron.left", label: "Back", identifier: "menu.backups.preview.back", size: 44) {
                    back()
                }
                .disabled(saving)
            } trailing: {
                if saving {
                    ProgressView().frame(width: 71, height: 44)
                } else if let review, review.hasChanges {
                    PillTextButton(title: "Save", isEnabled: canSave(review), isProminent: true) {
                        if review.plan.removals.isEmpty { save(review, confirmed: []) }
                        else { confirming = true }
                    }
                    .accessibilityIdentifier("menu.backups.preview.save")
                }
            }
            if let review {
                if review.hasChanges, let warning = review.plan.warning {
                    Text(warning).font(.footnote).padding(.horizontal, 10)
                }
                if review.renamePDFs && review.hasFilenameChanges {
                    Text("Saving will rename PDF files to match the new titles.").font(.footnote).padding(.horizontal, 10)
                }
                CSVPreviewDetails(plan: review.plan, originals: review.originals)
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .cardPage()
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .task {
            guard review == nil else { return }
            do {
                let result = try await CSVReview.load(file, from: directory, entries: library.visibleEntries,
                                                      activeID: library.membership.activeID,
                                                      renamePDFs: SettingsKeys.renamesEditedPDFs)
                if !Task.isCancelled { review = result }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .alert("Import", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK") { if review == nil { back() } }
        } message: { Text(failure ?? "") }
        .alert(removalTitle, isPresented: $confirming, presenting: review) { review in
            Button("Cancel", role: .cancel) {}
            Button("Remove and Save", role: .destructive) {
                save(review, confirmed: Set(review.plan.removals.compactMap(\.id)))
            }
        } message: { review in Text(review.removalNotice) }
    }

    private var removalTitle: String {
        let count = review?.plan.removals.count ?? 0
        return count == 1 ? "Remove this bookmark?" : "Remove \(count) bookmarks?"
    }

    private var directory: DelimitedFileDirectory { DelimitedFileDirectory(directory: app.store.documentsURL) }

    private func canSave(_ review: CSVReview) -> Bool {
        !saving && !app.restoringLibrary && !Restrictions.preventsMetadataEditing &&
            (review.plan.removals.isEmpty || !Restrictions.preventsDeleting)
    }

    private func save(_ review: CSVReview, confirmed: Set<Int64>) {
        guard canSave(review), isVisible else { return }
        if review.hasFilenameChanges && review.renamePDFs != SettingsKeys.renamesEditedPDFs {
            failure = "The PDF renaming setting changed. Open the file again to review the changes."
            return
        }
        saving = true
        let started = app.services.libraryAccess.startImport {
            defer { saving = false }
            do {
                guard library.membership.activeID == review.activeID else {
                    throw CocoaError(.fileReadUnknown, userInfo: [
                        NSLocalizedDescriptionKey: "The selected library changed. Open the file again to review it."
                    ])
                }
                try directory.validate(file)
                try await review.save(to: app.store, confirmed: confirmed)
                if isVisible { shell.dismissPanel() }
            } catch {
                if isVisible { failure = error.localizedDescription }
                else { app.errorMessage = error.localizedDescription }
            }
        }
        if started == nil {
            saving = false
            failure = "Wait for the library restore to finish before importing."
        }
    }
}
