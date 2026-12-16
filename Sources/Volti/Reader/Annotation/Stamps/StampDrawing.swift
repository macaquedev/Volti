import PencilKit
import SwiftUI
import UniformTypeIdentifiers

/// A PencilKit canvas that also draws from a mouse or trackpad, which PencilKit ignores.
final class StampCanvasView: PKCanvasView {
    var currentInk: PKInk = PKInk(.pen, color: .black)
    var currentWidth: CGFloat = 8
    private var points: [(point: CGPoint, time: TimeInterval)] = []
    private let trail = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let pointer = UIPanGestureRecognizer(target: self, action: #selector(handlePointer(_:)))
        pointer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        addGestureRecognizer(pointer)
        trail.fillColor = nil
        trail.lineCap = .round
        trail.lineJoin = .round
        layer.addSublayer(trail)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func handlePointer(_ recognizer: UIPanGestureRecognizer) {
        guard tool is PKInkingTool else { return }
        let location = recognizer.location(in: self)
        let now = CACurrentMediaTime()
        switch recognizer.state {
        case .began:
            let translation = recognizer.translation(in: self)
            points = [(CGPoint(x: location.x - translation.x, y: location.y - translation.y), now), (location, now)]
            trail.strokeColor = currentInk.color.cgColor
            trail.lineWidth = currentWidth
        case .changed:
            points.append((location, now))
        case .ended:
            points.append((location, now))
            commit()
        default:
            points = []
        }
        let path = CGMutablePath()
        if points.count > 1 { path.addLines(between: points.map(\.point)) }
        trail.path = path
    }

    private func commit() {
        defer { points = []; trail.path = nil }
        guard let start = points.first?.time else { return }
        let size = CGSize(width: currentWidth, height: currentWidth)
        let controlPoints = points.map {
            PKStrokePoint(location: $0.point, timeOffset: $0.time - start, size: size, opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        var updated = drawing
        updated.strokes.append(PKStroke(ink: currentInk, path: PKStrokePath(controlPoints: controlPoints, creationDate: Date())))
        undoManager?.registerUndo(withTarget: self) { [previous = drawing] canvas in canvas.drawing = previous }
        drawing = updated
    }
}

@MainActor
@Observable
final class StampDrawingModel {
    let canvas = StampCanvasView()
    var underlay: UIImage?
    var isErasing = false { didSet { applyTool() } }
    var colour = Color.black { didSet { applyTool() } }
    var width = 8.0 { didSet { applyTool() } }
    var opacity = 1.0 { didSet { applyTool() } }

    init() {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        applyTool()
    }

    private func applyTool() {
        let ink = PKInk(.pen, color: UIColor(colour).withAlphaComponent(opacity))
        canvas.currentInk = ink
        canvas.currentWidth = width
        canvas.tool = isErasing ? PKEraserTool(.bitmap) : PKInkingTool(ink: ink, width: width)
    }

    var isEmpty: Bool { canvas.drawing.strokes.isEmpty }

    func undo() { canvas.undoManager?.undo() }
    func redo() { canvas.undoManager?.redo() }

    func pngData() -> Data? {
        if let underlay {
            let bounds = canvas.bounds
            guard !bounds.isEmpty else { return nil }
            let size = bounds.size.fittingPage(aspect: underlay.size.width / max(1, underlay.size.height))
            let rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height)
            let ink = canvas.drawing.image(from: bounds, scale: 2)
            return UIGraphicsImageRenderer(bounds: bounds).pngData { _ in
                underlay.draw(in: rect)
                ink.draw(in: bounds)
            }
        }
        let bounds = canvas.drawing.bounds.insetBy(dx: -8, dy: -8)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        return canvas.drawing.image(from: bounds, scale: 2).pngData()
    }
}

private struct CanvasRepresentable: UIViewRepresentable {
    let canvas: StampCanvasView
    func makeUIView(context: Context) -> StampCanvasView { canvas }
    func updateUIView(_ view: StampCanvasView, context: Context) {}
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 12
            for row in 0..<Int(size.height / cell) + 1 {
                for column in 0..<Int(size.width / cell) + 1 {
                    let shade = (row + column).isMultiple(of: 2) ? 0.94 : 1.0
                    context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(white: shade))
                }
            }
        }
    }
}

/// forScore's Add Stamp > Draw modal: a transparent canvas, undo/redo, and pen settings beside it.
struct StampDrawingSheet: View {
    let onSave: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model = StampDrawingModel()

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .buttonStyle(.bordered).clipShape(Circle())
                    .accessibilityLabel("Cancel").accessibilityIdentifier("stampDraw.cancel")
                Spacer()
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("Undo").accessibilityIdentifier("stampDraw.undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .accessibilityLabel("Redo").accessibilityIdentifier("stampDraw.redo")
                Button {
                    if let data = model.pngData() { onSave(data) }
                    dismiss()
                } label: { Image(systemName: "checkmark").frame(width: 44, height: 44) }
                    .buttonStyle(.borderedProminent).clipShape(Circle())
                    .accessibilityLabel("Done").accessibilityIdentifier("stampDraw.done")
            }
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    Checkerboard()
                    if let image = model.underlay {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    CanvasRepresentable(canvas: model.canvas)
                }
                .frame(width: 420, height: 380)
                .onDrop(of: [.image], isTargeted: nil) { providers in
                    guard let item = providers.first else { return false }
                    item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        guard let data else { return }
                        Task { @MainActor in
                            if let image = UIImage(data: data) { model.underlay = image }
                        }
                    }
                    return true
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                settings
            }
        }
        .padding(20)
        .frame(width: 780)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Tool", selection: $model.isErasing) {
                Image(systemName: "pencil.tip").tag(false)
                Image(systemName: "eraser").tag(true)
            }
            .pickerStyle(.segmented)
            ColorPicker("Colour", selection: $model.colour)
            VStack(alignment: .leading) {
                Text("Size").font(.caption).foregroundStyle(.secondary)
                Slider(value: $model.width, in: 1...40)
            }
            VStack(alignment: .leading) {
                Text("Transparency").font(.caption).foregroundStyle(.secondary)
                Slider(value: $model.opacity, in: 0.1...1)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .frame(height: 380)
    }
}
