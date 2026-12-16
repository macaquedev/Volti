import SwiftUI

/// Arrows commit the outgoing page. Closing discards only uncommitted adjustments.
struct CropScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @Environment(\.displayScale) private var displayScale
    @State private var page = 0
    @State private var staged = PageAdjustments()
    @State private var image: UIImage?
    @State private var sensitivity = 0.5
    @State private var dragStart: (rect: CGRect, handle: CropHandle)?
    @State private var draggingSplit = false

    @State private var zoomStart: CGRect?
    @State private var showGuides = false
    @State private var showRotation = false
    @State private var turning = false
    @State private var batchRunning = false
    @State private var locked = false
    @FocusState private var keyboardFocus: Bool

    var body: some View {
        if let reader = tabs.active {
            VStack(spacing: 0) {
                header(reader)
                GeometryReader { proxy in
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.2))
                            .padding(.horizontal, 27).allowsHitTesting(false)
                        pageArea(reader, in: proxy.size)
                        sensitivitySlider.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
                    }
                }
                if showRotation {
                    HStack {
                        Slider(value: Binding(get: { angle(page) }, set: { staged.setAngle($0, page: page) }),
                               in: -PageAdjustments.maximumAngle...PageAdjustments.maximumAngle,
                               onEditingChanged: { turning = $0 })
                        Text("\(angle(page), specifier: "%.2f")°").monospacedDigit()
                        Button("Auto") { deskew() }
                    }
                    .padding(.horizontal, 60)
                    .disabled(locked)
                }
                footer(reader)
            }
            .background(Theme.panel.card.ignoresSafeArea())
            .disabled(batchRunning)
            .overlay { if batchRunning { ProgressView("Cropping Pages") } }
            .focusable().focused($keyboardFocus)
            .onKeyPress(phases: [.down, .repeat]) { key in handleKey(key) }
            .onAppear {
                keyboardFocus = true
                page = reader.physicalPage
                staged = reader.adjustments
                locked = staged.isCropped(page)
            }
            .task(id: page) { await loadImage(reader) }
        }
    }

    private func crop(_ page: Int) -> CGRect { staged.crops[page] ?? PageCrop.full }
    private func angle(_ page: Int) -> Double { staged.angles[page] ?? 0 }

    private func header(_ reader: ReaderModel) -> some View {
        HStack(spacing: 14) {
            CircleIconButton(symbol: "xmark", label: "Cancel", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
            Text("\(reader.title), p. \(page + 1) of \(reader.physicalPageCount)")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                .lineLimit(1)
            Spacer()
            CircleIconButton(symbol: "chevron.left", label: "Previous page", tint: .white, fill: Theme.panel.accent) { move(-1, reader) }
                .opacity(page > 0 ? 1 : 0.4).disabled(page == 0)
            CircleIconButton(symbol: "chevron.right", label: "Next page", tint: .white, fill: Theme.panel.accent) { move(1, reader) }
                .opacity(page + 1 < reader.physicalPageCount ? 1 : 0.4).disabled(page + 1 >= reader.physicalPageCount)
            if locked {
                Button("Uncrop") {
                    staged.crops[page] = nil
                    staged.angles[page] = nil
                    reader.setAdjustments(staged)
                    locked = false
                }
                .buttonStyle(.borderedProminent).tint(Theme.status.destructive)
                .accessibilityIdentifier("menu.tool.crop.uncrop")
            } else {
                PillTextButton(title: "Crop", isEnabled: image != nil, isProminent: true) {
                    reader.setAdjustments(staged)
                    shell.dismissPanel()
                }
                .accessibilityIdentifier("menu.tool.crop.apply")
            }
        }
        .padding(.horizontal, 16).padding(.top, 1).padding(.bottom, 8)
    }

    private func footer(_ reader: ReaderModel) -> some View {
        HStack {
            Menu {
                Button("Crop All Pages Automatically\u{2026}", systemImage: "wand.and.stars") { Task { await autoCropAll(reader) } }
                Button("Crop All Pages Like This\u{2026}", systemImage: "crop") {
                    staged.copyCrop(from: page, count: reader.physicalPageCount)
                    reader.setAdjustments(staged)
                    locked = staged.isCropped(page)
                }
                Button("Uncrop All Pages", systemImage: "crop", role: .destructive) {
                    staged.uncropAll()
                    reader.setAdjustments(staged)
                    locked = false
                }
            } label: {
                circle("square.grid.2x2")
            }
            .accessibilityLabel("All pages")
            Spacer()
            Button { showRotation.toggle() } label: { circle("rotate.right") }
                .disabled(locked)
                .accessibilityLabel("Rotate")
                .accessibilityIdentifier("menu.tool.crop.rotate")
            Spacer()
            Button { showGuides.toggle() } label: { circle("rectangle.split.1x2", tint: showGuides ? Theme.panel.accent : Theme.panel.primaryText) }
                .accessibilityLabel("Crop Guides")
            Spacer()
            Button { autoCrop() } label: { circle("crop.rotate") }
                .disabled(locked)
                .accessibilityLabel("Auto crop")
                .accessibilityIdentifier("menu.tool.crop.auto")
            Spacer()
            Button { toggleSplit() } label: { circle("scissors", tint: staged.splits[page] == nil ? Theme.panel.primaryText : Theme.panel.accent) }
                .disabled(locked)
                .accessibilityLabel("Split")
                .accessibilityIdentifier("menu.tool.crop.split")
            Spacer()
            Button { staged.reset(page: page) } label: { circle("xmark.circle", tint: Theme.status.destructive) }
                .disabled(locked)
                .accessibilityLabel("Reset")
                .accessibilityIdentifier("menu.tool.crop.reset")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func circle(_ symbol: String, tint: Color = Theme.panel.primaryText) -> some View {
        Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
            .frame(width: 44, height: 44).background(Theme.panel.control, in: Circle())
    }

    private var sensitivitySlider: some View {
        Slider(value: $sensitivity, in: 0.05...1)
            .frame(width: 260)
            .rotationEffect(.degrees(-90))
            .frame(width: 44, height: 260)
            .accessibilityLabel("Sensitivity")
    }

    @ViewBuilder
    private func pageArea(_ reader: ReaderModel, in size: CGSize) -> some View {
        let aspect = reader.renderer?.pageAspect(of: page) ?? 0.77
        let available = CGSize(width: max(1, size.width - 80), height: max(1, size.height - 16))
        let fit = available.fittingPage(aspect: aspect)
        ZStack {
            Rectangle().fill(Theme.page.paper)
            if let image { Image(uiImage: image).resizable().rotationEffect(.degrees(angle(page))) }
            CropOverlay(rect: crop(page)).allowsHitTesting(false)
            if showGuides || turning {
                CropGuides(rect: crop(page), canvas: size, grid: turning).allowsHitTesting(false)
            }
            if let split = staged.splits[page] { SplitOverlay(split: split).allowsHitTesting(false) }
        }
        .frame(width: fit.width, height: fit.height)
        .clipped()
        .contentShape(Rectangle())
        .allowsHitTesting(!locked && image != nil)
        .gesture(MagnifyGesture().onChanged { value in
            let original = zoomStart ?? crop(page)
            zoomStart = original
            staged.zoom(page: page, from: original, factor: 1 + (value.magnification - 1) * sensitivity)
        }.onEnded { _ in zoomStart = nil })
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in drag(value, in: fit) }.onEnded { _ in dragStart = nil; draggingSplit = false })
        .position(x: size.width / 2, y: size.height / 2)
    }

    private func drag(_ value: DragGesture.Value, in size: CGSize) {
        if dragStart == nil, !draggingSplit, let split = staged.splits[page],
           abs(value.startLocation.y - split * size.height) < CropHandle.grab {
            draggingSplit = true
        }
        if draggingSplit {
            let range = PageAdjustments.splitRange
            staged.splits[page] = min(range.upperBound, max(range.lowerBound, (value.startLocation.y + value.translation.height * sensitivity) / size.height))
            return
        }
        if dragStart == nil {
            let rect = crop(page)
            let frame = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
            guard let handle = CropHandle.hit(value.startLocation, in: frame) else { return }
            dragStart = (rect, handle)
        }
        guard let start = dragStart else { return }
        let delta = CGSize(width: value.translation.width * sensitivity / size.width, height: value.translation.height * sensitivity / size.height)
        staged.crops[page] = start.handle.apply(delta, to: start.rect)
    }

    private func loadImage(_ reader: ReaderModel) async {
        guard let score = reader.score as Score?, let renderer = reader.renderer else { return }
        let pixels = CGSize(width: 1500, height: (1500 / renderer.pageAspect(of: page)).rounded())
        let requested = page
        let loaded = await ThumbnailCache.shared.thumbnail(
            for: app.store.pdfSource(for: score), key: "\(score.sha256)-p\(page)", size: pixels, page: page)
        guard requested == page, !Task.isCancelled else { return }
        image = loaded
        if !locked { autoCrop() }
    }

    private func move(_ delta: Int, _ reader: ReaderModel) {
        reader.setAdjustments(staged)
        image = nil
        page += delta
        locked = staged.isCropped(page)
        showRotation = false
        turning = false
        zoomStart = nil
        dragStart = nil
        draggingSplit = false
    }

    private func handleKey(_ key: KeyPress) -> KeyPress.Result {
        guard !locked, !batchRunning, image != nil, !key.modifiers.contains(.command) else { return .ignored }
        let speed = key.modifiers.contains(.shift) ? 5.0 : 1.0
        let rect = crop(page)
        switch key.key {
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let dx = key.key == .leftArrow ? 1 : key.key == .rightArrow ? -1 : 0
            let dy = key.key == .upArrow ? 1 : key.key == .downArrow ? -1 : 0
            staged.crops[page] = PageCrop.normalised(rect.offsetBy(dx: Double(dx) * speed / 1000, dy: Double(dy) * speed / 1000))
        case "[", "]", "{", "}":
            let step = (key.key == "[" || key.key == "{") ? -speed : speed
            if key.modifiers.contains(.option) {
                staged.setAngle(angle(page) + step * 0.05, page: page)
            } else {
                staged.zoom(page: page, from: rect, factor: 1 + step * 0.01)
            }
        default: return .ignored
        }
        return .handled
    }

    private func autoCrop() {
        guard let image, let found = CropDetector.contentRect(of: image.turned(degrees: angle(page)), sensitivity: 0.5) else { return }
        staged.crops[page] = found
    }

    private func deskew() {
        guard let image, let correction = SkewDetector.correction(for: image) else { return }
        staged.angles[page] = abs(correction) < 0.001 ? nil : correction
    }

    private func toggleSplit() {
        staged.splits[page] = staged.splits[page] == nil ? 0.5 : nil
    }

    private func autoCropAll(_ reader: ReaderModel) async {
        guard let renderer = reader.renderer else { return }
        batchRunning = true
        defer { batchRunning = false }
        let score = reader.score, source = app.store.pdfSource(for: score)
        for index in 0..<reader.physicalPageCount where !staged.isCropped(index) {
            let pixels = CGSize(width: 1500, height: (1500 / renderer.pageAspect(of: index)).rounded())
            guard let rendered = await ThumbnailCache.shared.thumbnail(
                for: source, key: "\(score.sha256)-p\(index)", size: pixels, page: index),
                let found = CropDetector.contentRect(of: rendered, sensitivity: 0.5) else { continue }
            staged.crops[index] = found
        }
        reader.setAdjustments(staged)
        locked = staged.isCropped(page)
    }
}

enum CropHandle {
    case move
    case edges(left: Bool, right: Bool, top: Bool, bottom: Bool)

    static let grab: CGFloat = 36

    static func hit(_ point: CGPoint, in frame: CGRect) -> CropHandle? {
        let reach = frame.insetBy(dx: -grab, dy: -grab)
        guard reach.contains(point) else { return nil }
        let left = abs(point.x - frame.minX) < grab, right = abs(point.x - frame.maxX) < grab
        let top = abs(point.y - frame.minY) < grab, bottom = abs(point.y - frame.maxY) < grab
        if left || right || top || bottom {
            return .edges(left: left && !right || (left && right && point.x < frame.midX),
                          right: right && !left || (left && right && point.x >= frame.midX),
                          top: top && !bottom || (top && bottom && point.y < frame.midY),
                          bottom: bottom && !top || (top && bottom && point.y >= frame.midY))
        }
        return frame.contains(point) ? .move : nil
    }

    func apply(_ delta: CGSize, to rect: CGRect) -> CGRect {
        switch self {
        case .move:
            return PageCrop.normalised(rect.offsetBy(dx: delta.width, dy: delta.height))
        case .edges(let left, let right, let top, let bottom):
            var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
            let side = PageCrop.minimumSide
            if left { minX = min(max(0, minX + delta.width), maxX - side) }
            if right { maxX = max(min(1, maxX + delta.width), minX + side) }
            if top { minY = min(max(0, minY + delta.height), maxY - side) }
            if bottom { maxY = max(min(1, maxY + delta.height), minY + side) }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
    }
}

private struct CropOverlay: View {
    let rect: CGRect

    var body: some View {
        GeometryReader { proxy in
            let frame = CGRect(
                x: rect.minX * proxy.size.width, y: rect.minY * proxy.size.height,
                width: rect.width * proxy.size.width, height: rect.height * proxy.size.height)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: proxy.size))
                    path.addRect(frame)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                Rectangle().strokeBorder(Theme.panel.accent, lineWidth: 2)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                ForEach(Array(corners(frame).enumerated()), id: \.offset) { _, point in
                    Circle().fill(Theme.panel.accent).frame(width: 18, height: 18).position(point)
                }
            }
        }
    }

    private func corners(_ frame: CGRect) -> [CGPoint] {
        [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
         CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)]
    }
}

private struct SplitOverlay: View {
    let split: Double

    var body: some View {
        GeometryReader { proxy in
            let y = split * proxy.size.height
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
                .stroke(Theme.panel.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                label("Landscape").position(x: proxy.size.width / 2, y: y / 2)
                label("Portrait").position(x: proxy.size.width / 2, y: (y + proxy.size.height) / 2)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.panel.accent)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(Theme.panel.card.opacity(0.75), in: Capsule())
    }
}

extension UIImage {
    /// The image turned about its centre on white, same size.
    func turned(degrees: Double) -> UIImage {
        guard degrees != 0 else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            context.cgContext.rotate(by: degrees * .pi / 180)
            draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        }
    }
}

private struct CropGuides: View {
    let rect: CGRect
    let canvas: CGSize
    let grid: Bool

    var body: some View {
        Canvas { context, size in
            let frame = CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
                               width: rect.width * size.width, height: rect.height * size.height)
            if grid {
                var lines = Path()
                for fraction in 1..<12 {
                    let x = size.width * CGFloat(fraction) / 12
                    let y = size.height * CGFloat(fraction) / 12
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                    lines.move(to: CGPoint(x: 0, y: y))
                    lines.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(lines, with: .color(.gray), lineWidth: 1)
            } else {
                let ratio = min(canvas.width, canvas.height) / max(1, max(canvas.width, canvas.height))
                for aspect in [ratio, 1 / max(0.01, ratio)] {
                    let guide = frame.size.fittingPage(aspect: aspect)
                    let bounds = CGRect(x: frame.midX - guide.width / 2, y: frame.midY - guide.height / 2,
                                        width: guide.width, height: guide.height)
                    context.stroke(Path(bounds), with: .color(Theme.panel.accent), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
            }
        }
    }
}
