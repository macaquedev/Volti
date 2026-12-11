import Foundation
import GRDB
import Observation

enum LibrarySort: String, CaseIterable, Identifiable {
    case title, recentlyOpened, recentlyAdded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Title"
        case .recentlyOpened: "Recently opened"
        case .recentlyAdded: "Recently added"
        }
    }
}

struct LibrarySection: Identifiable {
    let letter: String
    let scores: [Score]
    var id: String { letter }
}

@MainActor
@Observable
final class LibraryViewModel {
    private(set) var scores: [Score] = [] { didSet { refresh() } }
    var searchText = "" { didSet { refresh() } }
    var sort: LibrarySort = .title { didSet { refresh() } }
    private(set) var visibleScores: [Score] = []
    private(set) var sections: [LibrarySection] = []

    var showsIndex: Bool {
        sort == .title && searchText.isEmpty
    }

    private func refresh() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty ? scores : scores.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || ($0.composer?.localizedCaseInsensitiveContains(query) ?? false)
        }
        switch sort {
        case .title:
            visibleScores = filtered
                .map { (key: $0.sortableTitle, score: $0) }
                .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map(\.score)
            sections = Self.makeSections(visibleScores)
        case .recentlyOpened:
            visibleScores = filtered.filter { $0.lastOpenedAt != nil }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            sections = []
        case .recentlyAdded:
            visibleScores = filtered.sorted { $0.addedAt > $1.addedAt }
            sections = []
        }
    }

    private static func makeSections(_ sorted: [Score]) -> [LibrarySection] {
        var order: [String] = []
        var grouped: [String: [Score]] = [:]
        for score in sorted {
            let letter = SortKey.sectionLetter(score.title)
            if grouped[letter] == nil { order.append(letter) }
            grouped[letter, default: []].append(score)
        }
        let letters = order.sorted { lhs, rhs in
            if lhs == "#" { return false }
            if rhs == "#" { return true }
            return lhs < rhs
        }
        return letters.map { LibrarySection(letter: $0, scores: grouped[$0] ?? []) }
    }

    func observe(_ dbQueue: DatabaseQueue) async {
        let observation = ValueObservation.tracking { try Score.fetchAll($0) }
        do {
            for try await latest in observation.values(in: dbQueue) {
                scores = latest
            }
        } catch {}
    }
}
