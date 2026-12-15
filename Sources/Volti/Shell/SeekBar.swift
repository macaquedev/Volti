import SwiftUI

struct SeekBar: View {
    private static let thumbDiameter: CGFloat = 28
    private static let dotDiameter: CGFloat = 3.5
    private static let dotSpacing: CGFloat = 30
    /// forScore gives each page its own dot this far apart while they fit, centred.
    private static let pageSpacing: CGFloat = 50
    private static let trackInset: CGFloat = 17
    private static let barHeight: CGFloat = 44

    let model: ReaderModel
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @State private var scrubPage: Int?

    private var lastIndex: Int { max(1, model.pageCount - 1) }
    private var displayedPage: Int { scrubPage ?? model.currentPage }

    private var floatingLabel: String {
        let page = displayedPage
        let bookmark = library.bookmarks(for: model.score.id).first { (model.renderer?.virtualPage(of: $0.startPage) ?? $0.startPage) == page }
        return bookmark.map { "\($0.title) · p. \(page + 1)" } ?? "p. \(page + 1) of \(model.pageCount)"
    }

    private var upNextTitle: String? {
        guard settings.upNext, model.currentPage >= model.pageCount - 1 else { return nil }
        return model.nextInQueue?.title
    }

    var body: some View {
        VStack(spacing: 6) {
            if scrubPage != nil {
                bubble(floatingLabel, weight: .semibold)
            } else if let upNextTitle {
                bubble("Up next: \(upNextTitle)", weight: .regular)
            }
            if model.pageCount > 1 {
                GeometryReader { proxy in track(width: proxy.size.width) }
                    .frame(height: Self.barHeight)
                    .accessibilityElement()
                    .accessibilityLabel("Page")
                    .accessibilityValue("\(displayedPage + 1) of \(model.pageCount)")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: model.jump(model.currentPage + 1)
                        case .decrement: model.jump(model.currentPage - 1)
                        @unknown default: break
                        }
                    }
                    .accessibilityIdentifier("seekbar.slider")
            }
        }
        .padding(.bottom, -3)
        .animation(Motion.scrubPreview, value: scrubPage != nil)
    }

    private func bubble(_ text: String, weight: Font.Weight) -> some View {
        Text(text)
            .font(.footnote.weight(weight))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .chromeCapsule()
            .transition(.opacity)
    }

    private func track(width: CGFloat) -> some View {
        let available = max(1, width - 2 * Self.trackInset)
        let perPage = CGFloat(lastIndex) * Self.pageSpacing <= available
        let usable = perPage ? CGFloat(lastIndex) * Self.pageSpacing : available
        // forScore's per-page track sits one track inset left of centre.
        let inset = perPage ? (width - usable) / 2 - Self.trackInset : Self.trackInset
        let fraction = CGFloat(displayedPage) / CGFloat(lastIndex)
        let dotCount = perPage ? model.pageCount : max(2, Int(usable / Self.dotSpacing) + 1)
        return ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(0..<dotCount, id: \.self) { index in
                    Circle()
                        .fill(Theme.chrome.seekDot)
                        .frame(width: Self.dotDiameter, height: Self.dotDiameter)
                    if index < dotCount - 1 { Spacer(minLength: 0) }
                }
            }
            .padding(.leading, inset)
            .padding(.trailing, width - usable - inset)
            Circle()
                .fill(Theme.chrome.seekThumb)
                .shadow(color: Theme.shadow.opacity(0.25), radius: 3, y: 1)
                .frame(width: Self.thumbDiameter, height: Self.thumbDiameter)
                .offset(x: inset + fraction * usable - Self.thumbDiameter / 2)
        }
        .frame(width: width, height: Self.barHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let page = page(at: value.location.x, inset: inset, usable: usable)
                    if scrubPage != page {
                        scrubPage = page
                        model.jump(page)
                    }
                }
                .onEnded { _ in scrubPage = nil })
    }

    private func page(at x: CGFloat, inset: CGFloat, usable: CGFloat) -> Int {
        let fraction = min(1, max(0, (x - inset) / usable))
        return Int((fraction * CGFloat(lastIndex)).rounded())
    }
}
