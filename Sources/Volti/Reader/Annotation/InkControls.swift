import SwiftUI

/// Use a separate controller for the system panel. Its colours follow the
/// panel scheme even when the annotation bar is light.
struct InkColourWell: UIViewControllerRepresentable {
    @Binding var colour: RGBA
    var supportsOpacity = true

    func makeUIViewController(context: Context) -> Presenter {
        Presenter(colour: $colour)
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        presenter.panelStyle = context.environment.panelStyle
        presenter.colour = $colour
        presenter.well.selectedColor = colour.uiColor
        presenter.well.supportsAlpha = supportsOpacity
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Presenter, context: Context) -> CGSize? {
        CGSize(width: 32, height: 32)
    }

    final class Presenter: UIViewController, UIColorPickerViewControllerDelegate {
        var colour: Binding<RGBA>
        let well = UIColorWell()
        var panelStyle = UIUserInterfaceStyle.unspecified

        init(colour: Binding<RGBA>) {
            self.colour = colour
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            well.isUserInteractionEnabled = false
            well.isAccessibilityElement = false
            well.frame = view.bounds
            well.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(well)
            let button = UIButton(type: .custom)
            button.frame = view.bounds
            button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            button.accessibilityLabel = "Colours"
            button.addTarget(self, action: #selector(showColours), for: .touchUpInside)
            view.addSubview(button)
        }

        @objc private func showColours() {
            guard presentedViewController == nil else { return }
            let picker = UIColorPickerViewController()
            picker.overrideUserInterfaceStyle = panelStyle
            picker.modalPresentationStyle = .popover
            picker.popoverPresentationController?.sourceView = well
            picker.popoverPresentationController?.sourceRect = well.bounds
            picker.supportsAlpha = well.supportsAlpha
            picker.selectedColor = colour.wrappedValue.uiColor
            picker.delegate = self
            present(picker, animated: true)
        }

        func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor,
                                       continuously: Bool) {
            colour.wrappedValue = RGBA(color)
        }
    }
}

struct InkControls: View {
    @Binding var colour: RGBA
    var isErasing = false
    @State private var components: HSBA

    init(colour: Binding<RGBA>, isErasing: Bool = false, saturatedBlack: Bool = false) {
        _colour = colour
        self.isErasing = isErasing
        var hsb = colour.wrappedValue.hsb
        if saturatedBlack && hsb.brightness == 0 { hsb.saturation = 1 }
        _components = State(initialValue: hsb)
    }

    private func component(_ keyPath: WritableKeyPath<HSBA, Double>) -> Binding<Double> {
        Binding(
            get: { components[keyPath: keyPath] },
            set: { value in
                components[keyPath: keyPath] = value
                var next = RGBA(hsb: components)
                next.alpha = colour.alpha
                colour = next
            })
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
            Slider(value: value).accessibilityLabel(title).frame(height: 32)
        }
        .frame(height: 47)
    }

    var body: some View {
        VStack(spacing: 0) {
            slider("Hue", component(\.hue))
            slider("Saturation", component(\.saturation))
            slider("Brightness", component(\.brightness))
            slider("Transparency", $colour.alpha)
        }
        .disabled(isErasing)
        .onChange(of: colour) { _, new in
            // HSB loses the hue at zero saturation and both components at
            // zero brightness. Keep them when dragging into and out of black.
            var current = RGBA(hsb: components)
            current.alpha = new.alpha
            if current.hex != new.hex { components = new.hsb }
        }
    }
}

/// The ring is also a button for entering a precise percentage.
struct PercentageSlider: View {
    let title: String
    @Binding var value: Double
    let id: String
    var setAll: ((Double) -> Void)?
    @State private var enteringValue = false

    private var number: String { String(Int(BrushSize.clamped(value))) }

    private func submit(_ input: String, to apply: (Double) -> Void) {
        guard let number = Double(input), number.isFinite else { return }
        apply(BrushSize.clamped(number))
    }

    private var setAllAction: PanelPrompt.Alternative? {
        guard let setAll else { return nil }
        return .init(title: "Set All") { input in submit(input, to: setAll) }
    }

    var body: some View {
        HStack(spacing: 6) {
            Slider(value: $value, in: BrushSize.range, step: 1)
                .accessibilityLabel("Size")
                .accessibilityIdentifier(id)
            Button { enteringValue = true } label: {
                Text(number)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tint)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(.secondary.opacity(0.3), lineWidth: 2))
                    .overlay(Circle().trim(from: 0, to: value / 100)
                        .stroke(.tint, lineWidth: 2).rotationEffect(.degrees(-90)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scale by Percentage")
            .accessibilityValue(number)
            .accessibilityIdentifier("\(id).percentage")
            .background {
                PanelPrompt(isPresented: $enteringValue, title: title, message: "Scale by Percentage",
                            initialValue: number, action: "Set", keyboard: .numberPad,
                            allowedCharacters: .decimalDigits, alternative: setAllAction) { input in
                    submit(input) { value = $0 }
                }
            }
        }
        .frame(height: 32)
    }
}
