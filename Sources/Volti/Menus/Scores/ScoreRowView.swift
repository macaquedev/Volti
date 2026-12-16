import SwiftUI

struct ScoreRowView: View {
    let score: Score
    let isEditing: Bool
    let isSelected: Bool
    var showsTempo = false
    let onOpen: () -> Void
    let onInfo: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 0) {
                    if isEditing { SelectionCircle(isSelected: isSelected).padding(.trailing, 14) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(score.title)
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.panel.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if showsTempo, let tempo = score.tempo { TempoCaption(tempo: tempo) }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 6)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.scores.row.\(score.title)")
            if !isEditing {
                InfoButton(identifier: "menu.scores.properties.\(score.title)", action: onInfo)
            }
        }
    }
}

struct PageThumbnail: View {
    let score: Score
    var page: Int
    let size: CGSize
    var revealOnPaper = false
    var draftZoom: Double?
    var originalPage = false
    var showsAnnotations = false
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { preview(image) }
        }
        .frame(width: size.width, height: size.height)
        .opacity(image == nil ? 0 : 1)
        .animation(revealOnPaper ? Motion.coverReveal : nil, value: image != nil)
        .background(image == nil && !revealOnPaper ? Theme.panel.thumbnailPlaceholder : Theme.page.paper)
        .task(id: score.pdfPageKey(page)) { await load() }
    }

    /// Keep the cache in whole-sheet coordinates. A slider drag repositions the same
    /// image, and byte-identical scores can have independent adjustments.
    private func preview(_ image: UIImage) -> some View {
        let saved = originalPage ? nil : score.id.flatMap { app.library.adjustments[$0] }
        let adjustments = saved ?? PageAdjustments()
        let crop = adjustments.visibleCrop(page, marginZoom: originalPage ? 1 : (draftZoom ?? score.marginZoom))
        let aspect = image.size.width / image.size.height * crop.width / crop.height
        let visible = size.fittingPage(aspect: aspect)
        let whole = CGSize(width: visible.width / crop.width, height: visible.height / crop.height)
        return Image(uiImage: image)
            .resizable()
            .overlay {
                if showsAnnotations, !originalPage, let id = score.id {
                    SavedPageAnnotations(store: AnnotationStore(dbQueue: app.store.dbQueue), scoreID: id,
                                         page: page, size: size.fittingPage(aspect: image.size.width / image.size.height))
                        .id("\(id)-\(score.pdfPageKey(page))")
                }
            }
            .frame(width: whole.width, height: whole.height)
            .rotationEffect(.degrees(adjustments.angles[page] ?? 0))
            .offset(x: -crop.minX * whole.width, y: -crop.minY * whole.height)
            .frame(width: visible.width, height: visible.height, alignment: .topLeading)
            .clipped()
    }

    private func load() async {
        let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
        let key = score.pdfPageKey(page)
        if let hit = ThumbnailCache.shared.cachedThumbnail(key: key, size: pixels) {
            image = hit
            return
        }
        if revealOnPaper { image = nil }
        let loaded = await ThumbnailCache.shared.thumbnail(for: app.store.pdfSource(for: score), key: key, size: pixels, page: page)
        guard !Task.isCancelled else { return }
        image = loaded
    }
}

/// Keep the score's saved markings separate from the shared PDF thumbnail.
/// Margin zoom, rotation and crop transform both images together in PageThumbnail.
private struct SavedPageAnnotations: View {
    let store: AnnotationStore
    let scoreID: Int64
    let page: Int
    let size: CGSize
    @Environment(\.displayScale) private var scale
    @State private var ink: UIImage?
    @State private var highlighter: UIImage?

    var body: some View {
        ZStack {
            if let ink { Image(uiImage: ink).resizable() }
            if let highlighter { Image(uiImage: highlighter).resizable().blendMode(.multiply) }
        }
        .task(id: size) {
            do {
                let layers = try await store.visibleContent(scoreID: scoreID, page: page)
                try Task.checkCancellation()
                ink = AnnotationRenderer.image(of: layers, size: size, scale: scale, ink: .withoutHighlighter)
                highlighter = AnnotationRenderer.image(of: layers, size: size, scale: scale, ink: .highlighterOnly)
            } catch is CancellationError {
            } catch { DebugLog.write("Loading page annotations: \(error.localizedDescription)") }
        }
    }
}

struct TempoCaption: View {
    let tempo: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "metronome")
            Text("\(tempo)")
        }
        .font(.system(size: 10))
        .foregroundStyle(Theme.panel.secondaryText)
        .padding(.top, 2)
    }
}

struct ScoreGridCell: View {
    let score: Score
    let isEditing: Bool
    let isSelected: Bool
    var showsTempo = false
    var isCurrent = false
    let onInfo: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            PageThumbnail(score: score, page: score.coverPage, size: CGSize(width: 175, height: 247))
                .frame(width: 175, height: 82, alignment: .top)
                .clipped()
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    if isEditing {
                        SelectionCircle(isSelected: isSelected).padding(6)
                    } else {
                        Button(action: onInfo) {
                            Image(systemName: "info.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.white, Theme.panel.accent)
                                .padding(6)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Info")
                    }
                }
            VStack(spacing: 0) {
                Text(score.title)
                    .font(.system(size: 17))
                    .foregroundStyle(isCurrent ? Theme.panel.accent : Theme.panel.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if showsTempo, let tempo = score.tempo { TempoCaption(tempo: tempo) }
            }
            .frame(minHeight: 56, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
