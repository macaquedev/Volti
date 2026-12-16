import SwiftUI

/// Full-screen button editor: a page copy to place the button on, and its settings beside it.
struct ButtonsScreen: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var page = 0
    @State private var point: CGPoint?
    @State private var action: ButtonAction?
    @State private var value = ""
    @State private var label = ""
    @State private var isRing = false
    @State private var choosingAction = false

    var body: some View {
        if let reader = tabs.active, let scoreID = reader.score.id {
            VStack(spacing: 0) {
                PlacementHeader(title: "Buttons",
                                about: "Tap the page where the button should sit, choose what it does, then tap + to add another or Save. Tap a button while reading to run it; touch and hold it to delete.",
                                canAdd: isComplete,
                                add: { commit(reader, scoreID: scoreID) },
                                save: { commit(reader, scoreID: scoreID); shell.dismissPanel() })
                PlacementPage(reader: reader, page: $page, point: $point, colour: Color(action?.category.colour ?? .systemGray),
                              existing: reader.buttons.filter { $0.page == page }.map { CGPoint(x: $0.x, y: $0.y) },
                              showsSeek: false) { cardSize in
                    settings(reader)
                        .frame(width: cardSize.width, height: cardSize.height)
                        .background(.black, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .padding(.horizontal, 27).padding(.bottom, 20)
            }
            .background(Theme.panel.card.ignoresSafeArea())
            .onAppear { page = reader.physicalPage }
        }
    }

    private var isComplete: Bool {
        guard point != nil, let action else { return false }
        switch action {
        case .tempo: return Double(value) != nil
        case .goTo: return Int(value) != nil
        case .openLink: return URL(string: value)?.scheme != nil
        default: return true
        }
    }

    private func commit(_ reader: ReaderModel, scoreID: Int64) {
        guard let point, let action else { return }
        reader.addButton(PageButton(scoreID: scoreID, page: page, x: point.x, y: point.y, action: action,
                                    value: action.needsValue ? value : "", label: label, isRing: isRing))
        self.point = nil
    }

    @ViewBuilder
    private func settings(_ reader: ReaderModel) -> some View {
        if choosingAction {
            actionList
        } else {
            VStack(spacing: 0) {
                Text("Button Settings").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                    .frame(height: 83, alignment: .top).padding(.top, 21)
                VStack(spacing: 0) {
                    Button { choosingAction = true } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Action")
                                Text(action?.category.title ?? "None").font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.panel.secondaryText)
                        }
                    }
                    .frame(height: 71)
                    .accessibilityIdentifier("menu.buttons.action")
                    Divider()
                    HStack {
                        Text("Label")
                        Spacer()
                        TextField("", text: $label).multilineTextAlignment(.trailing).frame(maxWidth: 200)
                            .accessibilityIdentifier("menu.buttons.label")
                    }
                    .frame(height: 52)
                    Divider()
                    HStack {
                        Text("Appearance")
                        Spacer()
                        Picker("Appearance", selection: $isRing) {
                            Image(systemName: "minus.circle").tag(false)
                            Image(systemName: "circle.circle").tag(true)
                        }
                        .pickerStyle(.segmented).frame(width: 100)
                    }
                    .frame(height: 52)
                }
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                .padding(.horizontal, 16)
                .background(Color(white: 0.11))
                if action?.category == .navigation { navigationChoices(reader) }
                if let action, action.needsValue { valueField(action) }
                Spacer()
            }
        }
    }

    private func navigationChoices(_ reader: ReaderModel) -> some View {
        VStack(spacing: 0) {
            ForEach(ButtonAction.Category.navigation.navigationActions) { choice in
                Button { action = choice; if choice == .goTo, value.isEmpty { value = "\(page + 1)" } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: choice.symbol).foregroundStyle(Theme.panel.accent).frame(width: 24)
                        Text(choice.title)
                        Spacer()
                        if action == choice { Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent) }
                    }
                    .padding(.horizontal, 16).frame(height: 50)
                }
                .accessibilityIdentifier("menu.buttons.\(choice.rawValue)")
                Divider().padding(.leading, 54)
            }
        }
        .foregroundStyle(Theme.panel.primaryText)
        .background(Color(white: 0.11))
        .padding(.top, 20)
    }

    private func valueField(_ action: ButtonAction) -> some View {
        HStack {
            Text(action == .tempo ? "Tempo (bpm)" : action == .goTo ? "Page" : "Address")
            TextField("", text: $value).multilineTextAlignment(.trailing)
                .keyboardType(action == .openLink ? .URL : .numberPad)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("menu.buttons.value")
        }
        .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
        .padding(.horizontal, 16).frame(height: 50)
        .background(Color(white: 0.11))
        .padding(.top, 20)
    }

    private var actionList: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Action").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                HStack {
                    CircleIconButton(symbol: "chevron.left", label: "Back", size: 34) { choosingAction = false }
                    Spacer()
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 64)
            ForEach(ButtonAction.Category.allCases) { category in
                Button {
                    if action?.category != category { action = category.defaultAction; value = category == .tempo ? "120" : "" }
                    choosingAction = false
                } label: {
                    HStack {
                        Text(category.title)
                        Spacer()
                        Circle().fill(Color(category.defaultAction.category.colour).opacity(0.7)).frame(width: 14, height: 14)
                    }
                    .padding(.horizontal, 16).frame(height: 50)
                }
                .accessibilityIdentifier("menu.buttons.category.\(category.rawValue)")
                Divider()
            }
            .foregroundStyle(Theme.panel.primaryText)
            Spacer()
        }
    }
}
