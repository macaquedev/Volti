import SwiftUI

struct SeekBar: View {
    private static let thumbDiameter: CGFloat = 27
    private static let barHeight: CGFloat = 44

    let model: ReaderModel
    let upNextTitle: String?
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @GestureState private var contact: (x: CGFloat, moved: Bool)?

    var body: some View {
        VStack(spacing: 6) {
            if contact == nil, let upNextTitle {
                bubble("Up next: \(upNextTitle)", weight: .regular)
            }
            if model.pageCount > 1 {
                GeometryReader { proxy in track(width: proxy.size.width) }
                    .frame(height: Self.barHeight)
                    .accessibilityElement()
                    .accessibilityLabel("Page")
                    .accessibilityValue("\(model.numbering.label(model.currentPage)) of \(model.numbering.lastLabel)")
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
        .padding(.bottom, 2)
    }

    private func bubble(_ text: String, weight: Font.Weight) -> some View {
        Text(text)
            .font(.footnote.weight(weight))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .chromeCapsule()
            .transition(.opacity)
    }

    private func track(width: CGFloat) -> some View {
        let layout = SeekBarLayout(width: width, pages: model.pageCount)
        let diameter: CGFloat = layout.markers == layout.pages ? 4 : 3
        let thumb = contact.map { layout.clamped($0.x) } ?? layout.thumbX(model.currentPage)
        return ZStack {
            ForEach(0..<layout.markers, id: \.self) { index in
                Circle()
                    .fill(Theme.chrome.seekDot)
                    .frame(width: diameter, height: diameter)
                    .position(x: layout.markerX(index), y: Self.barHeight / 2)
            }
            Circle()
                .fill(Theme.chrome.seekThumb)
                .shadow(color: Theme.shadow.opacity(0.25), radius: 3, y: 1)
                .frame(width: Self.thumbDiameter, height: Self.thumbDiameter)
                .position(x: thumb, y: Self.barHeight / 2)
        }
        .frame(width: width, height: Self.barHeight)
        .overlay(alignment: .bottom) {
            if let contact, contact.moved {
                let scrubPage = layout.page(at: contact.x)
                let physical = model.renderer?.physical(of: scrubPage) ?? scrubPage
                let label = library.bookmarks(for: model.score.id).label(at: physical)
                SeekPreview(score: model.score, page: model.numbering.label(scrubPage), physical: physical, bookmark: label)
                    .frame(width: min(width, 207))
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(y: -Self.barHeight / 2 - 71)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($contact) { value, state, _ in
                    state = (value.location.x, state?.moved == true || abs(value.translation.width) > 1)
                }
                .onEnded { value in
                    model.jump(layout.page(at: value.location.x))
                    withAnimation(Motion.chrome) { shell.controlsVisible = false }
                })
    }
}

private struct SeekPreview: View {
    let score: Score
    let page: String
    let physical: Int
    let bookmark: String?

    var body: some View {
        VStack(spacing: 6) {
            PageThumbnail(score: score, page: physical, size: CGSize(width: 190, height: 248), revealOnPaper: true)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            if let bookmark {
                Text(bookmark).lineLimit(2).multilineTextAlignment(.center)
            }
            Text("Page \(page)").offset(y: 1)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8.5)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(white: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        }
        .transition(.opacity)
        .accessibilityIdentifier("seekbar.preview")
    }
}
