import SwiftUI

enum IconWeight: String, CaseIterable, Identifiable {
    case regular, bold

    static let key = "setting.iconWeight"
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    // The default Bold toolbar matches regular-weight SF Symbols.
    var weight: Font.Weight { self == .bold ? .regular : .light }
    var strokeWidth: CGFloat { self == .bold ? 2 : 1.5 }
}
