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
    static let lastViewedKey = "lastViewedSetlistID"

    var path = NavigationPath()
    var sort: SetlistSort = .manual

    init() {
        let id = UserDefaults.standard.object(forKey: Self.lastViewedKey) as? Int64
        if let id { path = NavigationPath([SetlistRoute(id: id)]) }
    }

    static func remember(_ id: Int64?) {
        UserDefaults.standard.set(id, forKey: lastViewedKey)
    }
}
