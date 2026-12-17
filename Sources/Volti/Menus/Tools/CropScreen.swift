import SwiftUI

struct CropScreen: View {
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        if let reader = tabs.active, let renderer = reader.renderer {
            CropEditor(reader: reader, renderer: renderer)
                .id(reader.id)
        }
    }
}

/// Arrows commit the outgoing page. X discards just the current draft.
/// Split positions are independent of crops and are never edited here.
private struct CropEditor: View {
    let reader: ReaderModel
    let renderer: PageRenderer
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var page: Int
    @State private var baseline: PageAdjustments
    @State private var staged: PageAdjustments
    @State private var locked: Bool
    @State private var image: UIImage?
    @State private var speed: CGFloat = 1
    @State private var showGuides = false
    @AppStorage("crop.showRotation") private var showRotation = false
    @State private var turning = false
    @State private var pending: Batch?
    @State private var batchRunning = false

    private enum Batch: String {
        case automatic = "Crop All Pages Automatically"
        case copy = "Crop All Pages Like This"
        case clear = "Uncrop All Pages"
    }

    init(reader: ReaderModel, renderer: PageRenderer) {
        self.reader = reader
        self.renderer = renderer
        let index = reader.physicalPage
        let adjustments = reader.adjustments
        _page = State(initialValue: index)
        _baseline = State(initialValue: adjustments)
        _staged = State(initialValue: adjustments)
        _locked = State(initialValue: adjustments.isCropped(index))
    }

    private let automaticSymbol = "arrow.up.left.and.arrow.down.right"
    private var angle: Double { staged.angles[page] ?? 0 }
    private var aspect: CGFloat { renderer.pageAspect(of: page) }

    var body: some View {
        GeometryReader { proxy in
            let layout = CropViewport(screen: proxy.size)
            let region = staged.crops[page] ?? layout.reset(aspect: aspect)
            ZStack {
                Theme.panel.editorBackground
                if let image {
                    paper(image, layout: layout, region: region)
                    if showGuides {
                        CropGuides(divider: layout.landscapeHeight)
                            .frame(width: layout.window.width, height: layout.window.height)
                            .position(x: layout.window.midX, y: layout.window.midY)
                            .allowsHitTesting(false)
                    }
                    if showRotation && !locked {
                        CropRuler(angle: angle, guides: showGuides, turning: $turning) { staged.setAngle($0, page: page) }
                            .frame(width: max(1, layout.window.width - 40), height: 44)
                            .position(x: layout.window.midX, y: layout.window.maxY - 42)
                    }
                }
                CropSpeedSlider(speed: $speed)
                    .frame(width: 44, height: min(400, layout.window.height))
                    .position(x: 22, y: layout.window.midY)
                VStack(spacing: 0) {
                    header.padding(.top, 32)
                    Spacer()
                    footer(layout).padding(.bottom, 25)
                }
                if batchRunning { ProgressView("Cropping Pages").padding().background(.regularMaterial, in: Capsule()) }
            }
            .disabled(batchRunning)
            .background {
                KeyCaptureView(isActive: true, commands: Self.cropCommands) { key in
                    let current = staged.crops[page] ?? layout.reset(aspect: aspect)
                    handleKey(key, region: current, window: layout.window.size)
                }
                .frame(width: 0, height: 0)
            }
            .task(id: page) { [page] in await load(page, layout: layout) }
            .task(id: batchRunning) { if batchRunning { await autoCropAll(layout) } }
        }
        .ignoresSafeArea()
    }

    private var documentTitle: String {
        library.score(id: reader.score.documentID)?.title ?? reader.title
    }

    private var header: some View {
        HStack(spacing: 12) {
            CircleIconButton(symbol: "xmark", label: "Cancel", fill: .white.opacity(0.12), action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
            Text("\(documentTitle), p. \(page + 1) of \(renderer.physicalCount)")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
            arrow(-1)
            arrow(1)
            Button {
                if locked {
                    staged.uncrop(page)
                    commit()
                } else if commit() {
                    shell.dismissPanel()
                }
            } label: {
                Text(locked ? "Uncrop" : "Crop")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: locked ? 90 : 70, height: 44)
                    .background(locked ? Theme.status.destructive : Theme.accent.utility, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
            }
            .buttonStyle(.plain)
            .disabled(image == nil)
            .accessibilityIdentifier(locked ? "menu.tool.crop.uncrop" : "menu.tool.crop.apply")
        }
        .padding(.horizontal, 10)
    }

    private func arrow(_ delta: Int) -> some View {
        let enabled = (0..<renderer.physicalCount).contains(page + delta)
        return CircleIconButton(symbol: delta < 0 ? "chevron.left" : "chevron.right",
                                label: delta < 0 ? "Previous page" : "Next page",
                                tint: enabled ? .white : .white.opacity(0.4),
                                fill: enabled ? Theme.accent.utility : .white.opacity(0.25)) {
            guard (0..<renderer.physicalCount).contains(page + delta) else { return }
            guard commit() else { return }
            image = nil
            page += delta
            locked = staged.isCropped(page)
            turning = false
        }
        .disabled(!enabled)
    }

    private func footer(_ layout: CropViewport) -> some View {
        HStack(spacing: 0) {
            Menu {
                if locked {
                    Button(Batch.clear.rawValue + "…", role: .destructive) { pending = .clear }
                }
                Button(Batch.automatic.rawValue + "…", systemImage: automaticSymbol) { pending = .automatic }
                if !locked {
                    Button(Batch.copy.rawValue + "…", systemImage: "crop") { pending = .copy }
                }
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(Theme.panel.controlOutline))
            }
            .menuOrder(.fixed)
            .accessibilityLabel("All pages")
            .background {
                let request = pending ?? .automatic
                PanelPrompt(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            title: request.rawValue, message: "Are you sure? This action cannot be undone.",
                            action: request == .clear ? "Uncrop" : "Crop", destructive: true) { _ in
                    switch request {
                    case .automatic: batchRunning = true
                    case .copy:
                        staged.copyCrop(from: page, count: renderer.physicalCount)
                        commit()
                    case .clear:
                        staged.uncropAll()
                        commit()
                    }
                }
            }
            .frame(maxWidth: .infinity)
            control("arrow.up.left.and.arrow.down.right.rectangle", "Auto crop", "auto", iconSize: 20) {
                if let image { fit(image, page: page, layout: layout, adjustments: &staged) }
            }
            .rotationEffect(.degrees(90))
            control("crop.rotate", "Rotate", "rotate") { showRotation.toggle() }
            control("square.split.1x2", "Crop Guides", "guides", availableWhenLocked: true) { showGuides.toggle() }
            control("xmark.circle", "Reset", "reset", tint: Theme.status.destructive) { staged.uncrop(page) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, min(65, layout.window.width * 0.08))
        .disabled(image == nil)
    }

    private func control(_ symbol: String, _ label: String, _ id: String, tint: Color = .white,
                         iconSize: CGFloat = 22, availableWhenLocked: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let active = !locked || availableWhenLocked
        return CircleIconButton(symbol: symbol, label: label, iconSize: iconSize, tint: active ? tint : .white.opacity(0.25),
                                fill: .white.opacity(0.12), action: action)
            .disabled(!active)
            .accessibilityIdentifier("menu.tool.crop.\(id)")
            .frame(maxWidth: .infinity)
    }

    private func paper(_ image: UIImage, layout: CropViewport, region: CGRect) -> some View {
        let frame = PageFrame(physical: page, region: region, angle: angle, aspect: aspect, isSplit: false)
        let window = layout.window
        return CropPaper(reader: reader, renderer: renderer, image: image, window: window, frame: frame, locked: locked, grid: turning)
            .overlay {
                if !locked && !batchRunning {
                    CropSurface(staged: $staged, page: page, layout: layout, aspect: frame.aspect, speed: speed)
                        .id(page)
                }
            }
    }

    private static let cropCommands: [KeyBinding] = {
        let arrows = [KeyBinding.arrowLeft, .arrowRight, .arrowUp, .arrowDown].map(\.input)
        let modifiers: [UIKeyModifierFlags] = [[], .shift, .alternate, [.alternate, .shift]]
        return modifiers.flatMap { flags in
            (arrows + ["[", "]"]).map { KeyBinding($0, flags: flags) }
        }
    }()

    private func handleKey(_ key: KeyBinding, region: CGRect, window: CGSize) {
        guard !locked, !batchRunning, image != nil, pending == nil else { return }
        let fast = key.modifierFlags.contains(.shift)
        switch key.input {
        case KeyBinding.arrowLeft.input, KeyBinding.arrowRight.input, KeyBinding.arrowUp.input, KeyBinding.arrowDown.input:
            let distance: CGFloat = fast ? 8 : 1.5
            let offset = CGSize(width: key.input == KeyBinding.arrowLeft.input ? -distance : key.input == KeyBinding.arrowRight.input ? distance : 0,
                                height: key.input == KeyBinding.arrowUp.input ? -distance : key.input == KeyBinding.arrowDown.input ? distance : 0)
            staged.crops[page] = PageCrop.moved(region, by: offset, in: window)
        case "[", "]", "{", "}":
            let forward = key.input == "]" || key.input == "}"
            if key.modifierFlags.contains(.alternate) {
                staged.setAngle(angle + (forward ? 0.14 : -0.14), page: page)
            } else {
                let factor: CGFloat = fast ? 1.03 : 1.005
                staged.zoom(page: page, from: region, factor: forward ? factor : 1 / factor)
            }
        default: break
        }
    }

    private func load(_ requested: Int, layout: CropViewport) async {
        guard !Task.isCancelled, let loaded = await renderer.originalPageImage(physical: requested, width: 1800, scope: .document),
              requested == page, !Task.isCancelled else { return }
        image = loaded
        if !locked { fit(loaded, page: requested, layout: layout, adjustments: &staged) }
    }

    private func fit(_ image: UIImage, page: Int, layout: CropViewport, adjustments: inout PageAdjustments) {
        let rotated = image.turned(degrees: adjustments.angles[page] ?? 0)
        guard let content = CropDetector.contentRect(of: rotated) else { return }
        adjustments.crops[page] = layout.automatic(content: content, aspect: renderer.pageAspect(of: page))
    }

    @discardableResult
    private func commit() -> Bool {
        guard staged == baseline || reader.commit(.crop(from: baseline, to: staged, scope: .document)) else { return false }
        baseline = reader.adjustments
        staged = baseline
        locked = staged.isCropped(page)
        return true
    }

    private func autoCropAll(_ layout: CropViewport) async {
        defer { batchRunning = false }
        // Start with committed pages so a draft on the current page is not mistaken for a lock.
        var result = baseline
        for index in 0..<renderer.physicalCount where !result.isCropped(index) {
            guard !Task.isCancelled else { return }
            if let rendered = await renderer.originalPageImage(physical: index, width: 1800, scope: .document) {
                fit(rendered, page: index, layout: layout, adjustments: &result)
            }
        }
        guard !Task.isCancelled else { return }
        staged = result
        commit()
    }
}

/// Direct pinches need the distance between fingers, which MagnifyGesture
/// doesn't report. Trackpad pinches already provide a relative scale.
private struct CropSurface: UIViewRepresentable {
    @Binding var staged: PageAdjustments
    let page: Int
    let layout: CropViewport
    let aspect: CGFloat
    let speed: CGFloat

    func makeUIView(context: Context) -> Surface {
        let view = Surface(owner: self)
        view.isMultipleTouchEnabled = true
        let pinch = UIPinchGestureRecognizer(target: view, action: #selector(Surface.trackpadPinched(_:)))
        pinch.allowedTouchTypes = [UITouch.TouchType.indirect, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        view.addGestureRecognizer(pinch)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { view.owner = self }

    final class Surface: UIView {
        var owner: CropSurface

        init(owner: CropSurface) {
            self.owner = owner
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        private var active: Set<UITouch> = []
        private var start = CGRect.zero
        private var pan: CGPoint?
        private var pinch: CropPinch?

        private var region: CGRect { owner.staged.crops[owner.page] ?? owner.layout.reset(aspect: owner.aspect) }

        private var span: CGFloat {
            let points = active.map { $0.location(in: self) }
            return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            active.formUnion(touches)
            start = region
            pan = active.count == 1 ? active.first?.location(in: self) : nil
            pinch = active.count == 2 ? CropPinch(start: span) : nil
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let pan, let point = active.first?.location(in: self) {
                let dx = point.x - pan.x, dy = point.y - pan.y
                guard hypot(dx, dy) >= 1 else { return }
                let offset = CGSize(width: dx * owner.speed, height: dy * owner.speed)
                owner.staged.crops[owner.page] = PageCrop.moved(start, by: offset, in: owner.layout.window.size)
            } else { updatePinch() }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            updatePinch()
            release(touches)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }

        private func release(_ touches: Set<UITouch>) {
            // Never reinterpret a remaining pinch finger as an ongoing pan.
            active.subtract(touches)
            pan = nil
            pinch = nil
        }

        private func updatePinch() {
            if active.count == 2, let scale = pinch?.scale(at: span) { zoom(scale) }
        }

        @objc func trackpadPinched(_ gesture: UIPinchGestureRecognizer) {
            guard active.isEmpty else { return }
            if gesture.state == .began { start = region }
            if [.began, .changed, .ended].contains(gesture.state) { zoom(gesture.scale) }
        }

        private func zoom(_ factor: CGFloat) {
            let anchor = owner.layout.pinchAnchor(in: start, aspect: owner.aspect)
            owner.staged.zoom(page: owner.page, from: start, factor: 1 + (factor - 1) * owner.speed, anchor: anchor)
        }
    }
}

/// Draw in screen space so a large drag or zoom never creates a page-sized backing store.
private struct CropPaper: View {
    let reader: ReaderModel
    let renderer: PageRenderer
    let image: UIImage
    let window: CGRect
    let frame: PageFrame
    let locked: Bool
    let grid: Bool
    @Environment(\.displayScale) private var displayScale
    @State private var detail: (Request, UIImage)?
    private var linkSize = LinkSizePreference()

    private var markers: [CGPoint] {
        reader.linkSources(on: frame.physical) + reader.buttonCenters(on: frame.physical)
    }

    private struct Request: Equatable {
        let frame: PageFrame
        let size: CGSize
    }

    var body: some View {
        let size = CGSize(width: window.width * displayScale, height: window.height * displayScale)
        let request = Request(frame: frame, size: size)
        let paper = PageCrop.paper(in: window, showing: frame.region)
        Canvas { context, screen in
            let viewport = Path(roundedRect: window, cornerRadius: 4)
            context.fill(viewport, with: .color(locked ? .white : Color(white: 0.925)))
            var sheet = context
            if locked { sheet.clip(to: viewport) }
            let transform = CGAffineTransform(translationX: paper.midX, y: paper.midY)
                .rotated(by: frame.angle * .pi / 180).translatedBy(x: -paper.midX, y: -paper.midY)
            sheet.concatenate(transform)
            // A letter page leaves a narrow blank strip at the foot of the portrait window.
            var backing = paper
            let gap = paper.width / window.width * window.height - paper.height
            if gap > 0, gap < paper.height * 0.02 { backing.size.height += gap }
            var shadow = sheet
            shadow.addFilter(.shadow(color: .black.opacity(0.13), radius: 16))
            shadow.fill(Path(roundedRect: backing, cornerRadius: 4), with: .color(.white))
            sheet.draw(Image(uiImage: image), in: paper)
            if let detail, detail.0 == request {
                var sharp = context
                sharp.clip(to: viewport)
                sharp.clip(to: Path(paper).applying(transform))
                sharp.draw(Image(uiImage: detail.1), in: window)
            }
            if let marks = context.resolveSymbol(id: frame.physical) {
                sheet.draw(marks, in: paper)
            }
            if !locked {
                var outside = context
                outside.clip(to: viewport, options: .inverse)
                outside.fill(Path(CGRect(origin: .zero, size: screen)), with: .color(Theme.panel.editorBackground.opacity(0.748)))
            }
            if grid {
                let pitch = window.width / 30
                var path = Path()
                for x in stride(from: window.minX + pitch, to: window.maxX, by: pitch) {
                    path.move(to: CGPoint(x: x, y: window.minY))
                    path.addLine(to: CGPoint(x: x, y: window.maxY))
                }
                for y in stride(from: window.minY + pitch, to: window.maxY, by: pitch) {
                    path.move(to: CGPoint(x: window.minX, y: y))
                    path.addLine(to: CGPoint(x: window.maxX, y: y))
                }
                context.stroke(path, with: .color(.black.opacity(0.10)), lineWidth: 1)
            }
        } symbols: {
            // Render ink at viewport resolution, independent of pinch zoom.
            // Draw it with the same rotation, clipping and outside dim as the PDF.
            if let storage = reader.storage, let id = reader.annotations?.document.scoreID,
               reader.documentHash == reader.score.sha256 {
                let size = window.size.fittingPage(aspect: frame.aspect)
                SavedPageAnnotations(store: AnnotationStore(dbQueue: storage.dbQueue), scoreID: id,
                                     page: frame.physical, size: size)
                    .frame(width: size.width, height: size.height)
                    .overlay(alignment: .topLeading) {
                        // Locked crops preview the reader's fixed-size markers.
                        PlacementMarkers(points: markers, size: size,
                                         diameter: linkSize.selection.diameter(forPageWidth: size.width),
                                         scale: locked ? size.width / paper.width : 1)
                    }
                    .id(frame.physical)
                    .tag(frame.physical)
            }
        }
        .task(id: request) {
            guard paper.width * displayScale > image.size.width * image.scale else { return }
            // Debounce motion. Show a detailed tile only for this exact page, crop and angle.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled,
                  let rendered = await renderer.cropPreview(frame: frame, size: size, scope: .document),
                  !Task.isCancelled else { return }
            detail = (request, rendered)
        }
    }
}

private struct CropGuides: View {
    let divider: CGFloat
    @State private var labels = true

    var body: some View {
        GeometryReader { proxy in
            Color.black.opacity(0.23).padding(.top, divider)
            Path { path in
                path.move(to: CGPoint(x: 0, y: divider))
                path.addLine(to: CGPoint(x: proxy.size.width, y: divider))
            }
            .stroke(Color(white: 0.1), style: StrokeStyle(lineWidth: 1, dash: [6, 4], dashPhase: 3))
            if labels {
                label("Landscape").offset(y: divider - 37)
                label("Portrait").offset(y: proxy.size.height - 37)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation { labels = false }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            .padding(.horizontal, 10).frame(height: 27)
            .background(.black.opacity(0.65), in: Capsule())
            .shadow(color: .black.opacity(0.3), radius: 6)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 10)
    }
}

private struct CropRuler: View {
    let angle: Double
    let guides: Bool
    @Binding var turning: Bool
    let setAngle: (Double) -> Void
    @State private var start: (angle: Double, x: CGFloat)?
    @GestureState private var dragging = false

    var body: some View {
        Canvas { context, size in
            let marker = CropViewport.rulerMarker(angle: angle, width: size.width)
            let spacing = CropViewport.rulerScale / 10
            let limit = Int(PageAdjustments.maximumAngle * 10)
            for tick in -limit...limit {
                let x = marker + CGFloat(tick) * spacing
                guard x >= 0, x <= size.width else { continue }
                let line = CGRect(x: x - 0.5, y: 4, width: 1, height: size.height - 8)
                context.fill(Path(line), with: .color(.black.opacity(tick.isMultiple(of: 10) ? 0.62 : 0.125)))
            }
            let dot = Path(ellipseIn: CGRect(x: marker - 3, y: size.height / 2 - 3, width: 6, height: 6))
            context.fill(dot, with: .color(.white))
            context.stroke(dot, with: .color(.black), lineWidth: 1)
            context.fill(Path(CGRect(x: size.width / 2 - 1, y: 0, width: 2, height: size.height)), with: .color(.black))
        }
        .background(Color(white: guides ? 0.875 : 0.925), in: RoundedRectangle(cornerRadius: 4))
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture()
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                if start == nil { start = (angle, value.location.x) }
                update(at: value.location.x, settled: false)
            }
            .onEnded { update(at: $0.location.x, settled: true) })
        .onChange(of: dragging) { _, active in
            turning = active
            if !active { start = nil }
        }
        .onDisappear { turning = false }
        .accessibilityElement()
        .accessibilityLabel("Rotation")
        .accessibilityValue("\(angle, specifier: "%.2f")°")
        .accessibilityAdjustableAction { direction in setAngle(angle + (direction == .increment ? 0.14 : -0.14)) }
    }

    private func update(at x: CGFloat, settled: Bool) {
        guard let start else { return }
        setAngle(CropViewport.rulerAngle(from: start.angle, translation: x - start.x, settled: settled))
    }
}

private struct CropSpeedSlider: View {
    @Binding var speed: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let travel = max(1, proxy.size.height - 52)
            VStack(spacing: 4) {
                Image(systemName: "hare.fill").frame(height: 16)
                Capsule().fill(.white.opacity(0.32)).frame(width: 12)
                    .overlay(alignment: .top) {
                        Circle().fill(.white).frame(width: 12, height: 12).offset(y: (1 - speed) * travel)
                    }
                Image(systemName: "tortoise.fill").frame(height: 16)
            }
            .font(.system(size: 13)).foregroundStyle(.white)
            .frame(width: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                speed = min(1, max(0.05, 1 - (value.location.y - 26) / travel))
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Speed Adjustment")
        .accessibilityValue("\(Int(speed * 100))%")
        .accessibilityAdjustableAction { direction in speed = min(1, max(0.05, speed + (direction == .increment ? 0.05 : -0.05))) }
    }
}
