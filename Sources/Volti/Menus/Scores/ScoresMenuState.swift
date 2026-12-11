import Foundation
import Observation
import SwiftUI

enum ScoresSegment: String, CaseIterable, Identifiable {
    case allScores, recent, composers, genres, labels, tags

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allScores: "All Scores"
        case .recent: "Recent"
        case .composers: "Composers"
        case .genres: "Genres"
        case .labels: "Labels"
        case .tags: "Tags"
        }
    }

    var symbol: String {
        switch self {
        case .allScores: "doc.text"
        case .recent: "clock"
        case .composers: "person.crop.rectangle"
        case .genres: "theatermasks"
        case .labels: "oval"
        case .tags: "tag"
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

@MainActor
@Observable
final class ScoresMenuState {
    var segment: ScoresSegment = .allScores
    var path = NavigationPath()
    var sort: ScoreSort = .title
    var isGrid = false
}
