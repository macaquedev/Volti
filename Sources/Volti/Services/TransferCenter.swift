import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class TransferCenter {
    enum State: Equatable {
        case running
        case finished
        case failed(String)
        case cancelled
    }

    struct Item: Identifiable {
        let id = UUID()
        let name: String
        let direction: TransferDirection
        var progress: Double = 0
        var state: State = .running
    }

    private(set) var items: [Item] = []
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    var isActive: Bool { !jobs.isEmpty }
    var runningItems: [Item] { items.filter { $0.state == .running } }

    func launch(_ work: @escaping @MainActor () async -> Void) {
        let jobID = UUID()
        beginBackgroundExecution()
        jobs[jobID] = Task { [weak self] in
            await work()
            self?.jobs[jobID] = nil
            if self?.jobs.isEmpty == true { self?.endBackgroundExecution() }
        }
    }

    func cancelAll() {
        jobs.values.forEach { $0.cancel() }
    }

    func drain() async {
        for job in jobs.values { await job.value }
    }

    func clearFinished() {
        items.removeAll { $0.state != .running }
    }

    func begin(name: String, direction: TransferDirection) -> UUID {
        let item = Item(name: name, direction: direction)
        items.append(item)
        return item.id
    }

    func update(_ id: UUID, progress: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }), progress - items[index].progress >= 0.01 else { return }
        items[index].progress = progress
    }

    func finish(_ id: UUID, error: Error?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch error {
        case nil:
            items[index].progress = 1
            items[index].state = .finished
        case is CancellationError, URLError.cancelled?:
            items[index].state = .cancelled
        case let error?:
            items[index].state = .failed(error.localizedDescription)
        }
    }

    private func beginBackgroundExecution() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "dropbox-transfer") { [weak self] in
            Task { @MainActor in
                self?.cancelAll()
                self?.endBackgroundExecution()
            }
        }
    }

    private func endBackgroundExecution() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
