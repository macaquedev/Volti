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
                    NavigationLink(value: ServicesRoute()) { Label("Services", systemImage: "cloud") }
                }
                Section("Library") {
                    Button("Rescan Documents folder") { Task { await app.rescan() } }
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                }
            }
            .navigationTitle("Settings")
            .servicesDestinations(app.dropbox)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
