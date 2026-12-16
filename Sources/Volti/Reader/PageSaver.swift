import Foundation

/// A physical page plus which half of it (0 unless the page is split) was on screen.
struct LastPosition: Sendable {
    var page: Int
    var half: Int
}

@MainActor
final class PageSaver {
    private let save: @Sendable (LastPosition) async -> Void
    private var pending: LastPosition?
    private var task: Task<Void, Never>?

    init(save: @escaping @Sendable (LastPosition) async -> Void) {
        self.save = save
    }

    func schedule(_ position: LastPosition) {
        pending = position
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        task?.cancel()
        guard let position = pending else { return }
        pending = nil
        let save = save
        Task { await save(position) }
    }
}
