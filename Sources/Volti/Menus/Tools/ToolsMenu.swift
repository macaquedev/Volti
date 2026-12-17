import SwiftUI

enum Tool: String, Identifiable {
    case annotate, links, buttons, rearrange, notes, crop, share
    case store, services, scan, templates
    case piano, record, cue, devices, dashboard, sync, backup, support, settings
    case perform, pitch, tuner

    /// The two configurable title bar buttons share a shorter, ordered list.
    static let toolbarChoices: [Tool] = [
        .annotate, .links, .buttons, .rearrange, .crop, .share, .store, .services, .scan,
        .templates, .sync, .piano, .record, .perform, .cue, .devices, .dashboard
    ]

    /// Search has its own order for prefix ties. Other matches are alphabetical.
    /// Exclude informational placeholders and Dashboard (Tools only).
    static func search(_ query: String, hasScore: Bool) -> [Tool] {
        let candidates: [Tool] = [
            .annotate, .backup, .buttons, .crop, .links, .notes, .perform, .piano, .pitch, .rearrange, .record,
            .support, .share, .scan, .settings, .services, .templates, .tuner
        ]
        var prefix: [Tool] = [], other: [Tool] = []
        for tool in candidates where tool.isVisible && (hasScore || !tool.needsScore) {
            let title = tool.title
            guard let range = title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            if range.lowerBound == title.startIndex { prefix.append(tool) } else { other.append(tool) }
        }
        return prefix + other.sorted { $0.title < $1.title }
    }

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var isVisible: Bool { self != .notes || ShortcutAction.notes.isAvailable }

    var symbol: String {
        switch self {
        case .annotate: "scribble.variable"
        case .links: ShortcutAction.links.symbol
        case .buttons: ShortcutAction.buttons.symbol
        case .rearrange: ShortcutAction.rearrange.symbol
        case .notes: ShortcutAction.notes.symbol
        case .crop: ShortcutAction.crop.symbol
        case .share: ShortcutAction.share.symbol
        case .store: "bag"
        case .services: "cloud"
        case .scan: "camera"
        case .templates: "doc.badge.plus"
        case .piano: "pianokeys"
        case .record: ShortcutAction.record.symbol
        case .cue: ShortcutAction.cue.symbol
        case .devices: "dot.radiowaves.forward"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .sync: "arrow.triangle.2.circlepath"
        case .backup: "clock"
        case .support: "questionmark.diamond"
        case .settings: "switch.2"
        case .perform: ShortcutAction.perform.symbol
        case .pitch: ShortcutAction.pitch.symbol
        case .tuner: ShortcutAction.tuner.symbol
        }
    }

    var needsScore: Bool {
        switch self {
        case .annotate, .links, .buttons, .rearrange, .notes, .crop, .share, .perform: true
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
    ToolSection(title: "Edit This Score", tools: [.annotate, .links, .buttons, .rearrange, .notes, .crop, .share]),
    ToolSection(title: "Add Scores", tools: [.store, .services, .scan, .templates]),
    ToolSection(title: "More", tools: [.piano, .record, .cue, .devices, .dashboard, .sync, .backup, .support, .settings]),
]

struct ToolsMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    var floating = false
    @State private var guide: Tool?
    @AppStorage(PinnedTools.key) private var pinned = ""

    private static let rowHeight: CGFloat = 44
    private static let sectionGap: CGFloat = 10
    static var floatingHeight: CGFloat {
        let rows = toolSections.reduce(0) { $0 + $1.tools.filter(\.isVisible).count }
        return CGFloat(rows + toolSections.count) * rowHeight + CGFloat(toolSections.count) * sectionGap
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !floating {
                    SidebarTitle(title: "Tools")
                        .padding(.top, 58)
                        .padding(.bottom, 9)
                }
                ForEach(toolSections) { section in
                    let first = section.id == toolSections.first?.id
                    let header = PanelSectionHeader(title: section.title, size: 17).padding(.leading, 12)
                    if floating {
                        header.frame(height: Self.rowHeight).padding(.top, first ? 0 : Self.sectionGap)
                    } else {
                        header.padding(.top, 10).padding(.bottom, 11.5)
                    }
                    ForEach(section.tools.filter(\.isVisible)) { tool in
                        row(tool).accessibilityIdentifier("menu.tools.\(tool.rawValue)")
                    }
                    .padding(.bottom, 0)
                    if !floating { Color.clear.frame(height: 12) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, floating ? Self.sectionGap : 30)
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(item: $guide) { GuidePage(tool: $0) }
    }

    @ViewBuilder
    private func row(_ tool: Tool) -> some View {
        let isAvailable = !tool.needsScore || tabs.active != nil
        Button { runTool(tool, in: app) } label: { label(tool, isAvailable: isAvailable) }
            .buttonStyle(.plain)
            .disabled(!isAvailable)
            .contextMenu {
                let isPinned = PinnedTools.parse(pinned).contains(tool)
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                    pinned = PinnedTools.setting(tool, pinned: !isPinned, in: pinned)
                }
                Button("Learn More", systemImage: "questionmark.circle") { guide = tool }
            }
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
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .opacity(isAvailable ? 1 : 0.4)
    }
}

@MainActor func runTool(_ tool: Tool, in app: AppModel) {
    let shell = app.shell
    let score = app.tabs.active?.score
    guard !app.restoringLibrary, !tool.needsScore || score != nil else { return }
    switch tool {
    case .perform:
        shell.dismissMenu()
        app.perform(.perform)
        return
    case .pitch:
        app.perform(.pitch)
        return
    case .tuner:
        app.perform(.tuner)
        return
    case .annotate: shell.request(.annotate)
    case .services: shell.present(.services)
    case .backup: shell.present(.backups)
    case .settings: shell.present(.settings(.root))
    case .share: if let score { shell.showShare(.score(score)) }
    case .links: shell.present(.tool(.links))
    case .buttons: shell.present(.tool(.buttons))
    case .rearrange: shell.present(.tool(.rearrange))
    case .notes: app.perform(.notes)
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
    RecentTools.record(tool)
}

enum PinnedTools {
    static let key = "setting.pinnedTools"

    static func parse(_ stored: String) -> [Tool] {
        unique(RecentTools.parse(stored))
    }

    static func encode(_ tools: [Tool]) -> String {
        unique(tools).map(\.rawValue).joined(separator: ",")
    }

    static func setting(_ tool: Tool, pinned: Bool, in stored: String) -> String {
        var tools = parse(stored)
        if pinned { tools.append(tool) }
        else { tools.removeAll { $0 == tool } }
        return encode(tools)
    }

    private static func unique(_ tools: [Tool]) -> [Tool] {
        var seen = Set<Tool>()
        return tools.filter { seen.insert($0).inserted }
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

    static func parse(_ stored: String, excluding pinned: [Tool] = []) -> [Tool] {
        stored.split(separator: ",").compactMap { Tool(rawValue: String($0)) }.filter { !pinned.contains($0) }
    }
}

/// Pinned entries keep their order. They remain in history for later unpinning.
struct ToolShortcuts: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @AppStorage(RecentTools.key) private var stored = ""
    @AppStorage(PinnedTools.key) private var pinned = ""

    var body: some View {
        let tools = PinnedTools.parse(pinned)
        shortcuts("Pinned Tools", tools)
        shortcuts("Recent", RecentTools.parse(stored, excluding: tools))
    }

    @ViewBuilder private func shortcuts(_ title: String, _ tools: [Tool]) -> some View {
        let available = tools.filter { $0.isVisible && (!$0.needsScore || tabs.active != nil) }
        if !available.isEmpty {
            Section(title) {
                ForEach(available) { tool in
                    Button(tool.title, systemImage: tool.symbol) { runTool(tool, in: app) }
                }
            }
        }
    }
}
