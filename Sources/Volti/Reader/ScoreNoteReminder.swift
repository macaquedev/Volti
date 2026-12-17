import Foundation

/// A reminder is shown once per physical page during a visit to a score.
/// Turning Remind Me off re-arms the page, editing only the text does not.
struct ScoreNoteSession {
    struct Reminder: Equatable {
        let page: Int
        let text: String
        var buttonTap: UUID?
        var duration: Duration { .seconds(buttonTap == nil ? 5 : 8) }
    }

    private var shown: Set<Int> = []
    private(set) var visible: Reminder?

    mutating func dismiss() { visible = nil }

    /// Opening an Item on the same physical page continues that page's visit.
    /// Keep other visits and any visible messages local to their reader.
    mutating func continueVisit(to page: Int, from previous: Self) {
        if previous.shown.contains(page) { shown.insert(page) }
    }

    // Unlike automatic reminders, button notes can be replayed. A second tap
    // on the same text starts a fresh timeout and never marks the page seen.
    mutating func showButton(_ text: String, page: Int) {
        guard !text.isEmpty else { return }
        visible = Reminder(page: page, text: text, buttonTap: UUID())
    }

    mutating func visit(_ page: Int?, load: (Int) throws -> ScoreNote) rethrows {
        dismiss()
        guard let page, !shown.contains(page) else { return }
        apply(try load(page), page: page, present: true)
    }

    /// A sibling reader updates a visible reminder and re-arms a disabled
    /// page, but only the reader saving the note presents a new reminder.
    mutating func apply(_ note: ScoreNote, page: Int, present: Bool) {
        guard note.remind, !note.text.isEmpty else {
            shown.remove(page)
            if visible?.page == page, visible?.buttonTap == nil { dismiss() }
            return
        }
        if (visible?.page == page && visible?.buttonTap == nil) || (present && shown.insert(page).inserted) {
            visible = Reminder(page: page, text: note.text)
        }
    }
}

import SwiftUI

private extension Notification.Name {
    static let scoreNoteChanged = Notification.Name("Volti.scoreNoteChanged")
}

private struct ScoreNoteChange {
    let document: AnnotationDocument
    let page: Int
    let note: ScoreNote
    let origin: UUID
}

extension AppModel {
    func noteDidChange(_ note: ScoreNote, for document: AnnotationDocument, page: Int, origin: UUID) {
        let change = ScoreNoteChange(document: document, page: page, note: note, origin: origin)
        NotificationCenter.default.post(name: .scoreNoteChanged, object: change)
    }
}

struct ScoreNoteReminder: View {
    let reader: ReaderModel
    @Environment(AppModel.self) private var app
    @AppStorage(SettingsKeys.legacyNotes) private var enabled = false

    private var page: Int? {
        guard enabled, reader.renderer != nil, reader.documentHash == reader.score.sha256,
              !app.restoringLibrary else { return nil }
        return reader.physicalPage
    }

    var body: some View {
        ZStack {
            if let reminder = reader.noteSession.visible {
                Button { reader.noteSession.dismiss() } label: {
                    Text(reminder.text)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .frame(minHeight: 36)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("toast.scoreNote")
                .accessibilityHint("Dismiss reminder")
                .transition(.opacity)
                .task(id: reminder) {
                    do { try await Task.sleep(for: reminder.duration) } catch { return }
                    if reader.noteSession.visible == reminder { reader.noteSession.dismiss() }
                }
            }
        }
        .padding(.horizontal, 10)
        .animation(.easeOut(duration: 0.2), value: reader.noteSession.visible)
        .onChange(of: page, initial: true) { before, after in
            // Mounting a reader with automatic reminders off must not dismiss
            // a note explicitly selected from Search.
            if before != nil || after != nil { update() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .scoreNoteChanged)) { event in
            guard let change = event.object as? ScoreNoteChange,
                  change.document == reader.annotations?.document else { return }
            reader.noteSession.apply(change.note, page: change.page,
                                     present: change.origin == reader.id && page == change.page)
        }
    }

    private func update() {
        do {
            let score = reader.score
            try reader.noteSession.visit(page) { try app.store.loadNote(for: score, page: $0) }
        } catch {
            DebugLog.write("Could not load page reminder: \(error.localizedDescription)")
        }
    }
}

private extension ScoreNoteSession {
    // Explicit search hits do not consume a page's automatic reminder.
    mutating func showSearchResult(_ text: String, page: Int) {
        visible = Reminder(page: page, text: text)
    }
}

extension AppModel {
    func showSearchNoteIfNeeded(for score: Score, page: Int) {
        guard !ShortcutAction.notes.isAvailable, !restoringLibrary,
              let reader = tabs.active, reader.score.id == score.id,
              reader.documentHash == score.sha256, reader.physicalPage == page else { return }

        reader.noteSession.dismiss()
        Task { [weak self, weak reader] in
            guard let reader else { return }
            await reader.loaded()
            guard let self, self.tabs.active === reader, self.isActive, !self.restoringLibrary,
                  !ShortcutAction.notes.isAvailable, reader.renderer != nil,
                  reader.score.id == score.id, reader.score.sha256 == score.sha256,
                  reader.score.addedAt == score.addedAt, reader.physicalPage == page,
                  reader.noteSession.visible == nil,
                  self.library.visibleEntries.contains(where: { $0.id == score.id }),
                  let note = try? self.store.loadNote(for: score, page: page),
                  !note.text.isEmpty else { return }
            reader.noteSession.showSearchResult(note.text, page: page)
        }
    }
}
