import SwiftUI

struct ScoreRow: View {
    let score: Score
    let fileURL: URL
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?

    private let thumbnailSize = CGSize(width: 44, height: 58)

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFit()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: thumbnailSize.width, height: thumbnailSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(radius: 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(score.title).font(.headline).lineLimit(2)
                if let composer = score.composer {
                    Text(composer).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(score.pageCount) pp").font(.caption).foregroundStyle(.secondary)
        }
        .task(id: score.sha256) {
            let scaled = CGSize(width: thumbnailSize.width * displayScale, height: thumbnailSize.height * displayScale)
            thumbnail = await ThumbnailCache.shared.thumbnail(for: fileURL, key: score.sha256, size: scaled)
        }
    }
}
