import SwiftUI

extension AppModel {
    var recentSetlist: Setlist? {
        let id = Int64(UserDefaults.standard.integer(forKey: TitleMenu.recentSetlistKey))
        return library.setlists.first { $0.id == id && !$0.isFolder }
    }

    /// The reader shortcuts omit an already-filed entry. The chooser still permits repeats.
    func recentSetlist(for score: Score) -> Setlist? {
        guard let scoreID = score.id, let list = recentSetlist,
              !library.unsortedItems(in: list.id).contains(where: { $0.scoreID == scoreID }) else { return nil }
        return list
    }

    func addToSetlist(_ scores: [Score], to recent: Setlist? = nil) {
        let ids = scores.compactMap(\.id)
        guard !ids.isEmpty, ids.count == scores.count else { return }
        if let recent, recent.id != nil {
            let target = library.membership.destination(for: recent)
            Task { await appendToSetlist(ids, to: target) }
        } else {
            shell.present(.addToSetlist(scoreIDs: ids), keepingMenu: true)
        }
    }

    @discardableResult
    fileprivate func appendToSetlist(_ ids: [Int64], to target: SetlistDestination) async -> Bool {
        guard let id = target.list.id else { return false }
        do {
            try await collections.append(scoreIDs: ids, to: target)
            UserDefaults.standard.set(Int(id), forKey: TitleMenu.recentSetlistKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

/// The chooser owns its navigation so adding scores never opens a setlist in the sidebar.
struct AddToSetlistCard: View {
    let scoreIDs: [Int64]
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var path: [SetlistRoute] = []
    @State private var creating: SetlistCreation?
    @State private var appending = false

    var body: some View {
        NavigationStack(path: $path) {
            page(parentID: nil, title: "Setlists")
                .navigationDestination(for: SetlistRoute.self) { route in
                    if let folder = library.setlists.first(where: { $0.id == route.id && $0.isFolder }) {
                        page(parentID: route.id, title: folder.title)
                    }
                }
        }
        .disabled(appending)
        .background {
            SetlistCreationPrompt(request: $creating, parentID: path.last?.id)
        }
    }

    private func page(parentID: Int64?, title: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if parentID != nil {
                    CircleIconButton(symbol: "chevron.left", label: "Back") { _ = path.popLast() }
                }
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Menu { SetlistSortPicker() } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 22))
                        .foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44)
                        .glassCircle()
                }
                .accessibilityLabel("Sorting")
                .accessibilityIdentifier("addToSetlist.more")
                CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22, fill: Theme.panel.headerControl) { shell.dismissPanel() }
                    .accessibilityIdentifier("addToSetlist.close")
            }
            .padding(.leading, 16).padding(.trailing, 10)
            .frame(height: 64)
            List {
                ForEach(library.setlists(in: parentID, sort: shell.setlistsMenu.sort)) { list in
                    Button { select(list) } label: {
                        SetlistRowLabel(setlist: list, choosing: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("addToSetlist.\(list.title)")
                    .panelListRow(insetLeading: 16, highlight: Theme.panel.card)
                }
                Color.clear.frame(height: 64).listRowSeparator(.hidden)
                    .panelListRow(highlight: Theme.panel.card)
            }
            .darkPanelList()
            .background(Theme.panel.card)
            .padding(.trailing, 4)
            .overlay(alignment: .bottom) {
                SetlistCreateMenu(request: $creating, size: 44)
                    .accessibilityIdentifier("addToSetlist.new")
                    .padding(.bottom, 10)
            }
        }
        .cardPage()
    }

    private func select(_ list: Setlist) {
        guard !appending, let id = list.id else { return }
        if list.isFolder {
            path.append(SetlistRoute(id: id))
            return
        }
        let target = library.membership.destination(for: list)
        appending = true
        Task {
            defer { appending = false }
            guard await app.appendToSetlist(scoreIDs, to: target),
                  case .addToSetlist(let current) = shell.panels.panel, current == scoreIDs else { return }
            shell.dismissPanel()
        }
    }
}
