import SwiftUI

struct ScoreRowView: View {
    let score: Score
    let isEditing: Bool
    let isSelected: Bool
    let onInfo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if isEditing { SelectionCircle(isSelected: isSelected) }
            VStack(alignment: .leading, spacing: 2) {
                Text(score.title)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let composer = score.composer, !composer.isEmpty {
                    Text(composer)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.panel.secondaryText)
                        .lineLimit(1)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            if !isEditing {
                InfoButton(identifier: "menu.scores.properties", action: onInfo)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct PageThumbnail: View {
    let score: Score
    var page: Int
    let size: CGSize
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(image == nil ? Theme.panel.thumbnailPlaceholder : Theme.page.paper)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: "\(score.sha256)-\(page)") { await load() }
    }

    private func load() async {
        let pixels = CGSize(width: size.width * displayScale, height: size.height * displayScale)
        let key = "\(score.sha256)-p\(page)"
        if let hit = ThumbnailCache.shared.cachedThumbnail(key: key, size: pixels) {
            image = hit
            return
        }
        image = await ThumbnailCache.shared.thumbnail(for: app.store.fileURL(for: score), key: key, size: pixels, page: page)
    }
}

struct ScoreGridCell: View {
    let score: Score
    let isEditing: Bool
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            PageThumbnail(score: score, page: score.coverPage, size: CGSize(width: 96, height: 128))
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .shadow(color: Theme.shadow.opacity(0.5), radius: 2)
                .overlay(alignment: .bottomTrailing) {
                    if isEditing { SelectionCircle(isSelected: isSelected).padding(4) }
                }
            Text(score.title)
                .font(.system(size: 13))
                .foregroundStyle(Theme.panel.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 34, alignment: .top)
        }
        .contentShape(Rectangle())
    }
}
