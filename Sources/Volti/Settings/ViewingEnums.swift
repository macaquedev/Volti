import Foundation

enum PageAdvance: String, CaseIterable, Sendable {
    case singlePage, visiblePages

    var title: String { self == .visiblePages ? "Visible pages" : "Single page" }
}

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
    case none, curl, stack, slide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Off"
        case .curl: "Curl"
        case .stack: "Stack"
        case .slide: "Slide"
        }
    }
}

enum InterfaceStyle: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String { rawValue.capitalized }
}

enum ScoreSort: String, CaseIterable, Identifiable {
    case title, newest, reference, rating, difficulty, key, tempo, duration

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .title: "a.circle"
        case .newest: "doc.badge.plus"
        case .reference: "person.text.rectangle"
        case .rating: "star"
        case .difficulty: "circle"
        case .key: "tuningfork"
        case .tempo: "metronome"
        case .duration: "timer"
        }
    }
}
