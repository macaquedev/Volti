import SwiftUI
import UniformTypeIdentifiers

struct TitleMenu: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    var mode = Mode.button

    enum Mode { case button, overlay }

    var body: some View {
        switch mode {
        case .button: button
        case .overlay: overlay
        }
    }

    private var overlay: some View {
        GeometryReader { proxy in
            let anchor = shell.titleMenuAnchor
            let frame = proxy.frame(in: .global)
            let trailing = app.isSecondaryWindow ? frame.maxX - 10 : anchor.maxX + 2
            let top = anchor.minY - frame.minY
            let height = max(1, min(520, frame.height - top - 12))
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { setPresented(false) }
                ViewThatFits(in: .vertical) {
                    panel.fixedSize(horizontal: false, vertical: true)
                    ScrollView { panel }
                }
                .frame(width: 236)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 20, y: 6)
                .frame(maxHeight: height, alignment: .top)
                .offset(x: trailing - 236 - frame.minX, y: top)
            }
        }
        .transition(TitleMenuTransition(anchor: shell.titleMenuAnchor))
    }

    private func setPresented(_ presented: Bool) {
        let animation = presented ? Motion.titleMenuOpen : Motion.titleMenuClose
        withAnimation(reduceMotion ? nil : animation) { shell.showsScoreOptions = presented }
    }

    private var button: some View {
        Button { setPresented(true) } label: {
            Image(systemName: "chevron.down.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.chrome.text)
                .frame(width: 44, height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Score options")
        .accessibilityIdentifier("toolbar.scoreOptions")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shell.titleMenuAnchor = $0 }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: showInfo) { paletteIcon("info.circle") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Info")
                    .accessibilityIdentifier("menu.scoreOptions.info")
                let flagged = model.isCurrentPageFlagged
                paletteButton(flagged ? "Unflag" : "Flag", symbol: flagged ? "flag.slash" : "flag",
                              id: "menu.scoreOptions.flag") {
                    ReaderMenuTarget(app: app, reader: model).toggleFlag(ifCurrently: flagged)
                }
                paletteButton("Share", symbol: "square.and.arrow.up", id: "menu.scoreOptions.share") {
                    shell.showShare(.score(model.score))
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 44)
            TitleMenuDivider(topInset: 4)
            if !app.isSecondaryWindow {
                TitleMenuRow(title: "Show In Library", symbol: "doc.text.magnifyingglass", id: "menu.scoreOptions.showInLibrary") {
                    run { app.perform(.showInLibrary) }
                }
            }
            TitleMenuRow(title: "Copy", symbol: "doc.on.doc", id: "menu.scoreOptions.copy") { run(copyFile) }
            TitleMenuDivider()
            if app.isSecondaryWindow {
                ForEach(ReaderMenuTarget.editors) { tool in
                    TitleMenuRow(title: tool.title, symbol: tool.readerMenuSymbol, id: "menu.scoreOptions.\(tool.id)") {
                        run { runTool(tool, in: app) }
                    }
                }
                TitleMenuDivider()
            }
            if let recent = app.recentSetlist(for: model.score) {
                TitleMenuRow(title: "Add To “\(recent.title)”", symbol: "text.badge.checkmark", id: "menu.scoreOptions.addToRecent") {
                    run { app.addToSetlist([model.score], to: recent) }
                }
            }
            TitleMenuRow(title: "Add To Setlist…", symbol: "text.badge.plus", id: "menu.scoreOptions.addToSetlist") {
                run { app.addToSetlist([model.score]) }
            }
            TitleMenuDivider()
            if !app.isSecondaryWindow {
                if let title = tabs.undoTabTitle {
                    TitleMenuRow(title: title, symbol: "arrow.uturn.backward", id: "menu.scoreOptions.undoTab") {
                        run { tabs.undoTab() }
                    }
                }
                if let title = tabs.redoTabTitle {
                    TitleMenuRow(title: title, symbol: "arrow.uturn.forward", id: "menu.scoreOptions.redoTab") {
                        run { tabs.redoTab() }
                    }
                }
                if tabs.undoTabTitle != nil || tabs.redoTabTitle != nil { TitleMenuDivider() }
                TitleMenuRow(title: "New Tab", symbol: ReaderMenuTarget.tabSymbol, id: "menu.scoreOptions.newTab") { run(openInNewTab) }
            }
            if supportsMultipleWindows {
                TitleMenuRow(title: "New Window", symbol: ReaderMenuTarget.windowSymbol, id: "menu.scoreOptions.newWindow") {
                    run { ReaderMenuTarget.openWindow(app, model) }
                }
            }
            if app.isSecondaryWindow {
                TitleMenuRow(title: "Close Window", symbol: "xmark", id: "menu.scoreOptions.closeWindow") {
                    run { app.closeWindow() }
                }
            }
            TitleMenuDivider()
            deleteMenu
        }
        .padding(.top, 4)
        .padding(.bottom, 7)
        .frame(width: 236)
    }

    static let recentSetlistKey = "titleMenu.recentSetlistID"

    private var deleteMenu: some View {
        Menu {
            Button("Delete", systemImage: "trash", role: .destructive) {
                let score = model.score
                run { Task { await app.delete(score) } }
            }
            .accessibilityIdentifier("menu.scoreOptions.deleteScore")
            Button("Cancel", systemImage: "trash.slash") {}
                .accessibilityIdentifier("menu.scoreOptions.cancelDelete")
        } label: {
            TitleMenuRowLabel(title: "Delete…", symbol: "trash", tint: Theme.status.destructive, showsChevron: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.scoreOptions.delete")
    }

    private func paletteButton(_ label: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button { run(action) } label: { paletteIcon(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func paletteIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15))
            .foregroundStyle(Theme.chrome.text)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func run(_ action: @escaping () -> Void) {
        guard tabs.active === model, shell.showsScoreOptions, !app.restoringLibrary else { return }
        setPresented(false)
        action()
    }

    private func showInfo() {
        let target = ReaderMenuTarget(app: app, reader: model)
        withAnimation(reduceMotion ? nil : Motion.titleMenuClose, completionCriteria: .removed) {
            shell.showsScoreOptions = false
        } completion: {
            target.perform(.metadata)
        }
    }

    private func copyFile() {
        ScoreClipboard.copy([model.score], in: app)
    }

    private func openInNewTab() {
        tabs.open(model.score, queue: model.queue, inNewTab: true, startPage: model.relativePage)
    }
}

extension Tool {
    var readerMenuSymbol: String { self == .rearrange ? "rectangle.grid.3x2" : symbol }
}

/// The title overlay and UIKit edit menu may both outlive their originating reader.
@MainActor
struct ReaderMenuTarget {
    private weak var app: AppModel?
    private weak var reader: ReaderModel?
    private let generation: UInt64
    private let menu: ToolbarMenu?

    init(app: AppModel, reader: ReaderModel) {
        self.app = app
        self.reader = reader
        generation = app.navigationGeneration
        menu = app.shell.menu
    }

    static let editors: [Tool] = [.annotate, .links, .buttons, .rearrange, .crop]
    static let tabSymbol = "rectangle.stack.badge.plus"
    static let windowSymbol = "rectangle.badge.plus"

    static func openWindow(_ app: AppModel, _ reader: ReaderModel) {
        app.openWindow(reader.queue.current, playback: reader.queue, startPage: reader.relativePage)
    }

    func perform(_ action: ShortcutAction, fromGesture: Bool = false) {
        withActiveReader { app, _ in app.perform(action, fromGesture: fromGesture) }
    }

    func toggleFlag(ifCurrently flagged: Bool) {
        withActiveReader { _, reader in
            reader.toggleFlag(ifCurrently: flagged) { saved in
                withActiveReader { _, active in active.pageNotice = .init(content: .flag(saved)) }
            }
        }
    }

    func withActiveReader(_ body: @MainActor (AppModel, ReaderModel) -> Void) {
        guard let app, let reader, app.isActive, !app.restoringLibrary,
              app.navigationGeneration == generation, app.tabs.active === reader,
              reader.annotations?.isEditing != true else { return }
        let shell = app.shell
        guard shell.menu == menu, !shell.showsScoreOptions, !shell.showsDisplayOptions,
              !shell.panels.isPresented, shell.sheet == nil, !shell.showingImporter,
              shell.readerRequest == nil else { return }
        body(app, reader)
    }
}

private struct TitleMenuRow: View {
    let title: String
    let symbol: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { TitleMenuRowLabel(title: title, symbol: symbol) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }
}

private struct TitleMenuRowLabel: View {
    let title: String
    let symbol: String
    var tint: Color = Theme.chrome.text
    var showsChevron = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .frame(width: 22, height: 18)
                .padding(.trailing, 11)
            Text(title)
                .font(.system(size: 15))
                .allowsTightening(true)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(height: 18)
                    .foregroundStyle(Theme.chrome.text)
            }
        }
        .foregroundStyle(tint)
        .padding(.leading, 22)
        .padding(.trailing, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 38)
        .contentShape(Rectangle())
    }
}

private struct TitleMenuDivider: View {
    var topInset: CGFloat = 8

    var body: some View {
        Rectangle()
            .fill(Theme.chrome.divider)
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.horizontal, 20)
            .padding(.top, topInset)
            .padding(.bottom, 8.5)
    }
}

private extension Motion {
    static let titleMenuOpen = Animation.spring(response: 0.37, dampingFraction: 0.75)
    static let titleMenuClose = Animation.easeOut(duration: 0.17)
}

// The overlay fills the reader, so convert the chevron's global centre to
// a pivot in the overlay's coordinates, including any safe-area offset.
private struct TitleMenuTransition: Transition {
    let anchor: CGRect

    func body(content: Content, phase: TransitionPhase) -> some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let pivot = UnitPoint(x: (anchor.midX - frame.minX) / max(1, frame.width),
                                  y: (anchor.midY - frame.minY) / max(1, frame.height))
            content.scaleEffect(phase.isIdentity ? 1 : 0.01, anchor: pivot)
        }
    }
}
