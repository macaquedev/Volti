import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Page turning") {
                    NavigationLink("Face gestures") { FaceGestureSettingsView() }
                }
                Section("Add scores") {
                    NavigationLink { ServicesView(service: app.dropbox) } label: { Label("Services", systemImage: "cloud") }
                }
                Section("Library") {
                    Button("Rescan Documents folder") { Task { await app.rescan() } }
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
