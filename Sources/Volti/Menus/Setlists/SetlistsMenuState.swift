import Foundation
import Observation
import SwiftUI

enum SetlistSort: String, CaseIterable, Identifiable {
    case manual, alphabetical, fresh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: "Manual"
        case .alphabetical: "Alphabetical"
        case .fresh: "Fresh"
        }
    }

    var symbol: String {
        switch self {
        case .manual: "hand.draw"
        case .alphabetical: "a.circle"
        case .fresh: "leaf"
        }
    }
}

struct SetlistRoute: Hashable {
    let id: Int64
}

@MainActor
@Observable
final class SetlistsMenuState {
    var path = NavigationPath()
    var sort: SetlistSort = .manual
}
