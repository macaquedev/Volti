import SwiftUI

@main
struct VoltiApp: App {
    private let services = AppServices()

    var body: some Scene {
        WindowGroup(for: ReaderWindowRequest.self) { request in
            ReaderWindow(services: services, request: request.wrappedValue)
        }
    }
}

private struct ReaderWindow: View {
    @State private var app: AppModel
    @Environment(\.openWindow) private var openWindow

    init(services: AppServices, request: ReaderWindowRequest?) {
        _app = State(initialValue: AppModel(services: services, request: request))
    }

    var body: some View {
        RootView()
            .environment(app)
            .environment(app.library)
            .environment(app.settings)
            .environment(app.shell)
            .environment(app.tabs)
            .environment(app.usage)
            .environment(app.faceEngine)
            .environment(app.audio)
            .background(WindowProbe(app: app))
            .onAppear { app.windowAction = openWindow }
            .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { note in
                guard let window = note.object as? UIWindow, window === app.window, app.isActive else { return }
                app.services.update(app, active: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)) { note in
                guard let scene = note.object as? UIWindowScene, scene === app.window?.windowScene else { return }
                app.disconnect()
            }
    }
}

/// Resolve the owning scene directly. connectedScenes has no focus ordering.
private struct WindowProbe: UIViewRepresentable {
    let app: AppModel

    final class Probe: UIView {
        weak var app: AppModel?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { app?.window = window }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.app = app
        return probe
    }

    func updateUIView(_ view: Probe, context: Context) {}
}
