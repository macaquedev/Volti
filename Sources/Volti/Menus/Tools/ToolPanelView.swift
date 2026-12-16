import SwiftUI

extension ToolPanel {
    var title: String {
        switch self {
        case .store: "Store"
        case .scan: "Scan"
        case .templates: "Templates"
        case .piano: "Piano"
        case .record: "Record"
        case .dashboard: "Dashboard"
        case .links: "Links"
        case .buttons: "Buttons"
        case .rearrange: "Rearrange"
        case .crop: "Crop"
        case .cue: "Cue"
        case .devices: "Devices"
        case .sync: "Sync"
        case .support: "Support"
        }
    }

    var symbol: String {
        switch self {
        case .store: "briefcase"
        case .scan: "camera"
        case .templates: "doc.badge.plus"
        case .piano: "pianokeys"
        case .record: "mic"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .links: "link"
        case .buttons: "arrow.up.circle"
        case .rearrange: "square.grid.3x3"
        case .crop: "crop"
        case .cue: "circle.dashed"
        case .devices: "dot.radiowaves.forward"
        case .sync: "arrow.triangle.2.circlepath"
        case .support: "questionmark.diamond"
        }
    }
}

struct ToolPanelView: View {
    let tool: ToolPanel
    @Environment(ShellModel.self) private var shell

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: tool.title) {
                EmptyView()
            } trailing: {
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                    .accessibilityIdentifier("menu.tool.close")
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .cardPage()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu.tool.\(tool.rawValue)")
    }

    @ViewBuilder
    private var content: some View {
        switch tool {
        case .store:
            ToolInfo(symbol: tool.symbol, message: "The Store sells scores and books to add to your library.",
                     status: "Not available in Volti. Import PDFs from Services or Files.")
        case .scan: EmptyView()
        case .templates: TemplatesTool()
        case .piano: PianoTool()
        case .record: RecordTool()
        case .dashboard: EmptyView()
        case .rearrange: EmptyView()
        case .links, .buttons: EmptyView()
        case .crop: EmptyView()
        case .cue:
            ToolInfo(symbol: tool.symbol, message: "Cue lets one iPad turn pages or open scores on others nearby.",
                     status: "Not available in Volti.")
        case .devices:
            ToolInfo(symbol: tool.symbol, message: "Devices lists the Bluetooth page turners and MIDI hardware connected to this iPad.",
                     status: "Keyboard-style page turners already work without setup; see Settings ▸ Page turners & shortcuts.")
        case .sync:
            ToolInfo(symbol: tool.symbol, message: "Sync copies scores, metadata and annotations between your devices.",
                     status: "Volti keeps scores in step with Dropbox instead: Tools ▸ Services ▸ account settings ▸ Automatic Sync.")
        case .support:
            SupportSummary()
        }
    }
}

struct ToolInfo: View {
    let symbol: String
    let message: String
    let status: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(Theme.panel.accent)
                .padding(.top, 60)
            Text(message)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
                .multilineTextAlignment(.center)
            Text(status)
                .font(.system(size: 15))
                .foregroundStyle(Theme.panel.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 60)
    }
}

extension AppModel {
    /// Imports a generated PDF, opens it and returns the new score.
    @discardableResult
    func importGenerated(_ url: URL) async -> Score? {
        let imported = await importFiles([url])
        try? FileManager.default.removeItem(at: url)
        if let score = imported.first { open(score) }
        return imported.first
    }
}

private struct SupportSummary: View {
    @Environment(LibraryModel.self) private var library

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "Development"
        let build = info?["CFBundleVersion"] as? String ?? "local"
        return "Volti \(version) (\(build))"
    }

    var body: some View {
        let pages = library.scores.reduce(0) { $0 + $1.pageCount }
        let lists = library.setlists.filter { !$0.isFolder }.count
        VStack(spacing: 16) {
            Text(version).font(.headline)
            LabeledContent("Scores", value: String(library.scores.count))
            LabeledContent("Pages", value: String(pages))
            LabeledContent("Bookmarks", value: String(library.bookmarks.count))
            LabeledContent("Setlists", value: String(lists))
            Divider()
            ShareLink(item: "\(version)\n\(library.scores.count) scores, \(pages) pages, \(library.bookmarks.count) bookmarks, \(lists) setlists") {
                Label("Share Support Details", systemImage: "square.and.arrow.up")
            }.foregroundStyle(Theme.panel.accent)
        }
        .padding(28).foregroundStyle(Theme.panel.primaryText)
    }
}
