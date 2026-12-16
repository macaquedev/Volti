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
    private static let lastViewedKey = "lastViewedSetlistID"

    var path: [SetlistRoute] = [] {
        didSet {
            if path != oldValue { UserDefaults.standard.set(path.last?.id, forKey: Self.lastViewedKey) }
        }
    }
    var sort: SetlistSort = .manual
    /// Items copied or cut from a setlist; Paste appends them to the end of the setlist being viewed.
    var clipboard: [SetlistItem] = []
    /// Filters applied to the contents of the setlist being viewed; cleared on leaving it.
    var contentFilter = SetlistContentFilter()

    func restore(from lists: [Setlist]) {
        guard let id = UserDefaults.standard.object(forKey: Self.lastViewedKey) as? Int64 else { return }
        show(id, in: lists)
    }

    func show(_ id: Int64, in lists: [Setlist]) {
        let routes = lists.navigationIDs(to: id).map(SetlistRoute.init)
        if path != routes { path = routes }
        if routes.isEmpty { UserDefaults.standard.removeObject(forKey: Self.lastViewedKey) }
    }
}
