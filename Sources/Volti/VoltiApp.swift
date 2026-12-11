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
                    switch phase {
                    case .active:
                        Task { await app.rescan() }
                        app.dropbox.appDidBecomeActive()
                    default:
                        app.dropbox.appDidResignActive()
                    }
                }
                .onOpenURL { url in
                    Task { await app.open(externalURL: url) }
                }
        }
    }
}
