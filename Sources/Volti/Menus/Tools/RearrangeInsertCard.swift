import SwiftUI

enum RearrangeInsertion: Sendable {
    case scores([Score])
    case template(Data, count: Int)
}

/// The caller appends pages to its working draft. Cancelling never touches the library.
struct RearrangeInsertCard: View {
    private enum Source: String, CaseIterable {
        case library = "My Library"
        case templates = "Templates"
    }

    let onInsert: (RearrangeInsertion) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("rearrange.insert.source") private var lastSource = Source.library
    @State private var chosen: Source?
    @State private var selection = ScoreSelection()
    private var source: Source { chosen ?? lastSource }

    var body: some View {
        CenteredCard(width: 580, height: 658) {
            Group {
                switch source {
                case .library:
                    TemplateScorePicker(mode: .insert($selection, { insert(.scores($0)) }), cancel: cancel)
                case .templates:
                    TemplatesTool(onInsert: { insert(.template($0, count: $1)) }, onCancel: cancel)
                }
            }
            .overlay(alignment: .bottom) { sourcePicker.padding(.bottom, 12) }
        }
        .ignoresSafeArea(.container)
        .background(Theme.panel.scrim.ignoresSafeArea().onTapGesture(perform: cancel))
    }

    private var sourcePicker: some View {
        HStack(spacing: 0) {
            ForEach(Source.allCases, id: \.self) { option in
                let active = source == option
                Button { chosen = option } label: {
                    VStack(spacing: 2) {
                        Image(systemName: option == .library ? "doc" : "doc.badge.plus")
                            .font(.system(size: 23))
                        Text(option.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(active ? Theme.panel.accent : Theme.panel.primaryText)
                    .frame(width: 89, height: 52)
                    .background(active ? Theme.panel.ink.opacity(0.08) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .glassCapsule()
    }

    private func insert(_ insertion: RearrangeInsertion) {
        lastSource = source
        onInsert(insertion)
        dismiss()
    }

    private func cancel() {
        chosen = source
        lastSource = .library
        dismiss()
    }
}

/// Selecting a custom template uses the same browser as Insert but commits one tap immediately.
struct TemplateScorePicker: View {
    enum Mode {
        case insert(Binding<ScoreSelection>, ([Score]) -> Void)
        case custom((Score) -> Void)
        case destination(current: Score?, (ButtonDestination) -> Void)
    }

    let mode: Mode
    let cancel: () -> Void
    @Environment(LibraryModel.self) private var library
    @State private var segment = PickerSegment.allScores
    @State private var sort = ScoreSort.title
    @State private var filter = SetlistContentFilter()
    @State private var filtering = false

    private func isSelected(_ id: Int64) -> Bool {
        if case .insert(let selection, _) = mode { return selection.wrappedValue.contains(id) }
        return false
    }

    private func select(_ score: Score) {
        switch mode {
        case .insert(let selection, _):
            selection.wrappedValue.toggle(score.id)
        case .custom(let choose): choose(score)
        case .destination(_, let choose):
            if let id = score.id { choose(ButtonDestination(scoreID: id)) }
        }
    }

    private var close: some View {
        CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.control.opacity(0.5), action: cancel)
            .accessibilityIdentifier("rearrange.insert.close")
    }

    private var isDestination: Bool {
        if case .destination = mode { return true }
        return false
    }

    var body: some View {
        ScorePickerList(context: isDestination ? .destination : .library, segment: $segment, sort: $sort,
                        filter: library.scoreFilter(filter),
                        isSelected: isSelected, select: select) { title, back, scores in
            HStack(spacing: 12) {
                if let back {
                    CircleIconButton(symbol: "chevron.left", label: "Back", action: back)
                } else if case .insert = mode {
                    close
                }
                Text(isDestination && back == nil ? ButtonAction.goTo.title : title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let scores { options(for: scores) }
                switch mode {
                case .insert(let selection, let confirm):
                    let picked = selection.wrappedValue.selected(byID: library.scoresByID)
                    FilledCheckButton(label: "Insert", isEnabled: !picked.isEmpty) { confirm(picked) }
                        .accessibilityIdentifier("rearrange.insert.confirm")
                case .custom, .destination: close
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 64)
        }
        .background(isDestination ? Theme.panel.card : Theme.panel.sidebar)
        .nestedCard(isPresented: $filtering) {
            SetlistFiltersCard(target: .picker($filter))
        }
    }

    private func options(for scores: [Score]) -> some View {
        Menu {
            Section("Sorting") {
                ForEach(sort.choices(in: library.scoreSorts)) { choice in
                    MenuChoice(title: choice.title, symbol: choice.symbol, value: choice, selection: $sort)
                }
            }
            Section("Filters") {
                Button("Filters", systemImage: "line.3.horizontal.decrease.circle") { filtering = true }
            }
            if case .destination(let current?, _) = mode {
                Section("Current Item") {
                    Button(current.title, systemImage: "location.circle") { select(current) }
                        .accessibilityIdentifier("menu.buttons.item.current")
                }
            }
            if case .insert(let selection, _) = mode {
                Section {
                    Button("Select All", systemImage: "checkmark.circle") {
                        selection.wrappedValue.selectAll(scores)
                    }
                    Button("Select None", systemImage: "circle") { selection.wrappedValue = ScoreSelection() }
                        .disabled(selection.wrappedValue.isEmpty)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 22))
                .foregroundStyle(filter.isActive ? Theme.panel.accent : Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .glassCircle()
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More")
        .accessibilityIdentifier("rearrange.insert.more")
    }
}
