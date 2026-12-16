import Foundation

/// Captured when a page enters the draft. Indices are physical and zero-based.
struct RearrangementPage: Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case score(Score, page: Int)
        case template(Data)
    }

    let source: Source
    /// Clockwise degrees relative to the source's displayed orientation.
    var rotation: Int = 0
}
