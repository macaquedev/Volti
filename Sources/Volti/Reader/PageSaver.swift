import Foundation

/// A physical page plus which half of it (0 unless the page is split) was on screen.
struct LastPosition: Sendable {
    var page: Int
    var half: Int
}

/// Writes every position change straight through, in order, so a kill from outside
/// (no scene-phase warning) can lose at most the write already in flight.
@MainActor
final class PageSaver {
    private let save: @Sendable (LastPosition) async -> Void
    private var pending: LastPosition?
    private var last: Task<Void, Never>?

    init(save: @escaping @Sendable (LastPosition) async -> Void) {
        self.save = save
    }

    func schedule(_ position: LastPosition) {
        pending = position
        flush()
    }

    func flush() {
        guard let position = pending else { return }
        pending = nil
        let save = save
        let previous = last
        last = Task {
            await previous?.value
            await save(position)
        }
    }

    func drain() async {
        flush()
        await last?.value
    }
}
