import SwiftUI

private struct ToolSection: Identifiable {
    let title: String
    let tools: [Tool]
    var id: String { title }
}

private enum Tool: String, Identifiable {
    case annotate, links, buttons, rearrange, crop, share
    case store, services, scan, templates
    case piano, record, cue, devices, dashboard, sync, backup, support, settings

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .annotate: "pencil.tip.crop.circle"
        case .links: "link"
        case .buttons: "arrow.up.circle"
        case .rearrange: "square.grid.3x3"
        case .crop: "crop"
        case .share: "square.and.arrow.up"
        case .store: "bag"
        case .services: "cloud"
        case .scan: "camera.viewfinder"
        case .templates: "doc.badge.plus"
        case .piano: "pianokeys"
        case .record: "mic"
        case .cue: "circle.dashed"
        case .devices: "dot.radiowaves.forward"
        case .dashboard: "chart.bar"
        case .sync: "arrow.triangle.2.circlepath"
        case .backup: "clock.arrow.circlepath"
        case .support: "questionmark.diamond"
        case .settings: "switch.2"
        }
    }

    var detail: String {
        switch self {
        case .annotate: "Drawing, stamps and text arrive with the annotation phase."
        case .links: "Jump links between pages arrive with the editing phase."
        case .buttons: "On-page action buttons arrive with the editing phase."
        case .rearrange: "Page rearranging arrives with the editing phase."
        case .crop: "Cropping and de-skewing arrive with the editing phase."
        case .store: "Volti has no store; add scores through Files or Services."
        case .scan: "Scanning to PDF arrives with the editing phase."
        case .templates: "Blank staff-paper templates arrive with the editing phase."
        case .piano: "The on-screen piano arrives with the audio phase."
        case .record: "Recording arrives with the audio phase."
        case .cue: "Device-to-device cues arrive with the extras phase."
        case .devices: "Page turner, AirPods and MIDI setup arrive with the extras phase."
        case .dashboard: "Practice analytics and goals arrive with the extras phase."
        case .sync: "Sync is unavailable with a free Apple developer account."
        case .backup: "Backups and CSV metadata arrive with the extras phase."
        case .support: "Support and library statistics arrive later."
        case .share, .services, .settings: ""
        }
    }
}

private let toolSections = [
    ToolSection(title: "Edit This Score", tools: [.annotate, .links, .buttons, .rearrange, .crop, .share]),
    ToolSection(title: "Add Scores", tools: [.store, .services, .scan, .templates]),
    ToolSection(title: "More", tools: [.piano, .record, .cue, .devices, .dashboard, .sync, .backup, .support, .settings]),
]

struct ToolsMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        NavigationStack {
            List {
                ForEach(toolSections) { section in
                    Section(section.title) {
                        ForEach(section.tools) { tool in
                            row(tool).accessibilityIdentifier("menu.tools.\(tool.rawValue)")
                        }
                    }
                }
            }
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.large)
            .servicesDestinations(app.dropbox)
        }
    }

    @ViewBuilder
    private func row(_ tool: Tool) -> some View {
        switch tool {
        case .share:
            if let score = tabs.active?.score {
                ShareLink(item: app.store.fileURL(for: score)) { toolLabel(tool) }
            } else {
                toolLabel(tool).foregroundStyle(.tertiary)
            }
        case .services:
            NavigationLink(value: ServicesRoute()) { toolLabel(tool) }
        case .settings:
            NavigationLink { SettingsRoot() } label: { toolLabel(tool) }
        default:
            NavigationLink {
                FeaturePlaceholderView(title: tool.title, symbol: tool.symbol, message: tool.detail)
            } label: { toolLabel(tool) }
        }
    }

    private func toolLabel(_ tool: Tool) -> some View {
        Label { Text(tool.title) } icon: {
            Image(systemName: tool.symbol).foregroundStyle(Color.openScoreAccent)
        }
    }
}
