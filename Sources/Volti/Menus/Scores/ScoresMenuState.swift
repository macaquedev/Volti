import Foundation
import Observation
import SwiftUI

enum ScoresSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, tags, labels

    var id: String { rawValue }

    var descriptor: MetadataDescriptor {
        if let category { return category.descriptor }
        return self == .allScores ? .init("All Scores", "music.note.square.stack")
                                  : .init("Recents", "clock.arrow.circlepath")
    }

    var title: String { descriptor.title }
    var symbol: String { descriptor.symbol }
    var category: FilterCategory? { FilterCategory(rawValue: rawValue) }
    var isCategory: Bool { category != nil }

    func values(of score: Score) -> [String] { category?.values(of: score) ?? [] }

    func contains(_ score: Score, name: String) -> Bool {
        let values = values(of: score)
        return values.isEmpty ? name == category?.emptyName : values.contains(name)
    }
}

extension ScoresSegment {
    static var items: [SegmentItem<ScoresSegment>] {
        allCases.map { SegmentItem(id: $0, descriptor: $0.descriptor) }
    }
}

struct CategoryRoute: Hashable {
    let segment: ScoresSegment
    let name: String
}

enum ScoreLayout: String {
    case list, grid
}

@MainActor
@Observable
final class ScoresMenuState {
    private static let segmentKey = "scoresMenuSegment"

    var persistsSelection = true
    var segment: ScoresSegment {
        didSet {
            if persistsSelection { UserDefaults.standard.set(segment.rawValue, forKey: Self.segmentKey) }
        }
    }
    var path = NavigationPath()
    var sort: ScoreSort = .title
    var layout: ScoreLayout = .list

    init() {
        segment = UserDefaults.standard.string(forKey: Self.segmentKey).flatMap(ScoresSegment.init) ?? .allScores
    }
}
