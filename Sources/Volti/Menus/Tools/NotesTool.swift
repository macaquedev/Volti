import SwiftUI

struct NotesTool: View {
    /// Pin the save to the physical page and version we actually loaded.
    private struct Page {
        let origin: UUID
        let score: Score
        let number: Int
        let original: ScoreNote
    }

    @Environment(AppModel.self) private var app
    @AppStorage("notes.remind") private var lastReminder = false
    @State private var page: Page?
    @State private var draft = ScoreNote()
    @State private var failure: String?
    @FocusState private var focused: Bool

    var body: some View {
        CenteredCard(width: 580, height: 660, respectsKeyboard: true) {
            VStack(spacing: 0) {
                HStack(spacing: 20) {
                    Text("Remind Me:")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.panel.accent)
                    Toggle("Remind Me", isOn: $draft.remind)
                        .labelsHidden()
                        .accessibilityIdentifier("menu.notes.remind")
                }
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .overlay(alignment: .trailing) {
                    CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22, fill: Theme.panel.headerControl, action: close)
                        .accessibilityIdentifier("menu.notes.close")
                        .padding(.trailing, 10)
                }
                TextEditor(text: $draft.text)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.panel.primaryText)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 10)
                    .focused($focused)
                    .accessibilityLabel(Tool.notes.title)
                    .accessibilityIdentifier("menu.notes.text")
            }
            .tint(Theme.panel.accent)
        }
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { focused = false }
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        .onAppear(perform: load)
        .alert(Tool.notes.title, isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            if page == nil {
                Button("Retry") { Task { load() } }
                Button("Close", role: .cancel, action: app.shell.dismissPanel)
            } else {
                Button("Retry") { Task { close() } }
                Button("Discard Changes", role: .destructive, action: app.shell.dismissPanel)
                Button("Keep Editing", role: .cancel) {}
            }
        } message: {
            Text(failure ?? "")
        }
    }

    private func load() {
        guard page == nil else { return }
        guard let reader = app.tabs.active, reader.score.sha256 == reader.documentHash else {
            failure = "Reopen the score to see its notes."
            return
        }
        let score = reader.score, number = reader.physicalPage
        do {
            let original = try app.store.loadNote(for: score, page: number)
            page = Page(origin: reader.id, score: score, number: number, original: original)
            draft = original
            if original.text.isEmpty {
                draft.remind = lastReminder
                focused = true
            }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func close() {
        focused = false
        guard let page else { return }
        let updated = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? ScoreNote() : draft
        do {
            let document = updated == page.original ? nil :
                try app.store.saveNote(updated, for: page.score, page: page.number, replacing: page.original)
            lastReminder = draft.remind
            app.shell.dismissPanel()
            if let document {
                app.noteDidChange(updated, for: document, page: page.number, origin: page.origin)
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}
