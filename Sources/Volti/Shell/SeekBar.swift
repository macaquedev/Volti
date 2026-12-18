import SwiftUI

struct SeekBar: View {
    private static let thumbDiameter: CGFloat = 27
    private static let barHeight: CGFloat = 44

    @AppStorage("setting.fullWidthSeekBar") private var fullWidth = false
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(ViewingSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @AppStorage(ThemeTints.seekKey) private var seekTint = ThemeTints.defaultSeek
    @GestureState private var contact: (x: CGFloat, moved: Bool)?

    /// Items in the library use the parent’s seek bar. A library may grant
    /// access to just one Item, and setlist entries have their own boundaries.
    private var seekParent: Score? {
        let item = model.score
        guard item.isItemBookmark, model.queue.currentSetlistItemID == nil, model.queue.setlistOrder == nil,
              let renderer = model.renderer, renderer.documentRange == item.documentRange,
              model.documentHash == item.sha256, model.pageCount == item.pageCount,
              let current = app.tabs.currentEntry(item), current.documentRange == item.documentRange,
              current.legacyPDFLength == item.legacyPDFLength,
              let parent = library.document(for: current), let id = parent.id,
              parent.legacyPDFLength == item.legacyPDFLength, parent.pageCount == renderer.physicalCount
        else { return nil }
        if let active = library.membership.activeID, library.membership.scores[active]?.contains(id) != true {
            return nil
        }
        return parent
    }

    private struct Track {
        let parent: Score?
        let current: Int
        let numbering: PageNumbering
        let itemPages: Range<Int>?
        let libraryID: Int64?
    }

    private var track: Track {
        let parent = seekParent
        let numbering = parent.map { PageNumbering(first: $0.firstPageNumber, count: $0.pageCount) }
        return Track(parent: parent, current: parent == nil ? model.currentPage : model.physicalPage,
                     numbering: numbering ?? model.numbering,
                     itemPages: parent == nil ? nil : model.score.documentRange,
                     libraryID: library.membership.activeID)
    }

    var body: some View {
        let track = track
        VStack(spacing: 6) {
            if track.numbering.count > 1 {
                GeometryReader { proxy in slider(track, width: proxy.size.width) }
                    .frame(height: Self.barHeight)
                    .accessibilityElement()
                    .accessibilityLabel("Page")
                    .accessibilityValue("\(track.numbering.label(track.current)) of \(track.numbering.lastLabel)")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: seek(track.current + 1, on: track)
                        case .decrement: seek(track.current - 1, on: track)
                        @unknown default: break
                        }
                    }
                    .accessibilityIdentifier("seekbar.slider")
                    .id(track.itemPages)
            }
        }
        .padding(.bottom, 2)
    }

    private func seek(_ index: Int, on track: Track) {
        guard (0..<track.numbering.count).contains(index), app.tabs.active === model,
              app.isActive, !app.restoringLibrary, track.libraryID == library.membership.activeID else { return }
        if let itemPages = track.itemPages {
            guard let parent = seekParent, parent.id == track.parent?.id,
                  model.score.documentRange == itemPages, parent.pageCount == track.numbering.count else { return }
            if !itemPages.contains(index) {
                app.open(parent, startPage: index)
                return
            }
            model.show(physicalPage: index)
        } else {
            model.jump(index)
        }
        shell.hideControlsAfterNavigation()
    }

    private func slider(_ track: Track, width: CGFloat) -> some View {
        let layout = SeekBarLayout(width: width, pages: track.numbering.count, rightToLeft: settings.rightToLeft, fullWidth: fullWidth)
        let diameter: CGFloat = layout.markers >= layout.pages ? 4 : 3
        let thumb = contact.map { layout.clamped($0.x) } ?? layout.thumbX(track.current)
        return ZStack {
            ForEach(0..<layout.markers, id: \.self) { index in
                Circle()
                    .fill(Theme.chrome.seekDot)
                    .frame(width: diameter, height: diameter)
                    .opacity(layout.isMinor(index, itemPages: track.itemPages) ? 0.3 : 1)
                    .position(x: layout.markerX(index), y: Self.barHeight / 2 + 0.5)
            }
            Circle()
                .fill(ThemeTints.color(seekTint))
                .shadow(color: Theme.shadow.opacity(0.25), radius: 3, y: 1)
                .frame(width: Self.thumbDiameter, height: Self.thumbDiameter)
                .position(x: thumb, y: Self.barHeight / 2)
        }
        .frame(width: width, height: Self.barHeight)
        .overlay(alignment: .bottom) {
            if let contact, contact.moved {
                let scrubPage = layout.page(at: contact.x)
                let physical = track.parent == nil ? (model.renderer?.physical(of: scrubPage) ?? scrubPage) : scrubPage
                let label = library.bookmarks(for: model.score.documentID)
                    .label(at: physical, activeBookmarkID: model.score.bookmarkID)
                SeekPreview(score: track.parent ?? model.score, page: track.numbering.label(scrubPage), physical: physical, bookmark: label)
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
                    seek(layout.page(at: value.location.x), on: track)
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
            PageThumbnail(score: score, page: physical - score.documentOffset, size: CGSize(width: 190, height: 248), revealOnPaper: true)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(bookmark.map { "Page \(page) (\($0))" } ?? "Page \(page)")
                .lineLimit(1)
                .offset(y: 1)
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
