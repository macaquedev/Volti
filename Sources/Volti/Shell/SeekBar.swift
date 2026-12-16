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
    @Environment(ViewingSettings.self) private var settings
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var scrubPage: Int?

    private var lastIndex: Int { max(1, model.pageCount - 1) }
    private var displayedPage: Int { scrubPage ?? model.currentPage }

    private var upNextTitle: String? {
        guard settings.upNext, model.currentPage >= model.pageCount - 1 else { return nil }
        return model.nextInQueue?.title
    }

    var body: some View {
        VStack(spacing: 6) {
            if let scrubPage {
                SeekPreview(url: app.store.fileURL(for: model.score), scoreID: model.score.id,
                            page: scrubPage, physical: model.renderer?.physical(of: scrubPage) ?? scrubPage)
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
                    if scrubPage != page { scrubPage = page }
                }
                .onEnded { _ in
                    if let page = scrubPage {
                        model.jump(page)
                        withAnimation(Motion.chrome) { shell.controlsVisible = false }
                    }
                    scrubPage = nil
                })
    }

    private func page(at x: CGFloat, inset: CGFloat, usable: CGFloat) -> Int {
        let fraction = min(1, max(0, (x - inset) / usable))
        return Int((fraction * CGFloat(lastIndex)).rounded())
    }
}

/// forScore's scrub preview: a dark card with the target page's thumbnail, labelled "Page N".
private struct SeekPreview: View {
    let url: URL
    let scoreID: Int64?
    let page: Int
    let physical: Int
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Color.white
                }
            }
            .frame(width: 130, height: 170)
            Text("Page \(page + 1)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(10)
        .background(Color(white: 0.38, opacity: 0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .transition(.opacity)
        .accessibilityIdentifier("seekbar.preview")
        .task(id: physical) {
            let key = "seek-\(scoreID ?? 0)-\(physical)"
            image = await ThumbnailCache.shared.thumbnail(for: url, key: key, size: CGSize(width: 260, height: 340), page: physical)
        }
    }
}
