import SwiftUI

struct LibraryReveal: Equatable {
    let target: FindTarget
    let rowID: Int64
    let id = UUID()
}

extension AppModel {
    func showCurrentItem() {
        let occurrence = tabs.placeholder?.currentSetlistItemID ?? tabs.active?.queue.currentSetlistItemID
        if let occurrence, let row = library.setlistItems.first(where: { $0.id == occurrence }),
           tabs.placeholder?.highlights(row) ?? (row.scoreID == tabs.active?.queue.current.id) {
            shell.setlistsMenu.show(row.setlistID, in: library.setlists)
            shell.present(.setlists)
            shell.reveal(occurrence, in: .setlists(row.setlistID))
        } else {
            shell.scoresMenu.segment = .allScores
            shell.scoresMenu.path = NavigationPath()
            shell.present(.scores)
            shell.reveal(tabs.active?.score.id, in: .scores(root: true))
        }
    }
}

extension ShellModel {
    fileprivate func reveal(_ id: Int64?, in target: FindTarget) {
        guard let id else { libraryReveal = nil; return }
        let request = LibraryReveal(target: target, rowID: id)
        libraryReveal = request
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled, self?.libraryReveal == request else { return }
            withAnimation(.easeOut(duration: 0.25)) { self?.libraryReveal = nil }
        }
    }

    func revealTint(for id: Int64?, in target: FindTarget) -> Color? {
        guard let libraryReveal, libraryReveal.target == target, libraryReveal.rowID == id else { return nil }
        return Theme.panel.accent.opacity(0.12)
    }
}
