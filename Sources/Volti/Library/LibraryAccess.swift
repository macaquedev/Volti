import Foundation
import Observation

/// One gate shared by every window. Reserve before launching an import task:
/// a restore could otherwise run between the button tap and the first await.
@MainActor
@Observable
final class LibraryAccess {
    @ObservationIgnored private(set) var importsInProgress = 0
    private(set) var restoring = false

    func beginImport() -> Bool {
        guard !restoring else { return false }
        importsInProgress += 1
        return true
    }

    func endImport() { importsInProgress -= 1 }

    @discardableResult
    func startImport(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard beginImport() else { return nil }
        return Task {
            defer { endImport() }
            await work()
        }
    }

    func beginRestore(removing: Bool, windows: [AppModel]) throws {
        guard !restoring, !removing, importsInProgress == 0 else { throw CocoaError(.fileWriteFileExists) }
        // A scan may hold the only copies of newly captured pages. An item
        // editor lives in a full-screen cover outside the score-backed panels.
        let hasDraft = windows.contains { app in
            if case .tool(.scan) = app.shell.panels.panel { return true }
            return app.shell.setlistsMenu.editingItems || app.hasScoreDraft
        }
        guard !hasDraft else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Finish editing in the other window before restoring the library."
            ])
        }
        restoring = true
    }

    func endRestore() { restoring = false }
}
