import SwiftUI

struct EmptyReaderView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.note")
                .font(.system(size: 54, weight: .light))
            Text(library.scores.isEmpty ? "No scores yet" : "No score open")
                .font(.title2.weight(.semibold))
            Text(library.scores.isEmpty
                 ? "Import PDFs from the Scores menu, or add them in the Files app."
                 : "Open the Scores menu and choose a score to start reading.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Scores Menu", systemImage: "music.note") { shell.present(.scores) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("empty.openScores")
                .padding(.top, 6)
        }
        .foregroundStyle(Theme.reader.text)
        .environment(\.colorScheme, .light)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
