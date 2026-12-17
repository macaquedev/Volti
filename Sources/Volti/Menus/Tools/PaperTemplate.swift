import Foundation

enum PaperTemplate: Hashable, Identifiable, Sendable {
    case blank, staves8, staves10, doubleStaff, tripleStaff, piano
    case custom(UUID)

    static let builtIn: [Self] = [.blank, .staves8, .staves10, .doubleStaff, .tripleStaff, .piano]
    static let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)

    var id: Self { self }
    var title: String {
        switch self {
        case .blank: "Blank"
        case .staves8: "Staff Paper (8 staves)"
        case .staves10: "Staff Paper (10 staves)"
        case .doubleStaff: "Two Staves (5 systems)"
        case .tripleStaff: "Three Staves (3 systems)"
        case .piano: "Piano (5 systems)"
        case .custom: "Custom Template"
        }
    }

    func toggle(_ selection: inout Self?) {
        selection = selection == self ? nil : self
    }

    /// Coordinates on a Letter page. Each inner array lists staff tops in a system.
    struct Layout {
        let systems: [[CGFloat]]
        let left: CGFloat = 49
        let right: CGFloat = 576
        let lines = 5
        let gap: CGFloat = 6
        let weight: CGFloat = 0.7
        var staffHeight: CGFloat { CGFloat(lines - 1) * gap }
    }

    var layout: Layout? {
        let systems: [[CGFloat]]
        switch self {
        case .staves8:
            systems = (0..<8).map { [81 + (CGFloat($0) * 6060 / 7).rounded() / 10] }
        case .staves10:
            systems = (0..<10).map { [60 + CGFloat($0) * 72] }
        case .doubleStaff, .piano:
            systems = (0..<5).map { i in
                let y = 60 + CGFloat(i) * 145
                return [y, y + 69]
            }
        case .tripleStaff:
            systems = (0..<3).map { i in
                let y = 79 + CGFloat(i) * 234
                return [y, y + 69, y + 138]
            }
        case .blank, .custom: return nil
        }
        return Layout(systems: systems)
    }
}
