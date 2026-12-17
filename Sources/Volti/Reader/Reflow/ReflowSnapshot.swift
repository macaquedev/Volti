import Foundation

/// Missing pages use automatic detection. An explicit empty array hides
/// all systems on that page. Array order is the user's reading order.
struct ReflowSnapshot: Sendable, Equatable {
    let scoreID: Int64
    let sha256: String
    let pageCount: Int
    let revision: String?
    var zones: [Int: [CGRect]]

    enum Failure: LocalizedError {
        case changed, invalid

        var errorDescription: String? {
            switch self {
            case .changed: "Reflow has changed in another window. Reopen Reflow to see the saved version."
            case .invalid: "A Reflow zone is outside the score or has an invalid size."
            }
        }
    }

    func validate() throws {
        // Allow round-off from adding the normalized origin and size.
        let limit = CGFloat(1).nextUp
        for (page, boxes) in zones {
            guard (0..<pageCount).contains(page) else { throw Failure.invalid }
            for box in boxes {
                guard box.origin.x >= 0, box.origin.y >= 0,
                      box.size.width > 0, box.size.height > 0,
                      box.maxX <= limit, box.maxY <= limit else { throw Failure.invalid }
            }
        }
    }
}
