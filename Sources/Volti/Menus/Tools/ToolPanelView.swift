import SwiftUI

extension ToolPanel {
    /// Keep the sidebar, search results and panel header on one title and symbol.
    var menuTool: Tool {
        switch self {
        case .store: .store
        case .scan: .scan
        case .templates: .templates
        case .piano: .piano
        case .record: .record
        case .dashboard: .dashboard
        case .links: .links
        case .buttons: .buttons
        case .rearrange: .rearrange
        case .notes: .notes
        case .crop: .crop
        case .cue: .cue
        case .devices: .devices
        case .sync: .sync
        case .support: .support
        }
    }
}

struct ToolPanelView: View {
    let tool: ToolPanel
    @Environment(ShellModel.self) private var shell

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: tool.menuTool.title) {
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
            ToolInfo(symbol: tool.menuTool.symbol, message: "The Store sells scores and books to add to your library.",
                     status: "Not available in Volti. Import PDFs from Services or Files.")
        case .scan: EmptyView()
        case .templates: TemplatesTool()
        case .piano: PianoTool()
        case .record: RecordTool()
        case .dashboard: EmptyView()
        case .rearrange, .notes: EmptyView()
        case .links, .buttons: EmptyView()
        case .crop: EmptyView()
        case .cue:
            ToolInfo(symbol: tool.menuTool.symbol, message: "Cue lets one iPad turn pages or open scores on others nearby.",
                     status: "Not available in Volti.")
        case .devices:
            ToolInfo(symbol: tool.menuTool.symbol, message: "Devices lists the Bluetooth page turners and MIDI hardware connected to this iPad.",
                     status: "Keyboard-style page turners already work without setup; see Settings ▸ Page turners & shortcuts.")
        case .sync:
            ToolInfo(symbol: tool.menuTool.symbol, message: "Sync copies scores, metadata and annotations between your devices.",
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
        defer { try? FileManager.default.removeItem(at: url) }
        guard services.libraryAccess.beginImport() else { return nil }
        defer { services.libraryAccess.endImport() }
        do {
            guard let score = try await store.importFiles([url]).first else { throw CocoaError(.fileWriteUnknown) }
            open(score)
            return score
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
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
