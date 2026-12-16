import Foundation
import Observation
import SwiftUI

enum ScoresSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, tags, labels

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allScores: "All Scores"
        case .recent: "Recents"
        case .composers: "Composers"
        case .genres: "Genres"
        case .tags: "Tags"
        case .labels: "Labels"
        }
    }

    var symbol: String {
        switch self {
        case .allScores: "music.note.square.stack"
        case .recent: "clock.arrow.circlepath"
        case .composers: "signature"
        case .genres: "theatermasks"
        case .tags: "circle.grid.2x1"
        case .labels: "tag"
        }
    }

    var isCategory: Bool {
        switch self {
        case .composers, .genres, .tags, .labels: true
        case .allScores, .recent: false
        }
    }

    func values(of score: Score) -> [String] {
        switch self {
        case .composers: score.composerList
        case .genres: score.genreList
        case .tags: score.tagList
        case .labels: score.labelList
        case .allScores, .recent: []
        }
    }

    var emptyName: String { "No \(title)" }

    func contains(_ score: Score, name: String) -> Bool {
        let values = values(of: score)
        return values.isEmpty ? name == emptyName : values.contains(name)
    }

    static var items: [SegmentItem<ScoresSegment>] {
        allCases.map { segment in
            segment == .tags
                ? SegmentItem(id: segment, image: .overlappingRings, label: segment.title)
                : SegmentItem(id: segment, symbol: segment.symbol, label: segment.title)
        }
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

    var segment: ScoresSegment {
        didSet { UserDefaults.standard.set(segment.rawValue, forKey: Self.segmentKey) }
    }
    var path = NavigationPath()
    var sort: ScoreSort = .title
    var layout: ScoreLayout = .list

    init() {
        segment = UserDefaults.standard.string(forKey: Self.segmentKey).flatMap(ScoresSegment.init) ?? .allScores
    }
}
