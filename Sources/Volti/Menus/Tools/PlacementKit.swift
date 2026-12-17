import SwiftUI

/// Header shared by the full-screen Links and Buttons editors: X, a title menu, + and Save.
struct PlacementHeader: View {
    let title: String
    let about: String
    let canAdd: Bool
    var horizontalInset: CGFloat = 16
    let add: () -> Void
    let save: () -> Void
    @Environment(ShellModel.self) private var shell
    @State private var showsAbout = false

    // Both editors use the dark panel. The disabled plain button draws its
    // 17% gray control at half opacity over this backing, yielding 35% gray.
    private let disabledFill = Color(white: 0.53)

    var body: some View {
        HStack(spacing: 12) {
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
            Menu {
                Button("About…") { showsAbout = true }
            } label: {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Image(systemName: "chevron.down.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                }
                .foregroundStyle(Theme.panel.primaryText)
            }
            .accessibilityIdentifier("menu.tool.title")
            Spacer()
            CircleIconButton(symbol: "plus", label: "Add another", tint: canAdd ? .white : Theme.panel.disabledLabel,
                             fill: canAdd ? Theme.panel.accent : Theme.panel.control, action: add)
                .disabled(!canAdd)
                .background(canAdd ? Color.clear : disabledFill, in: Circle())
                .accessibilityIdentifier("menu.tool.add")
            PillTextButton(title: "Save", isEnabled: canAdd, isProminent: true, disabledFill: disabledFill, action: save)
                .disabled(!canAdd)
                .accessibilityIdentifier("menu.tool.save")
        }
        .padding(.horizontal, horizontalInset).padding(.bottom, 8)
        .alert(title, isPresented: $showsAbout) { Button("OK", role: .cancel) {} } message: { Text(about) }
    }
}

enum PlacementLensGeometry {
    static let diameter: CGFloat = 70
    static let magnification: CGFloat = 4 / 3
    static let lift = diameter + 1

    // The lens tracks across the whole editor, including the gap between cards.
    static func center(at touch: CGPoint, viewportWidth: CGFloat) -> CGPoint {
        let travel = 1 - diameter / max(diameter, viewportWidth)
        return CGPoint(x: (diameter / 2 - 1 + touch.x * travel).rounded(), y: touch.y - lift)
    }

    static func showsLens(showsSeek: Bool, start: CGPoint, translation: CGSize,
                          marker: CGPoint?, diameter: CGFloat) -> Bool {
        guard showsSeek, translation == .zero else { return true }
        guard let marker else { return false }
        return hypot(start.x - marker.x, start.y - marker.y) <= diameter / 2
    }
}

private enum PlacementMetrics {
    static let cardAspect: CGFloat = 470 / 614
    // In portrait the strip center is 24 pt below the paper, at y = 1026.
    static let stripHeight: CGFloat = 44
    static let gap: CGFloat = 2
    static let centerOffset: CGFloat = 15.5
    static let clearance = stripHeight + gap + 2 * centerOffset
}

extension ReaderModel {
    func linkSources(on page: Int) -> [CGPoint] {
        links.compactMap { $0.fromPage == page ? CGPoint(x: $0.fromX, y: $0.fromY) : nil }
    }

    func buttonCenters(on page: Int) -> [CGPoint] {
        buttons.compactMap { $0.page == page ? CGPoint(x: $0.x, y: $0.y) : nil }
    }
}

/// Passive rings in original paper coordinates, shared by placement and cropping.
struct PlacementMarkers: View {
    let points: [CGPoint]
    let size: CGSize
    let diameter: CGFloat
    var usesLightFill = false
    var scale: CGFloat = 1

    var body: some View {
        ForEach(points.indices, id: \.self) { index in
            Circle().fill(usesLightFill ? Color.white.opacity(0.35) : Color.black.opacity(0.09))
                .overlay(Circle().stroke(.gray.opacity(0.6), lineWidth: scale))
                .frame(width: diameter * scale, height: diameter * scale)
                .position(x: points[index].x * size.width, y: points[index].y * size.height)
        }
    }
}

/// Tap or drag to place a dot. Links also support page swipes and a seek strip.
struct PlacementPage<Trailing: View>: View {
    @Environment(LibraryModel.self) private var library
    let reader: ReaderModel
    @Binding var page: Int
    @Binding var point: CGPoint?
    let colour: Color
    let existing: [CGPoint]
    let showsSeek: Bool
    let trailing: (CGSize) -> Trailing
    private var linkPreference = LinkSizePreference()
    @GestureState private var lensTouch: CGPoint?
    @State private var seekStart: Int?

    init(reader: ReaderModel, page: Binding<Int>, point: Binding<CGPoint?>, colour: Color, existing: [CGPoint],
         showsSeek: Bool = true, @ViewBuilder trailing: @escaping (CGSize) -> Trailing) {
        self.reader = reader
        _page = page
        _point = point
        self.colour = colour
        self.existing = existing
        self.showsSeek = showsSeek
        self.trailing = trailing
    }


    var body: some View {
        GeometryReader { proxy in
            let aspect = reader.renderer?.pageAspect(of: page) ?? 0.77
            let hasTrailing = Trailing.self != EmptyView.self
            let columnWidth = hasTrailing ? (proxy.size.width - 27) / 2 : proxy.size.width
            let available = CGSize(width: columnWidth, height: proxy.size.height - (showsSeek ? PlacementMetrics.clearance : 70))
            let cardSize = available.fittingPage(aspect: hasTrailing ? 612.0 / 800 : PlacementMetrics.cardAspect)
            let strip = showsSeek ? LinkPageStrip(pages: reader.score.documentRange, page: page, width: columnWidth) : nil
            // Links supplies one column with three 28 pt gutters across the editor.
            // Buttons supplies both columns with just the two outside gutters.
            let gutter: CGFloat = 28
            let viewportWidth = (showsSeek ? 2 * proxy.size.width + gutter : proxy.size.width) + 2 * gutter
            HStack(spacing: 27) {
                VStack(spacing: PlacementMetrics.gap) {
                    card(cardSize, pageSize: cardSize.fittingPage(aspect: aspect),
                         strip: strip, viewportWidth: viewportWidth)
                    if let strip { seekStrip(strip) }
                }
                if hasTrailing { trailing(cardSize) }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2 + (showsSeek ? PlacementMetrics.centerOffset : 11))
        }
    }

    private func card(_ cardSize: CGSize, pageSize fit: CGSize, strip: LinkPageStrip?, viewportWidth: CGFloat) -> some View {
        let diameter = linkPreference.selection.placementDiameter
        let marker = point.map { CGPoint(x: $0.x * fit.width, y: $0.y * fit.height) }
        func swipe(_ value: DragGesture.Value) -> Int? {
            guard showsSeek else { return nil }
            return LinkPageStrip.swipeStep(start: value.startLocation, translation: value.translation,
                                           marker: marker, diameter: diameter)
        }
        return GeometryReader { proxy in
            let originX = proxy.frame(in: .global).minX
            // Draw the same symbol twice so holding a touch never starts another
            // thumbnail or saved-annotation request. Allow overflow above and beside the page.
            let margin = PlacementLensGeometry.diameter
            let top = PlacementLensGeometry.lift + margin / 2
            Canvas { context, _ in
                guard let sheet = context.resolveSymbol(id: 0) else { return }
                context.translateBy(x: margin, y: top)
                let origin = CGPoint(x: -diameter / 2, y: -diameter / 2)
                context.draw(sheet, at: origin, anchor: .topLeading)
                guard let touch = lensTouch else { return }
                var center = PlacementLensGeometry.center(at: CGPoint(x: originX + touch.x, y: touch.y),
                                                          viewportWidth: viewportWidth)
                center.x -= originX
                drawLens(in: &context, center: center, touch: touch, sheet: sheet, origin: origin)
            } symbols: {
                surface(cardSize, fit: fit, marker: marker, diameter: diameter).tag(0)
            }
            .padding(.horizontal, -margin)
            .padding(.top, -top)
            .padding(.bottom, -diameter / 2)
        }
        .frame(width: cardSize.width, height: cardSize.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($lensTouch) { value, touch, _ in
                let preview = PlacementLensGeometry.showsLens(showsSeek: showsSeek, start: value.startLocation,
                                                              translation: value.translation, marker: marker, diameter: diameter)
                touch = preview && swipe(value) == nil ? value.location : nil
            }
            .onEnded { value in
                if let strip, let step = swipe(value) {
                    strip.seek(to: page + step, page: &page, point: &point)
                } else if fit.width > 0, fit.height > 0 {
                    point = CGPoint(x: min(1, max(0, value.location.x / fit.width)),
                                    y: min(1, max(0, value.location.y / fit.height)))
                }
            })
    }

    private func surface(_ cardSize: CGSize, fit: CGSize, marker: CGPoint?, diameter: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Theme.page.paper
            if reader.score.documentRange.contains(page), let document = library.document(for: reader.score) {
                PageThumbnail(score: document, page: page, size: fit, originalPage: true, showsAnnotations: true)
            }
            PlacementMarkers(points: existing, size: fit, diameter: diameter,
                             usesLightFill: !showsSeek)
        }
        .frame(width: cardSize.width, height: cardSize.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            if let marker {
                Circle().fill(colour.opacity(0.3))
                    .overlay(Circle().strokeBorder(.black.opacity(0.3), lineWidth: 0.5))
                    .frame(width: diameter, height: diameter)
                    .position(marker)
            }
        }
        .padding(diameter / 2)
    }

    private func drawLens(in context: inout GraphicsContext, center: CGPoint, touch: CGPoint,
                          sheet: GraphicsContext.ResolvedSymbol, origin: CGPoint) {
        let diameter = PlacementLensGeometry.diameter, radius = diameter / 2
        let zoom = PlacementLensGeometry.magnification
        let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: diameter, height: diameter)
        let circle = Path(ellipseIn: bounds)
        context.fill(circle, with: .color(Theme.panel.editorBackground))
        var sample = context
        sample.clip(to: circle)
        sample.translateBy(x: center.x, y: center.y)
        sample.scaleBy(x: zoom, y: zoom)
        sample.draw(sheet, at: CGPoint(x: origin.x - touch.x, y: origin.y - touch.y), anchor: .topLeading)
        let shade = Gradient(colors: [.black.opacity(0.15), .black.opacity(0.055), .clear])
        context.fill(circle, with: .linearGradient(shade, startPoint: CGPoint(x: center.x, y: bounds.minY),
                                                  endPoint: CGPoint(x: center.x, y: bounds.maxY)))
        let rim = Gradient(colors: [.clear, .black.opacity(0.36)])
        context.fill(circle, with: .radialGradient(rim, center: center, startRadius: radius - 3, endRadius: radius))
    }

    private func seekStrip(_ strip: LinkPageStrip) -> some View {
        let pages = reader.score.documentRange
        func seek(_ value: DragGesture.Value) {
            if let target = strip.destination(at: value.location.x, start: seekStart ?? page,
                                              translation: value.translation.width) {
                strip.seek(to: target, page: &page, point: &point)
            }
        }
        return HStack(spacing: 0) {
            ForEach(strip.visible, id: \.self) { index in
                let diameter: CGFloat = index == page ? 27 : 4
                Circle().fill(.white)
                    .frame(width: diameter, height: diameter)
                    .frame(width: strip.pitch, height: PlacementMetrics.stripHeight)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            if seekStart == nil { seekStart = page }
            if abs(value.translation.width) > 12 { seek(value) }
        }.onEnded { value in
            seek(value)
            seekStart = nil
        })
        .accessibilityLabel("Page \(page - pages.lowerBound + 1) of \(pages.count)")
        .accessibilityIdentifier("menu.tool.seek")
    }
}

extension PlacementPage where Trailing == EmptyView {
    init(reader: ReaderModel, page: Binding<Int>, point: Binding<CGPoint?>, colour: Color, existing: [CGPoint]) {
        self.init(reader: reader, page: page, point: point, colour: colour, existing: existing, showsSeek: true) { _ in EmptyView() }
    }
}
