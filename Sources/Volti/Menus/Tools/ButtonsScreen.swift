import SwiftUI

/// Keep the original marker untouched until Save, including its physical page and position.
struct PageButtonDraft {
    let original: PageButton?
    var category: ButtonAction.Category?
    var navigation: ButtonAction?
    var destination: ButtonDestination?
    var pageInput: String?
    var tempoInput: String?
    var value = ""
    var delay = ""
    var midi = MIDIButtonValue(commands: [])
    var pitch = PitchButtonValue()
    var label = ""
    var isRing = false

    init(editing button: PageButton? = nil, lastCategory: ButtonAction.Category? = nil) {
        original = button
        guard let button else {
            if let lastCategory { select(lastCategory) }
            return
        }
        label = button.label
        isRing = button.isRing
        category = button.action.category
        if category == .navigation { navigation = button.action }
        switch button.action {
        case .metronome:
            if let settings = MetronomeButtonValue.read(button.value) {
                value = settings.tempo == 0 ? "" : String(settings.tempo)
                delay = settings.delay == 0 ? "" : MetadataValues.formatDuration(settings.delay)
            }
        case .pitch:
            pitch = PitchButtonValue.read(button.value) ?? PitchButtonValue()
        case .midi:
            if let stored = MIDIButtonValue.read(button.value) { midi = stored }
        case .goTo:
            if var target = ButtonDestination(encoded: button.value) {
                // Keep the item visible even when a shorter revision invalidates its page number.
                if target.offset >= 0, target.offset < Int.max { value = String(target.offset + 1) }
                target.offset = 0
                destination = target
            } else if ButtonDestination.legacyPage(button.value) != nil {
                destination = ButtonDestination(scoreID: button.scoreID)
                value = button.value
            }
        case .seekAudio, .playAudio:
            if let audio = AudioButtonValue(encoded: button.value) {
                value = MetadataValues.formatDuration(audio.time)
                delay = audio.delay == 0 ? "" : MetadataValues.formatDuration(audio.delay)
            } else {
                value = button.value
            }
        default: value = button.value
        }
    }

    var action: ButtonAction? { category == .navigation ? navigation : category?.actions.first }

    private func seconds(_ text: String) -> Int? {
        text.isEmpty ? 0 : MetadataValues.parseDuration(text, allowingZero: true)
    }

    var audioTime: Int? { seconds(value) }
    var delaySeconds: Int? { seconds(delay) }

    mutating func select(_ choice: ButtonAction.Category) {
        guard category != choice else { return }
        category = choice
        navigation = nil
        destination = nil
        pageInput = nil
        tempoInput = nil
        delay = ""
        midi.commands = []
        pitch = PitchButtonValue()
        switch choice {
        case .seekAudio, .playAudio: value = "0"
        default: value = ""
        }
    }

    mutating func chooseDestination(_ item: ButtonDestination?) {
        destination = item
        pageInput = nil
        value = item == nil ? "" : "1"
    }

    // Keep raw typing visible until Return while Save uses the bounded page.
    // Never silently move a stored destination when its score becomes shorter.
    mutating func editPage(_ text: String, pageCount: Int) {
        pageInput = text
        guard pageCount > 0, let number = Int(text.isEmpty ? "1" : text) else {
            value = ""
            return
        }
        value = String(min(pageCount, max(1, number)))
    }

    func buttonValue(available: (ButtonDestination) -> Bool) -> String? {
        guard let action else { return nil }
        switch action {
        case .midi:
            guard midi.hasUniqueIDs else { return nil }
            if let original, original.action == .midi {
                // Keep the original bytes on label and appearance edits, even
                // for an unreadable command list that projects to no rows.
                let stored = MIDIButtonValue.read(original.value)
                if stored == midi || (stored == nil && midi.commands.isEmpty) { return original.value }
            }
            return midi.encoded
        case .metronome:
            guard let bpm = Int(value.isEmpty ? "0" : value), bpm >= 0, let delaySeconds else { return nil }
            let settings = MetronomeButtonValue(tempo: bpm, delay: delaySeconds)
            if let original, original.action == .metronome,
               (MetronomeButtonValue.read(original.value) ?? MetronomeButtonValue()) == settings {
                return original.value
            }
            return settings == MetronomeButtonValue() ? "" : settings.encoded
        case .pitch:
            guard pitch.isValid else { return nil }
            if let original, original.action == .pitch,
               (PitchButtonValue.read(original.value) ?? PitchButtonValue()) == pitch {
                return original.value
            }
            return pitch == PitchButtonValue() ? "" : pitch.encoded
        case .tempo: return value.isEmpty || Double(value)?.isFinite == true ? value : nil
        case .note: return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        case .openLink: return URL(string: value)?.scheme != nil ? value : nil
        case .goTo:
            guard var target = destination, let number = Int(value), number > 0 else { return nil }
            target.offset = number - 1
            guard available(target) else { return nil }
            if let original, original.action == .goTo {
                if ButtonDestination(encoded: original.value) == target { return original.value }
                if target.scoreID == original.scoreID, target.bookmarkID == nil,
                   ButtonDestination.legacyPage(original.value) == target.offset { return original.value }
            }
            return target.encoded
        case .seekAudio, .playAudio:
            guard let time = audioTime, let seconds = delaySeconds else { return nil }
            let audio = AudioButtonValue(time: time, delay: seconds)
            if let original, AudioButtonValue(encoded: original.value) == audio { return original.value }
            return audio.encoded
        default: return original?.action == action ? original?.value : ""
        }
    }

    // Compare the editable projection, independent of whether the owner or
    // destination still exists. An invalid edit can still be discarded.
    var hasUnsavedChanges: Bool {
        guard let original else { return false }
        guard action == original.action, label == original.label, isRing == original.isRing else { return true }
        let initial = Self(editing: original)
        switch original.action {
        case .pitch: return pitch != initial.pitch
        case .midi: return midi != initial.midi
        case .goTo: return destination != initial.destination || value != initial.value
        case .metronome:
            let bpm = value.isEmpty ? "0" : value
            return bpm != (initial.value.isEmpty ? "0" : initial.value) || delaySeconds != initial.delaySeconds
        case .playAudio, .seekAudio:
            if value == initial.value && delay == initial.delay { return false }
            guard let audioTime, let delaySeconds else { return true }
            return audioTime != initial.audioTime || delaySeconds != initial.delaySeconds
        case .tempo, .note, .openLink: return value != initial.value
        case .nextScore, .previousScore, .partialTurn, .fullTurn: return false
        }
    }

    func updatedButton(available: (ButtonDestination) -> Bool) -> PageButton? {
        guard var edited = original, let action, let value = buttonValue(available: available) else { return nil }
        edited.action = action
        edited.value = value
        edited.label = label
        edited.isRing = isRing
        return edited
    }
}

struct ButtonsScreen: View {
    // Reopen the last category for this session without reusing its target or label.
    @MainActor private static var lastCategory: ButtonAction.Category?
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var draft: PageButtonDraft
    @State private var ownerID: UUID?
    @State private var page = 0
    @State private var point: CGPoint?
    @State private var choosingAction = false
    @State private var choosingItem = false
    @State private var confirmingDelete = false
    @State private var confirmDiscard = false
    @State private var choosingPitch = false
    @FocusState private var editing: Field?

    private enum Field { case label, value, delay }

    init(editing button: PageButton? = nil) {
        _draft = State(initialValue: PageButtonDraft(editing: button, lastCategory: Self.lastCategory))
    }

    var body: some View {
        Group {
            if draft.original != nil {
                settings
            } else if let reader = tabs.active, let scoreID = reader.score.documentID {
                placementWithKeypad(reader, scoreID: scoreID)
            }
        }
        .onAppear {
            guard ownerID == nil, let reader = tabs.active else { return }
            ownerID = reader.id
            page = reader.physicalPage
        }
        .fullScreenCover(isPresented: $choosingItem) {
            CenteredCard(width: 580, height: 658) {
                let current = library.score(id: tabs.active?.score.id)
                TemplateScorePicker(mode: .destination(current: current, { item in
                    draft.chooseDestination(item)
                    choosingItem = false
                }), cancel: { choosingItem = false })
            }
            .ignoresSafeArea(.container)
            .background(Theme.panel.scrim.ignoresSafeArea().onTapGesture { choosingItem = false })
            .panelOverlay()
        }
    }

    // Measure the visible viewport outside the keyboard override. The iPad MIDI
    // keypad fits below both cards in portrait. Retain keyboard avoidance for
    // the label field, the held editor and any viewport where it would overlap.
    private func placementWithKeypad(_ reader: ReaderModel, scoreID: Int64) -> some View {
        let keypad = draft.action == .midi && editing == nil && UIDevice.current.userInterfaceIdiom == .pad
        return GeometryReader { visible in
            GeometryReader { full in
                // PlacementPage centers a pair of 612:800 cards in the available columns.
                let cardHeight = full.size.width / 2 * 800 / 612
                let bottom = (full.size.height + cardHeight) / 2
                placement(reader, scoreID: scoreID)
                    .frame(height: bottom <= visible.size.height ? full.size.height : visible.size.height)
            }
            .ignoresSafeArea(.keyboard, edges: keypad ? .bottom : [])
        }
    }

    private func placement(_ reader: ReaderModel, scoreID: Int64) -> some View {
        VStack(spacing: 0) {
            PlacementHeader(title: "Buttons",
                            about: "Buttons let you run an action as you read. Tap a spot on the page, then choose an action and adjust its settings. Touch and hold a saved button to edit it.",
                            canAdd: point != nil && draft.buttonValue(available: available) != nil, horizontalInset: 10,
                            add: {
                                if commit(reader, scoreID: scoreID), draft.action == .pitch {
                                    draft.pitch.style = .default
                                }
                            },
                            save: { if commit(reader, scoreID: scoreID) { shell.dismissPanel() } })
            PlacementPage(reader: reader, page: $page, point: $point, colour: Color(draft.category?.colour ?? .systemGreen),
                          existing: reader.buttonCenters(on: page),
                          showsSeek: false) { size in
                settings
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.panel.controlOutline))
            }
            .padding(.horizontal, 28).padding(.bottom, 20)
        }
        .background(Theme.panel.editorBackground.ignoresSafeArea())
    }

    private func available(_ target: ButtonDestination) -> Bool { library.buttonItem(target) != nil }

    @discardableResult
    private func commit(_ reader: ReaderModel, scoreID: Int64) -> Bool {
        guard ownerID == reader.id, tabs.active === reader, let point, let action = draft.action,
              let value = draft.buttonValue(available: available) else { return false }
        let button = PageButton(scoreID: scoreID, page: page, x: point.x, y: point.y, action: action,
                                value: value, label: draft.label, isRing: draft.isRing)
        guard reader.commit(.addButton(button)) else { return false }
        Self.lastCategory = draft.category
        self.point = nil
        return true
    }

    private var owner: ReaderModel? {
        guard let original = draft.original, let reader = tabs.active, reader.id == ownerID,
              reader.score.documentID == original.scoreID, reader.buttons.contains(original) else { return nil }
        return reader
    }

    private var editorHeader: some View {
        CardHeader(title: "Button Settings", topInset: 10, horizontalInset: 10, height: 64) {
            CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22, fill: Theme.panel.headerControl) {
                if draft.hasUnsavedChanges { confirmDiscard = true }
                else { shell.dismissPanel() }
            }
            .background {
                PanelPrompt(isPresented: $confirmDiscard, title: "Are you sure?", action: "Do Not Save",
                            destructive: true, style: .actionSheet) { _ in
                    guard case .editButton(let presented)? = shell.panels.panel,
                          presented == draft.original, shell.panels.sharing == nil else { return }
                    shell.dismissPanel()
                }
            }
        } trailing: {
            FilledCheckButton(label: "Save", isEnabled: owner != nil && draft.buttonValue(available: available) != nil) {
                guard let original = draft.original, let updated = draft.updatedButton(available: available),
                      let owner, owner.commit(.updateButton(from: original, to: updated)) else { return }
                shell.dismissPanel()
            }
            .accessibilityIdentifier("menu.buttons.save")
        }
    }

    private var deleteControl: some View {
        CircleIconButton(symbol: "trash", label: "Delete", iconSize: 22,
                         tint: Theme.status.destructive, fill: Theme.panel.headerControl) {
            confirmingDelete = true
        }
        .accessibilityIdentifier("menu.buttons.delete")
        .disabled(owner == nil || Restrictions.preventsDeleting)
        .confirmationDialog("Are you sure?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard !Restrictions.preventsDeleting, let original = draft.original, let owner,
                      owner.commit(.removeButton(original)) else { return }
                shell.dismissPanel()
            }
        }
        .padding(10)
    }

    private var surface: Color { draft.original == nil ? Theme.panel.inset : Theme.panel.card }
    private var rowInset: CGFloat { draft.original == nil ? 20 : 16 }
    private var separatorColour: Color { Theme.panel.ink.opacity(draft.original == nil ? 0.125 : 0.095) }

    // The rules sit inside the 52-point rows. Stacking dividers between
    // navigation buttons adds a pixel to each step on a 2× display.
    private var separator: some View {
        separatorColour.frame(height: 1).allowsHitTesting(false)
    }

    private var groupBackground: some View {
        (draft.original == nil ? Theme.panel.card : Theme.panel.group)
            .overlay(alignment: .top) { separator }
            .overlay(alignment: .bottom) { separator }
    }

    private var settings: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 35) {
                    basicSettings
                    if draft.category == .navigation { navigationChoices }
                    if draft.action == .pitch {
                        pitchSettings
                    } else if let action = draft.action {
                        options(action).background(groupBackground)
                    }
                }
                .padding(.vertical, 35)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top, spacing: 0) {
                Group {
                    if draft.original == nil { heading("Button Settings") } else { editorHeader }
                }
                .background(surface)
            }
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                if draft.original != nil { deleteControl }
            }
            .background(surface)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $choosingAction) { actionList }
        }
        .buttonStyle(.plain)
        .font(.system(size: 17))
        .foregroundStyle(Theme.panel.primaryText)
        .onChange(of: draft.category) { choosingPitch = false }
        .onChange(of: editing) { old, current in
            if old == .delay, let seconds = draft.delaySeconds {
                draft.delay = seconds == 0 ? "" : MetadataValues.formatDuration(seconds)
            }
            if current == .value, draft.action == .metronome, draft.value.isEmpty {
                draft.tempoInput = "0"
            }
            if old == .value {
                draft.pageInput = nil
                draft.tempoInput = nil
            }
            if old == .value, draft.action == .playAudio || draft.action == .seekAudio, let time = draft.audioTime {
                draft.value = MetadataValues.formatDuration(time)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 17, weight: .semibold))
            .frame(maxWidth: .infinity).frame(height: 64)
            .overlay(alignment: .leading) {
                if choosingAction {
                    CircleIconButton(symbol: "chevron.left", label: "Back") { choosingAction = false }
                        .padding(.leading, 10)
                }
            }
    }

    private var basicSettings: some View {
        VStack(spacing: 0) {
            Button { choosingAction = true } label: {
                HStack {
                    detail("Action", draft.category?.title ?? "None")
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.panel.tertiaryText)
                        .frame(width: 12)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("menu.buttons.action")
            .overlay(alignment: .bottom) { separator }
            field("Label", text: $draft.label, id: .label)
                .overlay(alignment: .bottom) { separator }
            HStack {
                Text("Appearance")
                Spacer()
                Picker("Appearance", selection: $draft.isRing) {
                    Image(systemName: "minus.circle").accessibilityLabel("Centered label").tag(false)
                    Image(systemName: "circle.circle").accessibilityLabel("Label at top").tag(true)
                }
                .pickerStyle(.segmented).frame(width: 77)
            }
            .frame(height: 52)
        }
        .padding(.horizontal, rowInset)
        .background(groupBackground)
    }

    private func detail(_ title: String, _ subtitle: String, selected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(subtitle).font(.system(size: 15)).lineLimit(1)
                .foregroundStyle(selected ? Theme.panel.accent : Theme.panel.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 72.5)
    }

    private func choiceRow(_ title: String, symbol: String, selected: Bool, last: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 20))
                    .foregroundStyle(Theme.panel.accent).frame(width: 24)
                Text(title)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent).frame(width: 24)
                }
            }
            .frame(height: 52).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .bottom) {
            if !last { separator.padding(.leading, 40) }
        }
    }

    private var navigationChoices: some View {
        VStack(spacing: 0) {
            ForEach(ButtonAction.Category.navigation.actions) { choice in
                choiceRow(choice.title, symbol: choice.symbol, selected: draft.navigation == choice,
                          last: choice == .goTo) { draft.navigation = choice }
                    .accessibilityIdentifier("menu.buttons.\(choice.rawValue)")
            }
        }
        .padding(.horizontal, rowInset)
        .background(groupBackground)
    }

    @ViewBuilder
    private var pitchSettings: some View {
        VStack(spacing: 0) {
            Button { choosingPitch.toggle() } label: {
                detail("Pitch", draft.pitch.summary, selected: true).contentShape(Rectangle())
            }
            .accessibilityIdentifier("menu.buttons.pitch")
            .padding(.horizontal, rowInset)
            if choosingPitch {
                ButtonPitchWheel(selection: $draft.pitch)
                    .frame(height: 216)
                    .overlay(alignment: .top) { separator.padding(.horizontal, rowInset) }
            }
        }
        .background(groupBackground)
        VStack(spacing: 0) {
            ForEach(PitchButtonValue.Style.allCases, id: \.self) { style in
                choiceRow(style.title, symbol: style.symbol, selected: draft.pitch.style == style,
                          last: style == .continuousTone) { draft.pitch.style = style }
                    .accessibilityIdentifier("menu.buttons.pitch.\(style.rawValue)")
            }
        }
        .padding(.horizontal, rowInset)
        .background(groupBackground)
    }

    @ViewBuilder
    private func options(_ action: ButtonAction) -> some View {
        switch action {
        case .goTo: destinationSettings
        case .midi:
            MIDIButtonCommands(commands: $draft.midi.commands, buttonSeparator: separatorColour)
        case .metronome:
            VStack(spacing: 0) {
                delayField.overlay(alignment: .bottom) { separator.padding(.horizontal, rowInset) }
                tempoField("Current")
            }
        case .seekAudio, .playAudio:
            if action == .playAudio { delayField }
            field("Time", text: numeric($draft.value, .duration), keyboard: .numberPad)
        case .note: field("Note", text: $draft.value)
        case .tempo: tempoField("Revert")
        case .openLink: field("Link", text: $draft.value, keyboard: .URL)
        default: EmptyView()
        }
    }

    private func numeric(_ text: Binding<String>, _ type: MetadataField) -> Binding<String> {
        Binding(get: { text.wrappedValue }, set: { text.wrappedValue = type.editing($0, previous: text.wrappedValue) })
    }

    private var delayField: some View {
        field("Delay", text: numeric($draft.delay, .duration), id: .delay, keyboard: .numberPad, placeholder: "None")
    }

    private func tempoField(_ placeholder: String) -> some View {
        // Keep the digits visible while editing, but let Save use the same
        // committed tempo even if the field has not yet resigned focus.
        let action = draft.action
        let text = Binding<String>(
            get: { draft.tempoInput ?? draft.value },
            set: { input in
                guard draft.action == action else { return }
                let previous = draft.tempoInput ?? draft.value
                guard input != previous else { return }
                var digits = MetadataField.tempo.editing(input, previous: previous)
                guard digits != previous else { return }
                if previous == "0", digits.count > 1, digits.first == "0" { digits.removeFirst() }
                draft.tempoInput = digits
                draft.value = MetadataField.tempo.committed(digits, restoring: "")
            }
        )
        return field("Tempo", text: text, keyboard: .numberPad, placeholder: placeholder)
    }

    private var destinationSettings: some View {
        let item = draft.destination.flatMap(library.buttonItem)
        return VStack(spacing: 0) {
            HStack {
                Button { choosingItem = true } label: {
                    detail("Item", item?.bookmark?.title ?? item?.score.title ?? "Choose...", selected: item != nil)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("menu.buttons.item")
                if item != nil { clear("Item") { draft.chooseDestination(nil) } }
            }
            .padding(.horizontal, rowInset)
            .overlay(alignment: .bottom) {
                if item != nil { separator.padding(.horizontal, rowInset) }
            }
            if let item {
                field("Page", text: Binding(
                    get: { draft.pageInput ?? draft.value },
                    set: { draft.editPage($0, pageCount: item.score.pageCount) }
                ), keyboard: .numberPad)
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, id: Field = .value,
                       keyboard: UIKeyboardType = .default, placeholder: String = "") -> some View {
        HStack(spacing: 4) {
            Text(title)
            TextField("", text: text, prompt: Text(placeholder)
                .foregroundColor(editing == id ? Theme.panel.placeholderText : Theme.panel.accent))
                .keyboardType(keyboard).multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .foregroundStyle(Theme.panel.accent)
                .focused($editing, equals: id)
                .onSubmit { editing = nil }
                .accessibilityLabel(title)
                .accessibilityIdentifier("menu.buttons.\(id)")
            if editing == id && !text.wrappedValue.isEmpty { clear(title) { text.wrappedValue = "" } }
        }
        .frame(height: 52)
        .padding(.horizontal, id == .label ? 0 : rowInset)
    }

    private func clear(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.panel.secondaryText)
                .frame(width: 30, height: 44)
        }
        .accessibilityLabel("Clear \(title)")
    }

    private var actionSeparator: some View {
        Theme.panel.ink.opacity(draft.original == nil ? 0.165 : 0.125).frame(height: 1)
    }

    private var actionList: some View {
        VStack(spacing: 0) {
            heading("Action")
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ButtonAction.Category.allCases) { category in
                        Button {
                            draft.select(category)
                            if draft.original == nil { choosingAction = false }
                        } label: {
                            HStack {
                                Text(category.title)
                                Spacer()
                                if draft.original != nil, draft.category == category {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent)
                                }
                                Circle().fill(Color(category.colour).opacity(0.3)).frame(width: 24, height: 24)
                            }
                            .frame(height: 52).contentShape(Rectangle())
                        }
                        .disabled(category.actions.isEmpty)
                        .accessibilityIdentifier("menu.buttons.category.\(category.rawValue)")
                        actionSeparator
                    }
                }
                .overlay(alignment: .top) { actionSeparator }
                .padding(.horizontal, rowInset)
            }
        }
        .background(surface)
        .toolbar(.hidden, for: .navigationBar)
    }
}

private extension PitchButtonValue.Style {
    var symbol: String {
        switch self {
        case .default: "arrow.uturn.backward.circle"
        default: sustained ? "infinity.circle" : "arrow.right.circle"
        }
    }
}

private extension PitchButtonValue {
    static func name(_ index: Int?) -> String {
        guard let index, PitchName.sharps.indices.contains(index) else { return "Default" }
        let name = PitchName.sharps[index]
        guard name.hasSuffix("#"), index + 1 < PitchName.sharps.count else { return name }
        return "\(name.dropLast())♯/\(PitchName.sharps[index + 1])♭"
    }

    var summary: String {
        Self.name(pitchClass) + (octaveShift == 0 ? "" : octaveShift > 0 ? " +" : " -")
    }
}

/// The two components share a single selection band. Default has no octave override.
private struct ButtonPitchWheel: UIViewRepresentable {
    @Binding var selection: PitchButtonValue

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.accessibilityIdentifier = "menu.buttons.pitch.wheel"
        picker.selectRow(selection.pitchClass.map { $0 + 1 } ?? 0, inComponent: 0, animated: false)
        picker.selectRow(selection.octaveShift + 1, inComponent: 1, animated: false)
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {}

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        @Binding private var selection: PitchButtonValue

        init(selection: Binding<PitchButtonValue>) { _selection = selection }

        func numberOfComponents(in pickerView: UIPickerView) -> Int { 2 }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            component == 0 ? PitchName.sharps.count + 1 : 3
        }

        func pickerView(_ pickerView: UIPickerView, attributedTitleForRow row: Int,
                        forComponent component: Int) -> NSAttributedString? {
            let text = component == 0 ? PitchButtonValue.name(row - 1) : ["-1", "0", "+1"][row]
            let dim = component == 1 && selection.pitchClass == nil
            return NSAttributedString(string: text, attributes: [.foregroundColor: dim ? UIColor.tertiaryLabel : UIColor.label])
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            if component == 0 {
                let wasDefault = selection.pitchClass == nil
                selection.pitchClass = row == 0 ? nil : row - 1
                if wasDefault != (row == 0) { pickerView.reloadComponent(1) }
            } else if selection.pitchClass != nil {
                selection.octaveShift = row - 1
            }
            if selection.pitchClass == nil {
                selection.octaveShift = 0
                pickerView.selectRow(1, inComponent: 1, animated: true)
            }
        }
    }
}
