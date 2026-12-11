import SwiftUI

@main
struct VoltiApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(app)
                .environment(app.faceEngine)
                .task { await app.rescan() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await app.rescan() } }
                }
                .onOpenURL { url in
                    Task { await app.open(externalURL: url) }
                }
        }
    }
}
