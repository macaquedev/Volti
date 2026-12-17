import SwiftUI

/// Keep the existing menu stacks and their selection, filters and context menus.
/// In narrow windows, show one column at a time.
struct SecondaryLibrary<Detail: View>: View {
    let width: CGFloat
    @ViewBuilder let detail: () -> Detail
    @State private var showingDetail = false

    var body: some View {
        let paired = width >= 580
        let indexWidth = paired ? min(LibraryIndex.width, width - 320) : width
        HStack(spacing: 0) {
            if paired || !showingDetail {
                LibraryIndex { showingDetail = true }
                    .frame(width: indexWidth)
            }
            if paired || showingDetail {
                VStack(spacing: 0) {
                    if !paired {
                        Button { showingDetail = false } label: {
                            Label("My Library", systemImage: "chevron.left")
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.leading, 16)
                    }
                    detail()
                }
                .frame(width: paired ? width - indexWidth : width)
                .background(Theme.panel.sidebar.ignoresSafeArea())
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct LibraryIndex: View {
    static let width: CGFloat = 320
    let didSelect: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                more.frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 10)
                SidebarTitle(title: "My Library")
                    .padding(.leading, 18)
                    .padding(.top, 12)
                VStack(spacing: 0) {
                    scores
                    bookmarks
                    setlists
                }
                .padding(.horizontal, 14)
            }
        }
        .background(Theme.panel.card.ignoresSafeArea())
        .buttonStyle(.plain)
        .tint(Theme.panel.accent)
    }

    private var more: some View {
        Menu {
            Button("Refresh", systemImage: "arrow.clockwise") { app.perform(.refresh) }
            Divider()
            ForEach([Tool.dashboard, .backup, .support, .settings]) { toolButton($0) }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 22))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.panel.selectedRow, in: Circle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More")
    }

    private func toolButton(_ tool: Tool) -> some View {
        Button(tool.title, systemImage: tool.symbol) { runTool(tool, in: app) }
    }

    @ViewBuilder private var scores: some View {
        let state = shell.scoresMenu
        heading("Scores") {
            Menu {
                Section("Import") {
                    Button("Files", systemImage: "folder") { shell.showingImporter = true }
                    toolButton(.services)
                }
                Section("Add Scores") {
                    toolButton(.scan)
                    toolButton(.templates)
                }
            } label: {
                headingIcon("plus.circle")
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Add Scores")
        }
        ForEach(ScoresSegment.items) { item in
            row(item.label, image: item.image, selected: shell.menu == .scores && state.segment == item.id) {
                state.segment = item.id
                state.path = NavigationPath()
                show(.scores)
            }
        }
    }

    @ViewBuilder private var bookmarks: some View {
        let state = shell.bookmarksMenu
        heading("Bookmarks") { EmptyView() }
        ForEach([BookmarksSegment.bookmarks, .indexes, .flags]) { segment in
            row(segment == .indexes ? "Table Of Contents" : segment.title,
                image: Image(systemName: segment.symbol),
                selected: shell.menu == .bookmarks && state.segment == segment) {
                state.segment = segment
                show(.bookmarks)
            }
        }
    }

    @ViewBuilder private var setlists: some View {
        let state = shell.setlistsMenu
        heading("Setlists") {
            Menu { SetlistSortPicker() } label: {
                headingIcon("arrow.up.arrow.down.circle")
            }
            .accessibilityLabel("Sort Setlists")
            Button {
                state.path = []
                show(.setlists)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .frame(width: 24, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("All Setlists")
        }
        ForEach(library.setlists(in: nil, sort: state.sort)) { list in
            if let id = list.id {
                row(list.title, image: Image(systemName: list.isFolder ? "folder" : "music.note.list"),
                    selected: shell.menu == .setlists && state.path.first?.id == id) {
                    state.show(id, in: library.setlists)
                    show(.setlists)
                }
            }
        }
    }

    private func show(_ section: ToolbarMenu) {
        shell.panels.librarySection = section
        shell.present(section)
        didSelect()
    }

    private func headingIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 22))
            .foregroundStyle(Theme.panel.accent)
            .frame(width: 44, height: 44)
    }

    private func heading(_ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title).foregroundStyle(Theme.panel.secondaryText).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing()
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 44)
        .padding(.top, 10)
        .font(.system(size: 17, weight: .medium))
    }

    private func row(_ title: String, image: Image, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                image.resizable().scaledToFit()
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 30, height: 23)
                Text(verbatim: title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 15)
            .frame(height: 44)
            .contentShape(Rectangle())
            .background(selected ? Theme.panel.sidebar : .clear, in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
