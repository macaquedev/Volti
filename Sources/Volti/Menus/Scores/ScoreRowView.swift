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
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Image(uiImage: image ?? UIImage())
            .resizable()
            .scaledToFit()
            .frame(width: size.width, height: size.height)
            .opacity(image == nil ? 0 : 1)
            .animation(revealOnPaper ? Motion.coverReveal : nil, value: image != nil)
            .background(image == nil && !revealOnPaper ? Theme.panel.thumbnailPlaceholder : Theme.page.paper)
            .task(id: "\(score.sha256)-\(page)") { await load() }
    }

    private func load() async {
        let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
        let key = "\(score.sha256)-p\(page)"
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
