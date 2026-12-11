import SwiftUI

struct ScoreRowView: View {
    let score: Score
    let onInfo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(score.title).font(.body).lineLimit(2)
                if let composer = score.composer, !composer.isEmpty {
                    Text(composer).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button(action: onInfo) {
                Image(systemName: "info.circle").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Properties")
            .accessibilityIdentifier("menu.scores.properties")
        }
        .contentShape(Rectangle())
    }
}

struct OpenOnTap: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content.onTapGesture(perform: action)
        } else {
            content
        }
    }
}

struct ScoreGridCell: View {
    let score: Score
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFit()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(radius: 1.5)
            Text(score.title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
        }
        .task(id: score.sha256) {
            let size = CGSize(width: 100 * displayScale, height: 130 * displayScale)
            let key = score.sha256
            if let hit = ThumbnailCache.shared.cachedThumbnail(key: key, size: size) {
                thumbnail = hit
                return
            }
            thumbnail = await ThumbnailCache.shared.thumbnail(for: app.store.fileURL(for: score), key: key, size: size)
        }
    }
}
