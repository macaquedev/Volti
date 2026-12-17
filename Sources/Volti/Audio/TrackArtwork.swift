import MediaPlayer
import SwiftUI

enum MusicTrackTitle {
    case unavailable
    case resolved(id: UInt64, title: String?)

    func value(for track: ScoreTrack) -> String? {
        guard case let .resolved(id, title) = self, track == .music(id) else { return nil }
        return title
    }
}

/// The metadata row consumes the title from the cover's lookup, including failures.
/// Reader covers have no title consumer and only read artwork.
@MainActor
func loadMusicCover(id: UInt64, size: CGSize, onTitle: ((MusicTrackTitle) -> Void)?,
                    lookup: @MainActor (UInt64) throws -> MPMediaItem) -> UIImage? {
    guard !Task.isCancelled else { return nil }
    guard let item = try? lookup(id) else {
        onTitle?(.unavailable)
        return nil
    }
    onTitle?(.resolved(id: id, title: item.title))
    return item.artwork?.image(at: size)
}

struct TrackArtwork: View {
    let tracks: [ScoreTrack]
    @Binding var selection: Int

    private var track: ScoreTrack? {
        tracks.indices.contains(selection) ? tracks[selection] : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let side = max(0, min(120, proxy.size.width - 48, proxy.size.height - 18))
            let edge = max(0, (proxy.size.width - side) / 2)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    arrow(-1, width: edge)
                    TrackCover(track: track, side: side, placeholder: .white.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 16).onEnded { value in
                            let delta = value.translation
                            guard abs(delta.width) > abs(delta.height) else { return }
                            step(delta.width < 0 ? 1 : -1)
                        })
                    arrow(1, width: edge)
                }
                TrackDots(count: tracks.count, selection: selection)
                    .frame(height: 18)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func arrow(_ direction: Int, width: CGFloat) -> some View {
        let previous = direction < 0
        let enabled = canStep(direction)
        return Button { step(direction) } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.white.opacity(enabled ? 1 : 0.2))
                .offset(x: previous ? -0.5 : 0)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(previous ? "Previous track" : "Next track")
        .accessibilityIdentifier(previous ? "audio.previousTrack" : "audio.nextTrack")
    }

    private func canStep(_ direction: Int) -> Bool {
        tracks.indices.contains(selection) && tracks.indices.contains(selection + direction)
    }

    private func step(_ direction: Int) {
        if canStep(direction) { selection += direction }
    }
}

/// Shared by the metadata list and the selected track in the reader.
struct TrackCover: View {
    let track: ScoreTrack?
    let side: CGFloat
    let placeholder: Color
    var fallback: (album: String, artist: String)? = nil
    var onMusicTitle: ((MusicTrackTitle) -> Void)? = nil
    @Environment(\.displayScale) private var scale
    @State private var loaded: (track: ScoreTrack, image: UIImage)?

    var body: some View {
        placeholder
            .frame(width: side, height: side)
            .overlay {
                if let loaded, loaded.track == track {
                    Image(uiImage: loaded.image).resizable().scaledToFill()
                } else if let fallback {
                    VStack(spacing: 0) {
                        Text(fallback.album).bold()
                        Text(fallback.artist)
                    }
                    .font(.system(size: 7))
                    .lineLimit(1)
                    .foregroundStyle(Color(white: 0.3))
                    .rotationEffect(.degrees(-45))
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: track) {
                loaded = nil
                guard let track else { return }
                let pixels = max(1, side * scale)
                let size = CGSize(width: pixels, height: pixels)
                let image: UIImage?
                if case .music(let id) = track {
                    image = loadMusicCover(id: id, size: size, onTitle: onMusicTitle,
                                           lookup: ScoreTrack.musicItem(id:))
                } else {
                    guard let data = await track.artwork(), !Task.isCancelled else { return }
                    image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: size)
                }
                if let image, !Task.isCancelled { loaded = (track, image) }
            }
    }
}

/// Native pagination keeps long track lists within the available width.
private struct TrackDots: UIViewRepresentable {
    let count: Int
    let selection: Int

    func makeUIView(context: Context) -> UIPageControl {
        let dots = UIPageControl()
        dots.hidesForSinglePage = true
        dots.pageIndicatorTintColor = .white.withAlphaComponent(0.1)
        dots.currentPageIndicatorTintColor = .white
        dots.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return dots
    }

    func updateUIView(_ dots: UIPageControl, context: Context) {
        dots.numberOfPages = count
        dots.currentPage = selection
    }
}
