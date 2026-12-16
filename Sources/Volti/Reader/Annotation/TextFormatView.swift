import SwiftUI

/// All four columns share one selection band. Changing the family or style
/// also changes the sample face used to draw the other columns.
final class TextFormatView: UIViewController, UIPickerViewDelegate, UIPickerViewDataSource {
    private enum Column: Int, CaseIterable {
        case family, style, size, colour
        var fraction: CGFloat { [0.41, 0.21, 0.23, 0.15][rawValue] }
    }

    private static let sizes: [Double] = [9, 10, 11, 12, 14, 16, 18, 20, 24, 32, 48]
    private static let palette = [
        "000000", "666666", "B2B2B2", "CC3333", "803380", "3333CC",
        "338080", "33CC33", "CCCC33", "FF9919", "CC3380",
    ].map { RGBA(hex: $0) }

    private let mark: AnnotationMark
    private let annotations: AnnotationModel
    private let picker = UIPickerView()
    private var family: String
    private var styles: [String]
    private var style: String
    private var size: Double
    private var colours = palette
    private var colour: RGBA

    init(mark: AnnotationMark, annotations: AnnotationModel) {
        self.mark = mark
        self.annotations = annotations
        family = mark.fontFamily
        styles = TextFont.styles(of: mark.fontFamily)
        style = mark.fontStyle
        let points = mark.size / TextStyleDefaults.unitsPerPoint(for: mark)
        size = Self.sizes.min { abs($0 - points) < abs($1 - points) } ?? TextStyleDefaults.defaultPoints
        colour = RGBA(hex: mark.colour)
        super.init(nibName: nil, bundle: nil)
        if !colours.contains(colour) { colours.append(colour) }
        preferredContentSize = CGSize(width: 500, height: 268)
        overrideUserInterfaceStyle = Theme.annotationBarScheme == .light ? .light : .dark
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        var config = UIButton.Configuration.filled()
        config.title = "Make Default Style"
        config.baseForegroundColor = .white
        config.baseBackgroundColor = .black.withAlphaComponent(0.28)
        config.cornerStyle = .capsule
        let save = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            TextStyleDefaults.save(size: size, colour: colour.hex, family: family, style: style)
        })
        save.accessibilityIdentifier = "text.makeDefault"
        picker.dataSource = self
        picker.delegate = self
        picker.accessibilityIdentifier = "text.format"
        for child in [save, picker] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            save.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            save.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            save.heightAnchor.constraint(equalToConstant: 44),
            save.widthAnchor.constraint(equalToConstant: 180),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            picker.topAnchor.constraint(equalTo: save.bottomAnchor, constant: 8),
            picker.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        select(.family, TextFont.families.firstIndex(of: family))
        select(.style, styles.firstIndex(of: style))
        select(.size, Self.sizes.firstIndex(of: size))
        select(.colour, colours.firstIndex(of: colour))
    }

    private func select(_ column: Column, _ index: Int?) {
        picker.selectRow(index ?? 0, inComponent: column.rawValue, animated: false)
    }

    func numberOfComponents(in pickerView: UIPickerView) -> Int { Column.allCases.count }

    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
        switch Column.allCases[component] {
        case .family: TextFont.families.count
        case .style: styles.count
        case .size: Self.sizes.count
        case .colour: colours.count
        }
    }

    func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
        (pickerView.bounds.width - 20) * Column.allCases[component].fraction
    }

    func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat { 22 }

    func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int,
                    reusing view: UIView?) -> UIView {
        let column = Column.allCases[component]
        let sample = view as? Sample ?? Sample()
        let label = sample.label
        label.accessibilityIdentifier = "text.\(column)"
        label.textAlignment = .left
        label.textColor = colour.uiColor
        label.adjustsFontSizeToFitWidth = column == .family || column == .style
        switch column {
        case .family:
            let name = TextFont.families[row]
            label.font = TextFont.font(family: name, style: style, size: 16)
            label.text = name
        case .style:
            label.font = TextFont.font(family: family, style: styles[row], size: 16)
            label.text = styles[row]
        case .size:
            let points = Self.sizes[row]
            label.font = TextFont.font(family: family, style: style, size: points)
            label.text = String(Int(points))
        case .colour:
            label.font = .systemFont(ofSize: 25)
            label.textAlignment = .center
            label.textColor = colours[row].uiColor
            label.text = "●"
        }
        label.accessibilityLabel = column == .colour ? colours[row].hex : label.text
        sample.setNeedsLayout()
        return sample
    }

    /// A 48-point sample deliberately extends past the picker's 22-point row.
    private final class Sample: UIView {
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(label)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let height = max(bounds.height, ceil(label.font.lineHeight))
            label.frame = bounds.insetBy(dx: 0, dy: (bounds.height - height) / 2)
        }
    }

    func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
        let column = Column.allCases[component]
        switch column {
        case .family:
            family = TextFont.families[row]
            styles = TextFont.styles(of: family)
            if !styles.contains(style) {
                style = styles.contains(TextFont.defaultStyle) ? TextFont.defaultStyle : styles.first ?? TextFont.defaultStyle
            }
        case .style: style = styles[row]
        case .size: size = Self.sizes[row]
        case .colour: colour = colours[row]
        }
        if column != .size {
            for other in [Column.family, .style, .size] where other != column {
                pickerView.reloadComponent(other.rawValue)
            }
            if column == .family { select(.style, styles.firstIndex(of: style)) }
        }
        guard let current = annotations.marks.first(where: { $0.id == mark.id && $0.layerID == mark.layerID }) else { return }
        annotations.restyleMark(current, size: size * TextStyleDefaults.unitsPerPoint(for: current),
                                colour: colour, family: family, style: style)
    }
}

@MainActor
enum TextStyleDefaults {
    /// A 16-point box has a 21⅓-point font on a 1024-point-wide page.
    private static let boxUnitsPerPoint = Double(AnnotationSpace.width / 768)

    static func unitsPerPoint(for mark: AnnotationMark) -> Double {
        mark.textWidth == nil ? Double(AnnotationSpace.width / AnnotationSpace.sheet.width) : boxUnitsPerPoint
    }

    static let defaultPoints = 16.0
    private static let sizeKey = "annotation.text.points"
    private static let colourKey = "annotation.text.colour"
    private static let familyKey = "annotation.text.family"
    private static let styleKey = "annotation.text.style"

    static var size: Double {
        let stored = UserDefaults.standard.double(forKey: sizeKey)
        return (stored > 0 ? stored : defaultPoints) * boxUnitsPerPoint
    }

    static var colour: RGBA {
        UserDefaults.standard.string(forKey: colourKey).map(RGBA.init(hex:)) ?? .black
    }

    static var family: String { UserDefaults.standard.string(forKey: familyKey) ?? TextFont.defaultFamily }
    static var style: String { UserDefaults.standard.string(forKey: styleKey) ?? TextFont.defaultStyle }

    static func save(size: Double, colour: String, family: String, style: String) {
        UserDefaults.standard.set(size, forKey: sizeKey)
        UserDefaults.standard.set(colour, forKey: colourKey)
        UserDefaults.standard.set(family, forKey: familyKey)
        UserDefaults.standard.set(style, forKey: styleKey)
    }
}
