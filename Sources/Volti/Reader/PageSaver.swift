import Foundation

@MainActor
final class PageSaver {
    private let save: @Sendable (Int) async -> Void
    private var pending: Int?
    private var task: Task<Void, Never>?

    init(save: @escaping @Sendable (Int) async -> Void) {
        self.save = save
    }

    func schedule(_ page: Int) {
        pending = page
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        task?.cancel()
        guard let page = pending else { return }
        pending = nil
        let save = save
        Task { await save(page) }
    }
}
