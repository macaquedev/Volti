import SwiftUI

struct ShapeGlyph: View {
    let shape: AnnotationShape
    var tint: Color = .primary
    let lineWidth: CGFloat
    var filled = false

    var body: some View {
        Canvas { context, size in
            if shape == .ellipse || shape == .rectangle {
                let width = max(0, size.width - 4)
                let height = min(size.height, width / 3)
                let rect = CGRect(x: 2, y: (size.height - height) / 2, width: width, height: height)
                let path = shape == .ellipse ? Path(ellipseIn: rect) : Path(rect)
                if filled { context.fill(path, with: .color(tint)) }
                else { context.stroke(path, with: .color(tint), lineWidth: lineWidth) }
            } else {
                for stroke in shape.glyphStrokes(in: size, lineWidth: lineWidth) {
                    var path = Path()
                    path.addLines(stroke.points)
                    let style = StrokeStyle(lineWidth: stroke.diameter, lineCap: .round, lineJoin: .round)
                    context.stroke(path, with: .color(tint), style: style)
                }
            }
        }
    }
}

struct ShapesPanel: View {
    let panel: PanelPreset
    @State private var showsStaffSettings = false
    private var settingsBackground: Color { Color(uiColor: .systemGroupedBackground) }

    var body: some View {
        VStack(spacing: 10) {
            Text("Shapes")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .overlay(alignment: .trailing) {
                    if !panel.tiled {
                        closeButton
                    }
                }
                .padding(.top, panel.tiled ? 0 : 4)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AnnotationShape.allCases) { shape in row(shape) }
                }
                .padding(.bottom, 52)
            }
            .overlay(alignment: .bottom) {
                let slider = PercentageSlider(title: "Shapes", value: size, id: "annotation.shape.size")
                if panel.tiled {
                    slider.panelSlider().padding(.horizontal, 10)
                } else {
                    slider
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.horizontal, 10)
                }
            }
        }
        .allowsHitTesting(!showsStaffSettings)
        .accessibilityHidden(showsStaffSettings)
        .overlay {
            if showsStaffSettings {
                staffSettings.transition(.move(edge: .trailing))
            }
        }
        .clipped()
        .background {
            // Keep the slide transition clipped to the sidebar while extending
            // its backdrop under the status bar and the home indicator.
            if panel.tiled && showsStaffSettings {
                settingsBackground.ignoresSafeArea(.container, edges: .vertical)
            }
        }
    }

    private var closeButton: some View {
        Button { panel.annotations.showsToolPanel = false } label: {
            Image(systemName: "xmark")
                .font(.system(size: 20, weight: .medium))
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("annotation.shapePanel.close")
        .padding(.trailing, 10)
    }

    private func row(_ shape: AnnotationShape) -> some View {
        HStack(spacing: 0) {
            Button { panel.update(activate: true) { $0.shape = shape } } label: {
                HStack(spacing: 24) {
                    ShapeGlyph(shape: shape, tint: panel.value.colour(for: shape).color,
                               lineWidth: 0.5, filled: panel.value.isFilled(shape))
                        .frame(width: 26, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: 20)
                        .opacity(panel.value.shape == shape ? 1 : 0)
                    Spacer(minLength: 0)
                }
                .padding(.leading, panel.tiled ? 31 : 27)
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shape.title)
            .accessibilityAddTraits(panel.value.shape == shape ? .isSelected : [])
            .accessibilityIdentifier("annotation.shape.\(shape.rawValue)")
            options(for: shape)
            InkColourWell(colour: colour(for: shape), supportsOpacity: false)
                .scaleEffect(30.0 / 32)
                .frame(width: 44, height: 44)
                .accessibilityLabel("\(shape.title) colour")
                .accessibilityIdentifier("annotation.shape.\(shape.rawValue).colour")
                .padding(.trailing, panel.tiled ? 20 : 16)
        }
        .frame(height: 52)
    }

    @ViewBuilder private func options(for shape: AnnotationShape) -> some View {
        let icon = Image(systemName: "ellipsis.circle")
            .font(.system(size: 25, weight: .medium))
            .foregroundStyle(Theme.annotationBar.accent)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        Group {
            switch shape {
            case .ellipse, .rectangle:
                let fill = Binding(get: { panel.value.isFilled(shape) }, set: { enabled in
                    panel.update { $0.shapeFills[shape.rawValue] = enabled }
                })
                Menu {
                    MenuChoice(title: "Fill", symbol: "capsule.fill", value: true, selection: fill)
                    MenuChoice(title: "Stroke", symbol: "capsule", value: false, selection: fill)
                } label: { icon }
                .menuOrder(.fixed)
            case .repeatBar:
                Menu {
                    Toggle("Smart Placement", systemImage: "sparkles", isOn: Binding(
                        get: { panel.value.smartPlacement },
                        set: { enabled in panel.update { $0.smartPlacement = enabled } }))
                } label: { icon }
            case .staff:
                Button {
                    withAnimation(Motion.layersPanel) { showsStaffSettings = true }
                } label: { icon }
            default: EmptyView()
            }
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .accessibilityLabel("\(shape.title) settings")
        .accessibilityIdentifier("annotation.shape.\(shape.rawValue).settings")
    }

    private var staffSettings: some View {
        VStack(spacing: 0) {
            Text("Settings")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .overlay(alignment: .leading) {
                    CircleIconButton(symbol: "chevron.left", label: "Back", iconSize: 22) {
                        withAnimation(Motion.layersPanel) { showsStaffSettings = false }
                    }
                    .padding(.leading, 10)
                    .accessibilityIdentifier("annotation.shape.staff.back")
                }
            Stepper("\(panel.value.staffLines) lines", value: Binding(
                get: { panel.value.staffLines },
                set: { count in panel.update { $0.staffLines = count } }),
                in: AnnotationPreset.staffLineRange)
                .font(.system(size: 17))
                .padding(.horizontal, 20)
                .frame(height: 52)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .padding(.horizontal, 20)
                .padding(.top, 45)
                .accessibilityIdentifier("annotation.shape.staff.lines")
            Spacer(minLength: 0)
        }
        .background(settingsBackground)
    }

    private func colour(for shape: AnnotationShape) -> Binding<RGBA> {
        Binding(get: { panel.value.colour(for: shape) }, set: { colour in
            panel.update { $0.shapeColours[shape.rawValue] = colour }
        })
    }

    private var size: Binding<Double> {
        Binding(get: { AnnotationShape.value(forWidth: panel.value.width) }, set: { setting in
            panel.update { $0.width = AnnotationShape.width(setting) }
        })
    }
}
