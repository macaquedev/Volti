import SwiftUI
import UniformTypeIdentifiers

/// Images transferred into Documents through File Sharing. The app's saved stamps
/// live in Application Support and are unaffected by removing an import source.
struct StampImageBrowser: View {
    let onAdd: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var files = [URL]()
    @State private var pending: URL?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List(files, id: \.self) { file in
                Button(file.lastPathComponent) {
                    do {
                        let data = try Data(contentsOf: file)
                        guard UIImage(data: data) != nil else { throw CocoaError(.fileReadCorruptFile) }
                        onAdd(data)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash", role: .destructive) { pending = file }
                }
            }
            .overlay {
                if files.isEmpty { ContentUnavailableView("No Images", systemImage: "photo.stack", description: Text("Add images to Volti using File Sharing.")) }
            }
            .navigationTitle("Browse Images")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                do {
                    let urls = try FileManager.default.contentsOfDirectory(at: .documentsDirectory,
                        includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
                    files = try urls.filter { url in
                        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return false }
                        let keys = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        return keys.isRegularFile == true && keys.isSymbolicLink != true
                    }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                } catch { failure = error.localizedDescription }
            }
            .confirmationDialog("Delete this image from Documents?", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { file in
                Button("Delete \(file.lastPathComponent)", role: .destructive) {
                    do {
                        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
                        files.removeAll { $0 == file }
                    } catch { failure = error.localizedDescription }
                }
            }
            .alert("Image Error", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            } message: { Text(failure ?? "") }
        }
    }
}
