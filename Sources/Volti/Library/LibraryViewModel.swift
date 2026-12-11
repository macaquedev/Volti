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
    private(set) var scores: [Score] = []
    var searchText = ""
    var sort: LibrarySort = .title

    var visibleScores: [Score] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty ? scores : scores.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || ($0.composer?.localizedCaseInsensitiveContains(query) ?? false)
        }
        switch sort {
        case .title:
            return filtered.sorted { $0.sortableTitle.localizedStandardCompare($1.sortableTitle) == .orderedAscending }
        case .recentlyOpened:
            return filtered.filter { $0.lastOpenedAt != nil }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
        case .recentlyAdded:
            return filtered.sorted { $0.addedAt > $1.addedAt }
        }
    }

    var sections: [LibrarySection] {
        guard sort == .title else { return [] }
        let grouped = Dictionary(grouping: visibleScores) { SortKey.sectionLetter($0.title) }
        return grouped.keys
            .sorted { lhs, rhs in
                if lhs == "#" { return false }
                if rhs == "#" { return true }
                return lhs < rhs
            }
            .map { LibrarySection(letter: $0, scores: grouped[$0] ?? []) }
    }

    var showsIndex: Bool {
        sort == .title && searchText.isEmpty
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
