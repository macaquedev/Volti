import SwiftUI
import UniformTypeIdentifiers

extension View {
    func scoreFileImporter(isPresented: Binding<Bool>, app: AppModel) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [
            .pdf, .plainText, .rtf, UTType(importedAs: "org.openxmlformats.wordprocessingml.document"),
            UTType(importedAs: "com.forScore.4sc"), UTType(importedAs: "com.forScore.4ss")
        ], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): app.scoreImport.receive(urls, in: app)
            case .failure(let error):
                DebugLog.write("import picker \((error as NSError).domain) \((error as NSError).code)")
                app.errorMessage = error.localizedDescription
            }
        }
    }
}

struct ImportPrompts: View {
    let session: ScoreImport
    @State private var showingProgress = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .tint(.primary)
            .task(id: session.progress != nil) {
                guard session.progress != nil else { showingProgress = false; return }
                // Avoid briefly blocking a small import or obscuring the picker as it closes.
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                if session.progress != nil { showingProgress = true }
            }
            .alert("Loading…", isPresented: $showingProgress) {
                Button("Cancel", role: .cancel) { session.cancel() }
            } message: { Text(session.progress ?? "") }
            .alert(session.question?.title ?? "", isPresented: Binding(
                get: { session.question != nil }, set: { _ in }
            ), presenting: session.question) { question in
                switch question {
                case .list:
                    Button("Duplicate") { session.respond(.duplicate) }
                    Button("Overwrite", role: .destructive) { session.respond(.overwrite) }
                    // Without a cancel role SwiftUI adds a fourth, unhandled
                    // Cancel button beside the destructive Overwrite action.
                    Button("Skip", role: .cancel) { session.respond(.skip) }
                case .scores:
                    Button("My Version") { session.respond(.existing) }
                    Button("Setlist Version") { session.respond(.included) }
                    Button("Duplicate Score") { session.respond(.duplicate) }
                    Button("Cancel", role: .cancel) { session.respond(.cancel) }
                case .complete:
                    Button("OK") { session.respond(.ok) }
                }
            } message: { question in Text(question.message) }
    }
}
