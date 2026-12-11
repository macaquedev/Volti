import Foundation

enum DisplayMode: String, CaseIterable, Identifiable, Sendable {
    case standard, bestFit, zoomed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "Standard"
        case .bestFit: "Best Fit"
        case .zoomed: "Zoomed"
        }
    }

    var symbol: String {
        switch self {
        case .standard: "rectangle.portrait"
        case .bestFit: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .zoomed: "plus.magnifyingglass"
        }
    }
}

enum PageTransition: String, CaseIterable, Identifiable, Sendable {
    case none, slide, fade, curl

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .slide: "Slide"
        case .fade: "Fade"
        case .curl: "Page Curl"
        }
    }
}

enum InterfaceStyle: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String { rawValue.capitalized }
}

enum ScoreSort: String, CaseIterable, Identifiable {
    case title, composer, recentlyOpened, dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: "Title"
        case .composer: "Composer"
        case .recentlyOpened: "Recently Played"
        case .dateAdded: "Date Added"
        }
    }
}
