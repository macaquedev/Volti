import SafariServices
import SwiftUI

/// Only public guide topics go to Safari. A reader's current document
/// and selection stay in Volti when opening and closing help.
struct GuidePage: UIViewControllerRepresentable {
    let tool: Tool

    private var section: String {
        switch tool {
        case .annotate: "annotation"
        case .links, .buttons: "links-buttons"
        case .backup: "backups"
        case .devices: "page-turners"
        case .pitch, .tuner: "metronome"
        case .settings, .rearrange, .crop, .store, .services, .scan, .cue, .dashboard, .sync: tool.rawValue
        case .support, .perform, .piano, .notes, .record, .templates, .share: "tools"
        }
    }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let guide = URL(string: "https://forscore.co/documentation/")!
        let browser = SFSafariViewController(url: guide.appending(path: section, directoryHint: .isDirectory))
        browser.dismissButtonStyle = .close
        return browser
    }

    func updateUIViewController(_ browser: SFSafariViewController, context: Context) {}
}
