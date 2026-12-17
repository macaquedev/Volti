import SwiftUI

/// Bookmark, flag and outline page numbers all refer to the physical document.
struct BookmarkTile: View {
    let document: Score
    let page: Int
    let title: String
    var subtitle: String?
    var current = false
    var selected: Bool?
    var bookmark: PageBookmark?
    var edit: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                PageThumbnail(score: document, page: page,
                              size: CGSize(width: proxy.size.width, height: proxy.size.width * 1.414))
            }
            .frame(height: 80)
            .clipped()
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
            .overlay(alignment: .bottomTrailing) {
                if let selected {
                    SelectionCircle(isSelected: selected)
                        .frame(width: 44, height: 44)
                } else if let bookmark, let edit {
                    Button(action: edit) {
                        Image(systemName: bookmark.isItem ? "bookmark.circle.fill" : "location.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white, Theme.panel.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit")
                    .accessibilityIdentifier("menu.bookmarks.edit")
                }
            }
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(current ? Theme.panel.accent : Theme.panel.primaryText)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(current ? Theme.panel.accent : Theme.panel.secondaryText)
                        .lineLimit(1)
                }
            }
            .multilineTextAlignment(.center)
            .frame(minHeight: 36, alignment: .top)
        }
        .contentShape(Rectangle())
    }
}
