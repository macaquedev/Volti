import SwiftUI

extension LibraryModel {
    /// The database snapshot already has manual position order.
    func setlists(for sort: SetlistSort) -> [Setlist] {
        sort == .alphabetical ? setlistsByTitle : setlists
    }

    /// Flat results include nested lists. Fresh ordering applies only when browsing siblings.
    func flatSetlists(for sort: SetlistSort, matching query: String, excluding id: Int64? = nil) -> [Setlist] {
        setlists(for: sort).filter { list in
            !list.isFolder && (id == nil || list.id != id)
                && (query.isEmpty || list.title.localizedCaseInsensitiveContains(query))
        }
    }

    func setlists(in parentID: Int64?, sort: SetlistSort, matching query: String = "") -> [Setlist] {
        // A child may be assigned to a different library from its folder.
        // Display it at the root without rewriting its stored parent.
        let visibleIDs = Set(setlists.compactMap(\.id))
        let siblings = setlists(for: sort).filter { list in
            let parent = list.parentID.flatMap { visibleIDs.contains($0) ? $0 : nil }
            return parent == parentID && (query.isEmpty || list.title.localizedCaseInsensitiveContains(query))
        }
        switch sort {
        case .manual, .alphabetical: return siblings
        case .fresh:
            // Only matching siblings contribute. Read the current score dates once
            // per occurrence without scanning other folders or caching stale dates.
            let dated = siblings.map { list in
                var latest = Date.distantPast
                for item in unsortedItems(in: list.id) {
                    if let date = score(id: item.scoreID)?.lastOpenedAt { latest = max(latest, date) }
                }
                return (list, latest)
            }
            return dated.sorted { $0.1 < $1.1 }.map { $0.0 }
        }
    }
}

struct SetlistSortPicker: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        @Bindable var state = shell.setlistsMenu
        Section("Sorting") {
            Picker("Sorting", selection: $state.sort) {
                ForEach(SetlistSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }
}

struct SetlistRowLabel: View {
    let setlist: Setlist
    var choosing = false
    var selected: Bool?
    @Environment(LibraryModel.self) private var library

    @AppStorage("setting.setlistMetadata") private var visible = RowMetadata.setlists

    private var summary: ScoreRowDetails {
        if setlist.isFolder {
            let children = library.setlists.lazy.filter { $0.parentID == setlist.id }
            return ScoreRowDetails(setlistCount: children.count)
        }
        let items = library.unsortedItems(in: setlist.id)
        let scores = choosing || visible.isEmpty ? [] : items.compactMap { library.score(id: $0.scoreID) }
        return ScoreRowDetails(setlistCount: items.count, scores: scores, visible: visible)
    }

    var body: some View {
        let details = summary
        HStack(spacing: 16) {
            if let selected { SelectionCircle(isSelected: selected) }
            Image(systemName: setlist.isFolder ? "folder" : "music.note.list")
                .font(.system(size: 22))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(setlist.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Text(details.subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.panel.secondaryText)
                ScoreBadgeLine(badges: details.badges)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 6)
        .frame(minHeight: details.minimumHeight)
        .contentShape(Rectangle())
    }
}

struct SetlistCreation {
    var isFolder = false
    var scoreIDs: [Int64] = []
}

struct SetlistCreateMenu: View {
    @Binding var request: SetlistCreation?
    let size: CGFloat

    var body: some View {
        Menu {
            Button("Add Folder", systemImage: "folder") { request = SetlistCreation(isFolder: true) }
            Button("Add Setlist", systemImage: "music.note.list") { request = SetlistCreation() }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 21))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: size, height: size)
                .glassCircle()
                .contentShape(Circle())
        }
        .menuOrder(.fixed)
        .tint(Theme.panel.primaryText)
        .accessibilityLabel("New Setlist")
    }
}

struct SetlistCreationPrompt: View {
    @Binding var request: SetlistCreation?
    let parentID: Int64?
    var showsPlacement = true
    var failure: Binding<String?>? = nil
    var onCreated: ((Setlist) -> Void)?
    @Environment(AppModel.self) private var app
    @State private var atTop = false

    var body: some View {
        // Keep the request for this prompt. Dismissing the alert clears its binding before submission.
        let creation = request ?? SetlistCreation()
        let fallback = creation.isFolder ? "My Folder" : "My Setlist"
        PanelPrompt(isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
                    title: creation.isFolder ? "Name this folder:" : "Name this setlist:",
                    initialValue: "", action: "Create", configureField: { field in
            field.placeholder = fallback
            if showsPlacement { configurePlacement(in: field) }
        }) { input in
            let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                do {
                    let list = try await app.collections.createSetlist(
                        title: name.isEmpty ? fallback : name, isFolder: creation.isFolder, parentID: parentID,
                        atTop: atTop, scoreIDs: creation.scoreIDs)
                    onCreated?(list)
                } catch {
                    if let failure { failure.wrappedValue = error.localizedDescription }
                    else { app.errorMessage = error.localizedDescription }
                }
            }
        }
        .frame(width: 0, height: 0)
    }

    private func configurePlacement(in field: UITextField) {
        let button = UIButton(type: .system)
        button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        button.tintColor = .label
        func refresh(_ button: UIButton) {
            button.setImage(placementIcon(atTop: atTop), for: .normal)
            button.accessibilityLabel = atTop ? "Insert at Top" : "Insert at Bottom"
        }
        refresh(button)
        button.addAction(UIAction { [weak button] _ in
            guard let button else { return }
            atTop.toggle()
            refresh(button)
        }, for: .touchUpInside)
        field.rightView = button
        field.rightViewMode = .always
    }

    /// Four lines with a pointer marking the insertion end of the list.
    private func placementIcon(atTop: Bool) -> UIImage {
        let size = CGSize(width: 22, height: 17)
        return UIGraphicsImageRenderer(size: size).image { context in
            let canvas = context.cgContext
            canvas.setFillColor(UIColor.black.cgColor)
            let selected = atTop ? 0 : 3
            for line in 0...3 {
                let y = 2 + CGFloat(line) * 4.3
                let height: CGFloat = line == selected ? 2.8 : 1.4
                let rect = CGRect(x: 5.5, y: y - height / 2, width: 16.5, height: height)
                UIBezierPath(roundedRect: rect, cornerRadius: 0.7).fill()
                if line == selected {
                    canvas.move(to: CGPoint(x: 0, y: y - 2.4))
                    canvas.addLine(to: CGPoint(x: 4, y: y))
                    canvas.addLine(to: CGPoint(x: 0, y: y + 2.4))
                    canvas.fillPath()
                }
            }
        }.withRenderingMode(.alwaysTemplate)
    }
}
