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
        .accessibilityIdentifier("menu.tool.\(tool.rawValue)")
    }

    @ViewBuilder
    private var content: some View {
        switch tool {
        case .store:
            ToolInfo(symbol: tool.symbol, message: "The Store sells scores and books to add to your library.",
                     status: "Not available in Volti. Import PDFs from Services or Files.")
        case .scan: ScanTool()
        case .templates: TemplatesTool()
        case .piano: PianoTool()
        case .record: RecordTool()
        case .dashboard: DashboardTool()
        case .rearrange: RearrangeTool()
        case .links:
            ToolInfo(symbol: tool.symbol, message: "Links jump from one spot on a page to another, such as a repeat sign to its start.",
                     status: "Not available yet in Volti. Use bookmarks to jump between sections for now.")
        case .buttons:
            ToolInfo(symbol: tool.symbol, message: "Buttons are tappable spots that open another score, a bookmark or a web page.",
                     status: "Not available yet in Volti.")
        case .crop:
            ToolInfo(symbol: tool.symbol, message: "Crop trims the margins of every page so the music fills the screen.",
                     status: "Not available yet in Volti. Display Options can zoom to fit the page width meanwhile.")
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
            ToolInfo(symbol: tool.symbol, message: "Volti is free and open source.",
                     status: "Report problems or request features on the project's issue tracker. Settings ▸ Help covers the basics.")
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
