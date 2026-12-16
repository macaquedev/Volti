import SwiftUI

/// Header shared by the full-screen Links and Buttons editors: X, a title menu, + and Save.
struct PlacementHeader: View {
    let title: String
    let about: String
    let canAdd: Bool
    let add: () -> Void
    let save: () -> Void
    @Environment(ShellModel.self) private var shell
    @State private var showsAbout = false

    var body: some View {
        HStack(spacing: 12) {
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
            Menu {
                Button("About\u{2026}", systemImage: "info.circle") { showsAbout = true }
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
                .accessibilityIdentifier("menu.tool.add")
            PillTextButton(title: "Save", isEnabled: canAdd, isProminent: true, action: save)
                .disabled(!canAdd)
                .accessibilityIdentifier("menu.tool.save")
        }
        .padding(.horizontal, 16).padding(.top, 0).padding(.bottom, 8)
        .alert("About \(title)", isPresented: $showsAbout) { Button("OK", role: .cancel) {} } message: { Text(about) }
    }
}

struct PlacedDot: Identifiable {
    let id = UUID()
    let point: CGPoint
    let colour: Color
}

private enum PlacementMetrics {
    static let cardAspect: CGFloat = 0.77
    static let loupe: CGFloat = 130
    static let magnification: CGFloat = 2.5
}

/// One page copy: tap or drag to place a dot (a loupe shows what is under the finger), a three-dot
/// strip below pages by tap or drag.
struct PlacementPage<Trailing: View>: View {
    let reader: ReaderModel
    @Binding var page: Int
    @Binding var point: CGPoint?
    let colour: Color
    let existing: [CGPoint]
    let showsSeek: Bool
    let trailing: (CGSize) -> Trailing
    @State private var isPlacing = false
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
            let cardSize = fitted(aspect: PlacementMetrics.cardAspect, in: CGSize(width: columnWidth, height: proxy.size.height - 70))
            HStack(spacing: 27) {
                VStack(spacing: 14) {
                    card(cardSize, pageSize: fitted(aspect: aspect, in: cardSize))
                    if showsSeek { seekStrip }
                }
                if hasTrailing { trailing(cardSize) }
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2 + (showsSeek ? -35 : 11))
        }
    }

    private func fitted(aspect: CGFloat, in size: CGSize) -> CGSize {
        size.width / size.height > aspect
            ? CGSize(width: size.height * aspect, height: size.height)
            : CGSize(width: size.width, height: size.width / aspect)
    }

    private func card(_ cardSize: CGSize, pageSize fit: CGSize) -> some View {
        let diameter = PageMarker.diameter(forPageWidth: fit.width)
        return ZStack(alignment: .topLeading) {
            Theme.page.paper
            PageThumbnail(score: reader.score, page: page, size: fit)
            ForEach(existing.indices, id: \.self) { index in
                Circle().fill(.white.opacity(0.35)).overlay(Circle().stroke(.gray.opacity(0.6), lineWidth: 1))
                    .frame(width: diameter, height: diameter)
                    .position(x: existing[index].x * fit.width, y: existing[index].y * fit.height)
            }
            if let point {
                Circle().fill(colour.opacity(0.45)).overlay(Circle().stroke(colour.opacity(0.7), lineWidth: 1))
                    .frame(width: diameter, height: diameter)
                    .position(x: point.x * fit.width, y: point.y * fit.height)
                if isPlacing { loupeView(fit, at: point, diameter: diameter) }
            }
        }
        .frame(width: cardSize.width, height: cardSize.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            isPlacing = true
            point = CGPoint(x: min(1, max(0, value.location.x / fit.width)), y: min(1, max(0, value.location.y / fit.height)))
        }.onEnded { _ in isPlacing = false })
    }

    private func loupeView(_ fit: CGSize, at point: CGPoint, diameter: CGFloat) -> some View {
        let size = PlacementMetrics.loupe, zoom = PlacementMetrics.magnification
        let centre = CGPoint(x: point.x * fit.width, y: point.y * fit.height)
        return ZStack(alignment: .topLeading) {
            PageThumbnail(score: reader.score, page: page, size: fit)
                .scaleEffect(zoom, anchor: .topLeading)
                .offset(x: size / 2 - centre.x * zoom, y: size / 2 - centre.y * zoom)
                .frame(width: size, height: size, alignment: .topLeading)
                .clipped()
            Circle().fill(colour.opacity(0.45)).frame(width: diameter, height: diameter)
                .position(x: size / 2, y: size / 2)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(.gray.opacity(0.7), lineWidth: 2))
        .shadow(radius: 6)
        .position(x: min(max(size / 2, centre.x), fit.width - size / 2), y: centre.y - diameter / 2 - size / 2 - 8)
        .allowsHitTesting(false)
    }

    private var seekStrip: some View {
        let count = reader.physicalPageCount
        let first = max(0, min(page - 1, count - 3))
        return HStack(spacing: 22) {
            ForEach(first..<min(count, first + 3), id: \.self) { index in
                Circle().fill(index == page ? Color.white : Color.white.opacity(0.7))
                    .frame(width: index == page ? 30 : 8, height: index == page ? 30 : 8)
            }
        }
        .frame(width: 150, height: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            if seekStart == nil { seekStart = page }
            guard abs(value.translation.width) > 12, let seekStart else { return }
            page = min(count - 1, max(0, seekStart + Int((value.translation.width / 30).rounded())))
        }.onEnded { value in
            if abs(value.translation.width) <= 12 {
                let step = value.location.x < 150 / 3 ? -1 : value.location.x > 100 ? 1 : 0
                page = min(count - 1, max(0, page + step))
            }
            seekStart = nil
        })
        .accessibilityLabel("Page \(page + 1) of \(count)")
        .accessibilityIdentifier("menu.tool.seek")
    }
}

extension PlacementPage where Trailing == EmptyView {
    init(reader: ReaderModel, page: Binding<Int>, point: Binding<CGPoint?>, colour: Color, existing: [CGPoint]) {
        self.init(reader: reader, page: page, point: point, colour: colour, existing: existing, showsSeek: true) { _ in EmptyView() }
    }
}
