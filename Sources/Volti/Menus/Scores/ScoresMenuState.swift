import Foundation
import Observation
import SwiftUI

enum ScoresSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, tags, labels

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allScores: "All Scores"
        case .recent: "Recent"
        case .composers: "Composers"
        case .genres: "Genres"
        case .tags: "Tags"
        case .labels: "Labels"
        }
    }

    var symbol: String {
        switch self {
        case .allScores: "doc.text"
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

    static var items: [SegmentItem<ScoresSegment>] {
        allCases.map { SegmentItem(id: $0, symbol: $0.symbol, label: $0.title) }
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
    var segment: ScoresSegment = .allScores
    var path = NavigationPath()
    var sort: ScoreSort = .title
    var layout: ScoreLayout = .list
}
