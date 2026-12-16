import Foundation

/// Only a completed merge can offer to trash originals. Never consult the
/// current selection again, since the new score may have changed list order.
struct ScoreMerge: Identifiable {
    let result: Score
    let originals: [Score]
    var id: Int64? { result.id }

    enum Disposition: String {
        case ask, keep, delete

        func effective(preventsDeleting: Bool) -> Self {
            preventsDeleting ? .keep : self
        }
    }
}
