import SwiftUI

@main
struct VoltiApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.library)
                .environment(app.settings)
                .environment(app.shell)
                .environment(app.tabs)
                .environment(app.usage)
                .environment(app.faceEngine)
                .environment(app.audio)
                #if VOLTI_REMOTE
                .task { RemoteControl.start(app: app) }
                #endif
        }
    }
}
