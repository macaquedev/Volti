import SwiftUI

extension Score {
    var rowInfoSymbol: String {
        guard isBookmark else { return "info.circle" }
        return isItemBookmark ? "bookmark.circle" : "location.circle"
    }
}

struct ScoreRowView: View {
    let score: Score
    let isEditing: Bool
    let isSelected: Bool
    var isCurrent = false
    let onOpen: () -> Void
    let onInfo: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 0) {
                    if isEditing { SelectionCircle(isSelected: isSelected).padding(.trailing, 14) }
                    ScoreRowLabel(score: score, isCurrent: isCurrent)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.scores.row.\(score.title)")
            if !isEditing {
                InfoButton(symbol: score.rowInfoSymbol, identifier: "menu.scores.properties.\(score.title)", action: onInfo)
            }
        }
    }
}

extension View {
    func scoreSwipeActions(for score: Score, in app: AppModel) -> some View {
        scoreSwipeActions(for: score, in: app, enabled: true, addID: "menu.scores.add") {
            Task { await app.delete(score) }
        }
    }

    /// A bookmark can still be deleted when its library entry is unavailable.
    func scoreSwipeActions(for score: Score?, in app: AppModel, enabled: Bool,
                           addID: String, delete: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if enabled {
                DeleteSwipeButton(action: delete)
                    .disabled(Restrictions.preventsDeleting)
                if let score {
                    Button("Add", systemImage: "text.justify") { app.addToSetlist([score]) }
                        .tint(Theme.panel.removeAction)
                        .accessibilityIdentifier(addID)
                    ScoreShareButton(score: score)
                        .tint(Theme.panel.shareAction)
                }
            }
        }
    }
}

struct ScoreOpenButtons: View {
    @Environment(AppModel.self) private var app
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    let score: Score
    var playback: (() -> PlaybackQueue<Score>?)?

    var body: some View {
        if !app.isSecondaryWindow {
            Button("New Tab", systemImage: "plus.square.on.square") { open(inWindow: false) }
        }
        if supportsMultipleWindows {
            Button("New Window", systemImage: "macwindow.badge.plus") { open(inWindow: true) }
        }
    }

    private func open(inWindow: Bool) {
        if let playback {
            guard let queue = playback() else { return }
            if inWindow { app.openWindow(score, playback: queue) }
            else { app.open(score, playback: queue, inNewTab: true) }
        } else if inWindow {
            app.openWindow(score)
        } else {
            app.open(score, inNewTab: true)
        }
    }
}

struct ScoreRowLabel: View {
    let score: Score?
    var placeholder: String?
    var isCurrent = false
    var inSearch = false
    @AppStorage("setting.itemMetadata") private var visible = RowMetadata.items

    var body: some View {
        // Page bookmarks are destinations. Only Items show their own metadata.
        let titleOnly = score?.isBookmark == true && score?.isItemBookmark == false
        let details = ScoreRowDetails(titleOnly ? nil : score, visible: visible)
        VStack(alignment: .leading, spacing: 0) {
            Text(score?.title ?? placeholder ?? "Missing score")
                .font(.system(size: 17))
                .foregroundStyle(isCurrent ? Theme.panel.accent : Theme.panel.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !details.subtitle.isEmpty {
                Text(details.subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(isCurrent ? Theme.panel.accent : Theme.panel.secondaryText)
                    .lineLimit(1)
            }
            ScoreBadgeLine(badges: details.badges, topSpacing: details.subtitle.isEmpty ? 6 : 4)
        }
        .padding(.vertical, 6)
        .frame(minHeight: inSearch ? details.searchHeight : details.minimumHeight)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

struct ScoreBadgeLine: View {
    let badges: [ScoreRowDetails.Badge]
    var topSpacing: CGFloat = 4
    var compact = false

    var body: some View {
        if !badges.isEmpty {
            HStack(spacing: compact ? 7 : 8) {
                ForEach(badges) { badge in
                    let descriptor = badge.field.descriptor
                    HStack(spacing: 3) {
                        Image.metadataSymbol(descriptor.symbol)
                            .symbolVariant(.none)
                            .font(.system(size: 8, weight: .semibold))
                        Text(badge.value)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(descriptor.title)
                    .accessibilityValue(badge.value)
                }
            }
            .font(.system(size: compact ? 9.5 : 10, weight: compact ? .semibold : .bold, design: .rounded))
            .foregroundStyle(Theme.panel.tertiaryText)
            .lineLimit(1)
            .minimumScaleFactor(compact ? 0.72 : 1)
            .padding(.top, topSpacing)
        }
    }
}

struct PageThumbnail: View {
    let score: Score
    var page: Int
    let size: CGSize
    var topAligned = false
    var revealOnPaper = false
    var draftZoom: Double?
    var originalPage = false
    var showsAnnotations = false
    @Environment(AppModel.self) private var app
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: (request: Request, image: UIImage)?

    // Rendering uses a single physical sheet. View identity also tracks the entry,
    // source and size so range edits and failed reads after a rename can retry.
    private struct Request: Equatable {
        let source: PDFSource
        let entryID: Int64?
        let documentID: Int64?
        let generation: Date
        let bookmarkRange: Range<Int>?
        let physicalPage: Int
        let key: String
        let pixels: CGSize
    }

    private var request: Request? {
        guard let physicalPage = score.physicalPage(forRelativePage: page) else { return nil }
        let source = app.store.documentSource(for: score)
        guard source.pages == nil else { return nil }
        return Request(source: source, entryID: score.id, documentID: score.documentID,
                       generation: score.documentAddedAt, bookmarkRange: score.isBookmark ? score.documentRange : nil,
                       physicalPage: physicalPage, key: score.pdfPageKey(physicalPage),
                       pixels: CGSize(width: size.width * displayScale, height: size.height * displayScale))
    }

    var body: some View {
        let current = request
        let image = thumbnail?.request == current ? thumbnail?.image : nil
        ZStack {
            if let image, let current { preview(image, physicalPage: current.physicalPage) }
        }
        .frame(width: size.width, height: size.height, alignment: topAligned ? .top : .center)
        .opacity(image == nil ? 0 : 1)
        .animation(revealOnPaper ? Motion.coverReveal : nil, value: image != nil)
        .background(image == nil && !revealOnPaper ? Theme.panel.thumbnailPlaceholder : Theme.page.paper)
        .task(id: current) {
            guard let current, !Task.isCancelled else { return }
            let image = await ThumbnailCache.shared.thumbnail(
                for: current.source, key: current.key, size: current.pixels,
                page: current.physicalPage, bookmarkRange: current.bookmarkRange)
            guard !Task.isCancelled else { return }
            thumbnail = image.map { (current, $0) }
        }
    }

    /// Keep the cache in whole-sheet coordinates. A slider drag repositions the same
    /// image, and byte-identical scores can have independent adjustments.
    private func preview(_ image: UIImage, physicalPage: Int) -> some View {
        let saved = originalPage ? nil : score.documentID.flatMap { app.library.adjustments[$0] }
        let adjustments = saved ?? PageAdjustments()
        let crop = adjustments.visibleCrop(physicalPage, marginZoom: originalPage ? 1 : (draftZoom ?? score.marginZoom))
        let aspect = image.size.width / image.size.height * crop.width / crop.height
        let visible = size.fittingPage(aspect: aspect)
        let paper = PageCrop.paper(in: CGRect(origin: .zero, size: visible), showing: crop)
        return Image(uiImage: image)
            .resizable()
            .overlay {
                if showsAnnotations, let id = score.documentID {
                    SavedPageAnnotations(store: AnnotationStore(dbQueue: app.store.dbQueue), scoreID: id,
                                         page: physicalPage, size: size.fittingPage(aspect: image.size.width / image.size.height))
                        .id("\(id)-\(score.documentAddedAt.timeIntervalSinceReferenceDate)-\(score.pdfPageKey(physicalPage))")
                }
            }
            .frame(width: paper.width, height: paper.height)
            .rotationEffect(.degrees(adjustments.angles[physicalPage] ?? 0))
            .offset(x: paper.minX, y: paper.minY)
            .frame(width: visible.width, height: visible.height, alignment: .topLeading)
            .clipped()
    }
}

/// Keep the score's saved markings separate from the shared PDF thumbnail.
/// Margin zoom, rotation and crop transform both images together in PageThumbnail.
struct SavedPageAnnotations: View {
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

/// Symbol headings keep the same line height as text headings.
struct ScoreSectionHeader: View {
    let title: String
    let usesDots: Bool
    var size: CGFloat = 17

    var body: some View {
        if usesDots, title != "×" {
            PanelSectionHeader(title: title, size: title.first == "★" ? 13 : 11)
                .frame(height: size + 3)
        } else {
            PanelSectionHeader(title: title, size: size)
        }
    }
}

struct ScoreGrid<Content: View>: View {
    var compact = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let column = GridItem(.flexible(), spacing: compact ? 16 : 12)
        LazyVGrid(columns: [column, column], spacing: 20, content: content)
            .padding(.horizontal, compact ? 20 : 30)
    }
}

struct ScoreGridCell: View {
    let score: Score?
    var placeholder: String?
    let isEditing: Bool
    let isSelected: Bool
    @AppStorage("setting.itemMetadata") private var visible = RowMetadata.items
    var isCurrent = false
    var separatesReference = false
    let action: () -> Void

    var body: some View {
        let cover = CGSize(width: 174, height: 80)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12)
        VStack(spacing: 12.5) {
            Group {
                if let score {
                    PageThumbnail(score: score, page: score.coverPage, size: CGSize(width: cover.width, height: 247),
                                  topAligned: true)
                } else {
                    Rectangle().fill(Theme.page.paper)
                        .overlay(alignment: .bottom) {
                            if let placeholder, !placeholder.isEmpty {
                                Text(placeholder)
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(.black)
                                    .lineLimit(1)
                                    .padding(.horizontal, 48)
                                    .padding(.bottom, 3.5)
                                    .accessibilityHidden(true)
                            }
                        }
                }
            }
            .frame(width: cover.width, height: cover.height, alignment: .top)
            .clipShape(shape)
            .overlay(alignment: .bottomTrailing) { accessory }
            caption.frame(minHeight: 56, alignment: .top)
        }
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .top)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var accessory: some View {
        if isEditing {
            SelectionCircle(isSelected: isSelected).padding(6)
        } else {
            let label: LocalizedStringKey = score == nil ? "Replace" : "Info"
            Button(action: action) {
                Image(systemName: (score?.rowInfoSymbol ?? "location.circle") + ".fill")
                    .font(.system(size: 23))
                    .foregroundStyle(.white, Theme.accent.onPaper)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .padding(.trailing, 4)
                    .padding(.bottom, 0.5)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(label)
        }
    }

    private var caption: some View {
        VStack(spacing: 0) {
            Text(score?.title ?? placeholder ?? "Missing score")
                .font(.system(size: 17))
                .lineLimit(2)
            if let score, !score.isBookmark || score.isItemBookmark {
                let details = ScoreRowDetails(score, visible: visible)
                if separatesReference {
                    if let composer = score.composer, !composer.isEmpty {
                        Text(composer).font(.system(size: 13)).lineLimit(1)
                    }
                    if let reference = score.reference, !reference.isEmpty {
                        Text(reference).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    }
                } else if !details.subtitle.isEmpty {
                    Text(details.subtitle).font(.system(size: 13)).lineLimit(1)
                }
                ScoreBadgeLine(badges: details.badges, compact: true)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(isCurrent ? Theme.panel.accent : Theme.panel.primaryText)
    }
}
