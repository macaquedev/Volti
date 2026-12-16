import SwiftUI

private enum Tool: String, Identifiable {
    case annotate, links, buttons, rearrange, crop, share
    case store, services, scan, templates
    case piano, record, cue, devices, dashboard, sync, backup, support, settings

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .annotate: "scribble"
        case .links: "link"
        case .buttons: "arrow.up.circle"
        case .rearrange: "square.grid.3x3"
        case .crop: "crop"
        case .share: "square.and.arrow.up"
        case .store: "briefcase"
        case .services: "cloud"
        case .scan: "camera"
        case .templates: "doc.badge.plus"
        case .piano: "pianokeys"
        case .record: "mic"
        case .cue: "circle.dashed"
        case .devices: "dot.radiowaves.forward"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .sync: "arrow.triangle.2.circlepath"
        case .backup: "clock"
        case .support: "questionmark.diamond"
        case .settings: "switch.2"
        }
    }

    var needsScore: Bool {
        switch self {
        case .annotate, .links, .buttons, .rearrange, .crop, .share: true
        default: false
        }
    }
}

private struct ToolSection: Identifiable {
    let title: String
    let tools: [Tool]
    var id: String { title }
}

private let toolSections = [
    ToolSection(title: "Edit This Score", tools: [.annotate, .links, .buttons, .rearrange, .crop, .share]),
    ToolSection(title: "Add Scores", tools: [.store, .services, .scan, .templates]),
    ToolSection(title: "More", tools: [.piano, .record, .cue, .devices, .dashboard, .sync, .backup, .support, .settings]),
]

struct ToolsMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SidebarTitle(title: "Tools")
                    .padding(.top, 58)
                    .padding(.bottom, 9)
                ForEach(toolSections) { section in
                    PanelSectionHeader(title: section.title, size: 17)
                        .padding(.leading, 12)
                        .padding(.top, 10)
                        .padding(.bottom, section.id == toolSections.first?.id ? 12 : 8)
                    ForEach(section.tools) { tool in
                        row(tool).accessibilityIdentifier("menu.tools.\(tool.rawValue)")
                    }
                    .padding(.bottom, 0)
                    Color.clear.frame(height: 12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func row(_ tool: Tool) -> some View {
        let isAvailable = !tool.needsScore || tabs.active != nil
        Button { run(tool, in: shell, score: tabs.active?.score) } label: { label(tool, isAvailable: isAvailable) }
            .buttonStyle(.plain)
            .disabled(!isAvailable)
    }

    private func label(_ tool: Tool, isAvailable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: tool.symbol)
                .font(.system(size: 24))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 32)
            Text(tool.title)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .frame(height: 44)
        .contentShape(Rectangle())
        .opacity(isAvailable ? 1 : 0.4)
    }
}

@MainActor private func run(_ tool: Tool, in shell: ShellModel, score: Score?) {
    RecentTools.record(tool)
    switch tool {
    case .annotate: shell.request(.annotate)
    case .services: shell.present(.services)
    case .backup: shell.present(.backups)
    case .settings: shell.present(.settings(.root))
    case .share: if let score { shell.present(.share(score)) }
    case .links: shell.present(.tool(.links))
    case .buttons: shell.present(.tool(.buttons))
    case .rearrange: shell.present(.tool(.rearrange))
    case .crop: shell.present(.tool(.crop))
    case .store: shell.present(.tool(.store))
    case .scan: shell.present(.tool(.scan))
    case .templates: shell.present(.tool(.templates))
    case .piano: shell.present(.tool(.piano))
    case .record: shell.present(.tool(.record))
    case .cue: shell.present(.tool(.cue))
    case .devices: shell.present(.tool(.devices))
    case .dashboard: shell.present(.tool(.dashboard))
    case .sync: shell.present(.tool(.sync))
    case .support: shell.present(.tool(.support))
    }
}

private enum RecentTools {
    static let key = "tools.recent"
    static let limit = 5

    static func record(_ tool: Tool) {
        let kept = load().filter { $0 != tool }
        UserDefaults.standard.set(([tool] + kept).prefix(limit).map(\.rawValue).joined(separator: ","), forKey: key)
    }

    static func load() -> [Tool] {
        parse(UserDefaults.standard.string(forKey: key) ?? "")
    }

    static func parse(_ stored: String) -> [Tool] {
        stored.split(separator: ",").compactMap { Tool(rawValue: String($0)) }
    }
}

/// forScore's touch-and-hold menu on the Tools button: the tools used most recently.
struct ToolShortcuts: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @AppStorage(RecentTools.key) private var stored = ""

    var body: some View {
        Section("Recent") {
            ForEach(RecentTools.parse(stored).filter { !$0.needsScore || tabs.active != nil }) { tool in
                Button(tool.title, systemImage: tool.symbol) { run(tool, in: shell, score: tabs.active?.score) }
            }
        }
    }
}
