import SwiftUI

/// Full-screen crop editor. Crops are staged per page and only saved by the Crop button, so the
/// X leaves the score untouched. The PDF is never rewritten.
struct CropScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @Environment(\.displayScale) private var displayScale
    @State private var page = 0
    @State private var staged: [Int: CGRect] = [:]
    @State private var image: UIImage?
    @State private var sensitivity = 0.5
    @State private var dragStart: (rect: CGRect, handle: CropHandle)?

    var body: some View {
        if let reader = tabs.active {
            VStack(spacing: 0) {
                header(reader)
                GeometryReader { proxy in
                    ZStack {
                        pageArea(reader, in: proxy.size)
                        sensitivitySlider.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8)
                    }
                }
                footer(reader)
            }
            .background(Theme.panel.card.ignoresSafeArea())
            .onAppear {
                page = reader.currentPage
                staged = reader.crops
            }
            .task(id: page) { await loadImage(reader) }
        }
    }

    private func crop(_ page: Int) -> CGRect { staged[page] ?? PageCrop.full }

    private func header(_ reader: ReaderModel) -> some View {
        HStack(spacing: 14) {
            CircleIconButton(symbol: "xmark", label: "Cancel", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
            Text("\(reader.title), p. \(page + 1) of \(reader.pageCount)")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                .lineLimit(1)
            Spacer()
            CircleIconButton(symbol: "chevron.left", label: "Previous page", tint: Theme.panel.accent) { page -= 1 }
                .opacity(page > 0 ? 1 : 0.4).disabled(page == 0)
            CircleIconButton(symbol: "chevron.right", label: "Next page", tint: Theme.panel.accent) { page += 1 }
                .opacity(page + 1 < reader.pageCount ? 1 : 0.4).disabled(page + 1 >= reader.pageCount)
            PillTextButton(title: "Crop", isProminent: true) {
                reader.setCrops(staged)
                shell.dismissPanel()
            }
            .accessibilityIdentifier("menu.tool.crop.apply")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
    }

    private func footer(_ reader: ReaderModel) -> some View {
        HStack(spacing: 40) {
            Menu {
                Button("Crop All Pages Automatically\u{2026}", systemImage: "wand.and.stars") { Task { await autoCropAll(reader) } }
                Button("Crop All Pages Like This\u{2026}", systemImage: "crop") {
                    for index in 0..<reader.pageCount { staged[index] = crop(page) }
                }
            } label: {
                circle("square.grid.2x2")
            }
            .accessibilityLabel("All pages")
            Button { autoCrop() } label: { circle("crop.rotate") }
                .accessibilityLabel("Auto crop")
                .accessibilityIdentifier("menu.tool.crop.auto")
            Button { staged[page] = nil } label: { circle("xmark.circle", tint: Theme.status.destructive) }
                .accessibilityLabel("Reset")
                .accessibilityIdentifier("menu.tool.crop.reset")
        }
        .buttonStyle(.plain)
        .padding(.vertical, 14)
    }

    private func circle(_ symbol: String, tint: Color = Theme.panel.primaryText) -> some View {
        Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(tint)
            .frame(width: 44, height: 44).background(Theme.panel.control, in: Circle())
    }

    private var sensitivitySlider: some View {
        Slider(value: $sensitivity, in: 0...1) { editing in if !editing { autoCrop() } }
            .frame(width: 260)
            .rotationEffect(.degrees(-90))
            .frame(width: 44, height: 260)
            .accessibilityLabel("Sensitivity")
    }

    @ViewBuilder
    private func pageArea(_ reader: ReaderModel, in size: CGSize) -> some View {
        let aspect = reader.renderer?.pageAspect(of: page) ?? 0.77
        let fit = fitted(aspect: aspect, in: size)
        ZStack {
            Rectangle().fill(Theme.page.paper)
            if let image { Image(uiImage: image).resizable() }
            CropOverlay(rect: crop(page)).allowsHitTesting(false)
        }
        .frame(width: fit.width, height: fit.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in drag(value, in: fit) }.onEnded { _ in dragStart = nil })
        .position(x: size.width / 2, y: size.height / 2)
    }

    private func fitted(aspect: CGFloat, in size: CGSize) -> CGSize {
        let available = CGSize(width: max(1, size.width - 80), height: max(1, size.height - 16))
        let width = min(available.width, available.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    private func drag(_ value: DragGesture.Value, in size: CGSize) {
        if dragStart == nil {
            let rect = crop(page)
            let frame = CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: rect.width * size.width, height: rect.height * size.height)
            guard let handle = CropHandle.hit(value.startLocation, in: frame) else { return }
            dragStart = (rect, handle)
        }
        guard let start = dragStart else { return }
        let delta = CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height)
        staged[page] = start.handle.apply(delta, to: start.rect)
    }

    private func loadImage(_ reader: ReaderModel) async {
        guard let score = reader.score as Score?, let renderer = reader.renderer else { return }
        let pixels = CGSize(width: 1500, height: (1500 / renderer.pageAspect(of: page)).rounded())
        image = await ThumbnailCache.shared.thumbnail(
            for: app.store.fileURL(for: score), key: "\(score.sha256)-p\(page)", size: pixels, page: page)
    }

    private func autoCrop() {
        guard let image, let found = CropDetector.contentRect(of: image, sensitivity: sensitivity) else { return }
        staged[page] = found
    }

    private func autoCropAll(_ reader: ReaderModel) async {
        guard let renderer = reader.renderer else { return }
        let score = reader.score, url = app.store.fileURL(for: score)
        for index in 0..<reader.pageCount {
            let pixels = CGSize(width: 1500, height: (1500 / renderer.pageAspect(of: index)).rounded())
            guard let rendered = await ThumbnailCache.shared.thumbnail(
                for: url, key: "\(score.sha256)-p\(index)", size: pixels, page: index),
                let found = CropDetector.contentRect(of: rendered, sensitivity: sensitivity) else { continue }
            staged[index] = found
        }
    }
}

enum CropHandle {
    case move
    case edges(left: Bool, right: Bool, top: Bool, bottom: Bool)

    private static let grab: CGFloat = 36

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
