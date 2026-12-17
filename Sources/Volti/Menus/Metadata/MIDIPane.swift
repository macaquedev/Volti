import Foundation

enum MIDISegment: String, CaseIterable {
    case open = "Open", send = "Send", presets = "Presets"

    static func visible(single: Bool) -> [Self] {
        single ? allCases : [.send, .presets]
    }

    var kinds: [MIDICommand.Kind] {
        MIDICommand.Kind.allCases.filter { self != .open || $0 != .delay }
    }

    func blank(_ kind: MIDICommand.Kind) -> MIDICommand {
        self == .open ? MIDICommand(openKind: kind) : MIDICommand(kind: kind)
    }
}

extension MIDICommand.Kind {
    var pickerTitle: String {
        switch self {
        case .program: "Program Change"
        case .control: "Control Change"
        case .hex: "Hex Codes"
        case .song: "Song Select"
        case .delay: "Delay"
        }
    }

    var rowHeight: CGFloat { self == .hex ? 96.5 : 66.5 }

    var fieldTitle: String { self == .delay ? "Delay (Milliseconds)" : pickerTitle }
}

extension MIDIPreset {
    static let defaultName = "My Preset"

    static func newName(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultName : trimmed
    }

    /// Confirm the same entry the user saw, even if another preset has the same name.
    func removing(from presets: [Self]) -> [Self]? {
        guard let index = presets.firstIndex(of: self) else { return nil }
        var updated = presets
        updated.remove(at: index)
        return updated
    }
}

extension ScoreMIDI {
    mutating func add(_ command: MIDICommand, to segment: MIDISegment) {
        switch segment {
        case .open:
            guard open == nil, segment.kinds.contains(command.kind) else { return }
            open = command
        case .send:
            send.append(command)
        case .presets: break
        }
    }
}

/// The explicit button picker requests the first input once, by row identity.
struct MIDIButtonFocus {
    enum Field { case channel, song, delay, hex }
    var pending: UUID?

    mutating func take(_ field: Field, for command: MIDICommand) -> Bool {
        guard pending == command.id else { return false }
        let target: Field = switch command.kind {
        case .program, .control: .channel
        case .song: .song
        case .delay: .delay
        case .hex: .hex
        }
        guard target == field else { return false }
        pending = nil
        return true
    }
}

enum MIDIInputLayout {
    case decimal, hexadecimal

    var rows: [[String]] {
        switch self {
        case .decimal:
            [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"],
             ["keyboard.chevron.compact.down", "0", "delete.left"]]
        case .hexadecimal:
            [["0", "1", "2", "3", "delete.left"], ["4", "5", "6", "7", "\n"],
             ["8", "9", "A", "B", " "], ["C", "D", "E", "F", "keyboard.chevron.compact.down"]]
        }
    }

    enum Action: Equatable {
        case insert(String), delete, dismiss

        init(_ key: String) {
            switch key {
            case "delete.left": self = .delete
            case "keyboard.chevron.compact.down": self = .dismiss
            default: self = .insert(key)
            }
        }
    }

    // Estimated from five deletions in an 840 ms press, including touch-down.
    static let deleteDelay = Duration.milliseconds(440)
    static let deleteInterval = Duration.milliseconds(100)

    var spacing: CGFloat { self == .hexadecimal ? 2 : 1 }
    var size: CGSize {
        self == .hexadecimal ? CGSize(width: 318, height: 186) : CGSize(width: 320, height: 192)
    }
}

enum MIDIGrid {
    // UIKit reserves 32pt for the delete control and 44pt for a reorder handle.
    static let handle: CGFloat = 44
    static let leadingInset = handle - 32

    // Move both native editing controls out with the separator, keeping fields centered.
    static let separatorInset: CGFloat = 20
    static let buttonOutset = separatorInset - 16
}

import SwiftUI

private extension MetadataEditor {
    var paneMIDI: ScoreMIDI {
        get { isSingle ? midi : batchMIDI.draft }
        set {
            if isSingle { midi = newValue }
            else { batchMIDI.draft = newValue }
        }
    }
}

struct MIDIAddButton: View {
    @Bindable var editor: MetadataEditor
    let segment: MIDISegment

    var body: some View {
        if editor.isSingle || segment != .send || !editor.batchMIDI.offersReplacement {
            let enabled = editor.isSingle ? segment != .open || editor.midi.open == nil : editor.batchMIDI.isEditable
            CircleIconButton(symbol: "plus", label: "Add", iconSize: 22,
                             tint: enabled ? Theme.panel.primaryText : Theme.panel.disabledLabel,
                             fill: Theme.panel.ink.opacity(0.12)) {
                editor.midiAddRequest += 1
            }
            .disabled(!enabled || Restrictions.preventsMetadataEditing)
            .accessibilityIdentifier("menu.metadata.midi.add")
        } else {
            HStack(spacing: 8) {
                Button { editor.midiAddRequest += 1 } label: {
                    Image(systemName: "plus").font(.system(size: 22))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add")
                .accessibilityIdentifier("menu.metadata.midi.add")
                Menu {
                    Button("Append", systemImage: "trash.slash") {
                        editor.batchMIDI.mode = .append
                    }
                    Button("Replace", systemImage: "trash", role: .destructive) {
                        editor.batchMIDI.mode = .replace
                    }
                } label: {
                    Image(systemName: editor.batchMIDI.mode == .append ? "trash.slash" : "trash")
                        .font(.system(size: 19))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(editor.batchMIDI.mode == .append ? "Append" : "Replace")
                .accessibilityIdentifier("menu.metadata.midi.mode")
            }
            .tint(Theme.panel.primaryText)
            .foregroundStyle(Theme.panel.primaryText)
            .background(Theme.panel.ink.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
            .disabled(!editor.batchMIDI.isEditable || Restrictions.preventsMetadataEditing)
        }
    }
}

struct MIDIPane: View {
    @Bindable var editor: MetadataEditor
    @Binding var segment: MIDISegment
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""
    @State private var adding = false
    @State private var naming = false
    @State private var useCurrent = false
    @State private var presets: [MIDIPreset] = []
    @State private var selected: MIDIPreset?
    @State private var pendingDelete: MIDIPreset?
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 7) {
            if segment == .presets && !editor.isSingle {
                FindField(text: $query, prompt: "Search", identifier: "menu.metadata.midi.search", glass: true)
                    .padding(.horizontal, 20)
            }
            segments
            switch segment {
            case .open:
                MIDICommandList(commands: Binding(
                    get: { editor.midi.open.map { [$0] } ?? [] },
                    set: { editor.midi.open = $0.first }
                ), reorder: false)
            case .send:
                MIDICommandList(commands: $editor.paneMIDI.send, preset: presets.first { $0.id == editor.paneMIDI.presetID }) {
                    editor.paneMIDI.presetID = nil
                }
            case .presets:
                presetList.disabled(!editor.isSingle && !editor.batchMIDI.isEditable)
            }
        }
        .padding(.top, 7)
        .disabled(saving || Restrictions.preventsMetadataEditing)
        .task {
            do {
                let loaded = try await app.store.midiPresets()
                if !Task.isCancelled { presets = loaded }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .onChange(of: editor.midiAddRequest) {
            guard !saving else { return }
            if !editor.isSingle && segment == .presets && editor.paneMIDI.send.isEmpty {
                useCurrent = false
                naming = true
            } else {
                adding = true
            }
        }
        .background {
            if segment == .presets {
                PanelPrompt(isPresented: $adding, title: "New Preset", action: "Blank Preset",
                            style: .actionSheet, centerInWindow: true,
                            alternative: .init(title: "Use Current Commands") { _ in
                                useCurrent = true
                                naming = true
                            }) { _ in
                    useCurrent = false
                    naming = true
                }
            } else {
                MIDICommandPicker(isPresented: $adding, segment: segment) { command in
                    editor.paneMIDI.add(command, to: segment)
                }
                .id(segment)
            }
        }
        .background {
            MIDINamePrompt(isPresented: $naming, name: "") { name in
                let preset = MIDIPreset(name: name, commands: useCurrent ? editor.paneMIDI.send : [])
                save(presets + [preset])
            }
        }
        .fullScreenCover(item: $selected) { preset in
            MIDIPresetEditor(draft: preset) { updated in
                try await replace(presets.map { $0.id == updated.id ? updated : $0 })
            }.panelOverlay()
        }
        .alert("MIDI Presets", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var segments: some View {
        HStack(spacing: 0) {
            ForEach(MIDISegment.visible(single: editor.isSingle), id: \.self) { item in
                let active = segment == item
                Button { segment = item } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.black : Theme.panel.primaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .background(active ? Theme.panel.accent : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.panel.selectedRow, in: Capsule())
    }

    private var presetList: some View {
        let matches = query.isEmpty ? presets : presets.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return List {
            ForEach(matches) { preset in
                HStack(spacing: 0) {
                    Button {
                        editor.paneMIDI.presetID = preset.id
                        segment = .send
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                            Text(preset.commands.count == 1 ? "1 entry" : "\(preset.commands.count) entries")
                                .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                        }
                        .frame(maxWidth: .infinity, minHeight: 68.5, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .disabled(!editor.isSingle && !editor.batchMIDI.canEditPreset)
                    Button { selected = preset } label: {
                        Image(systemName: "info.circle").font(.system(size: 21))
                            .foregroundStyle(Theme.panel.accent)
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Info")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .midiRow(first: preset.id == matches.first?.id, editing: false)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button { pendingDelete = preset } label: {
                        PanelActionLabel("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
        }
        .darkPanelList()
        .background {
            // The prompt resets the binding before invoking the selected action.
            let target = pendingDelete
            PanelPrompt(isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), title: "Delete “\(target?.name ?? "")”", message: "Are you sure?",
                        action: "Delete", destructive: true, style: .actionSheet, centerInWindow: true,
                        // The popover hides UIKit’s cancel action but still uses it for outside taps.
                        alternative: sizeClass == .regular ? .init(title: "Cancel") { _ in } : nil) { _ in
                guard let updated = target?.removing(from: presets) else { return }
                save(updated)
            }
        }
    }

    private func save(_ updated: [MIDIPreset]) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await replace(updated) }
            catch { failure = error.localizedDescription }
        }
    }

    private func replace(_ updated: [MIDIPreset]) async throws {
        let old = presets
        try await app.store.saveMIDIPresets(updated, replacing: old)
        if let id = editor.paneMIDI.presetID, old.contains(where: { $0.id == id }),
           !updated.contains(where: { $0.id == id }) {
            editor.paneMIDI.presetID = nil
        }
        presets = updated
    }
}

private extension View {
    /// Draw through the edit controls too. Native separators start at the first field.
    func midiRow(first: Bool, editing: Bool = true, buttonSeparator: Color? = nil) -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(
                VStack(spacing: 0) {
                    // The button section already draws both outer borders.
                    if first && buttonSeparator == nil { Theme.panel.separator.frame(height: 1) }
                    Spacer(minLength: 0)
                    (buttonSeparator ?? Theme.panel.separator).frame(height: 1)
                }
                .padding(.leading, MIDIGrid.separatorInset - (editing ? MIDIGrid.leadingInset : 0))
                .padding(.trailing, MIDIGrid.separatorInset)
            )
    }
}

/// The button card scrolls the entire form. Reserve the list's full height
/// so its native delete and reorder controls remain inside that form.
struct MIDIButtonCommands: View {
    @Binding var commands: [MIDICommand]
    let buttonSeparator: Color
    @State private var focus = MIDIButtonFocus()
    @State private var adding = false

    var body: some View {
        VStack(spacing: 0) {
            if !commands.isEmpty {
                MIDICommandList(commands: $commands, buttonSeparator: buttonSeparator, buttonFocus: $focus)
                    .padding(.horizontal, -MIDIGrid.buttonOutset)
                    .frame(height: commands.reduce(CGFloat.zero) { $0 + $1.kind.rowHeight })
                    .scrollBounceBehavior(.basedOnSize)
            }
            Button {
                focus.pending = nil
                adding = true
            } label: {
                Image(systemName: "plus")
                    .foregroundStyle(Theme.panel.accent)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Add MIDI Command")
            .accessibilityIdentifier("menu.buttons.midi.add")
        }
        .background {
            MIDICommandPicker(isPresented: $adding, segment: .send, buttonFocus: $focus) { commands.append($0) }
        }
        .onDisappear { focus.pending = nil }
    }
}

private struct MIDICommandList: View {
    @Binding var commands: [MIDICommand]
    var buttonSeparator: Color?
    var buttonFocus: Binding<MIDIButtonFocus>?
    var reorder = true
    var preset: MIDIPreset?
    var removePreset: (() -> Void)?

    var body: some View {
        List {
            if let preset {
                ForEach([preset]) { item in
                    VStack(spacing: 5) {
                        Text("Preset").font(.system(size: 12, weight: .semibold))
                        Text(item.name).font(.system(size: 14)).foregroundStyle(Theme.panel.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 53.5)
                    .padding(.trailing, MIDIGrid.handle)
                    .midiRow(first: true)
                }
                .onDelete { _ in removePreset?() }
            }
            ForEach(commands) { command in
                MIDICommandFields(command: binding(for: command), isButton: buttonSeparator != nil,
                                  takeFocus: focusRequest(for: command))
                    .frame(maxWidth: .infinity)
                    .padding(.trailing, reorder ? 0 : MIDIGrid.handle)
                    .midiRow(first: preset == nil && command.id == commands.first?.id, buttonSeparator: buttonSeparator)
            }
            .onDelete { commands.remove(atOffsets: $0) }
            .onMove(perform: reorder ? { commands.move(fromOffsets: $0, toOffset: $1) } : nil)
        }
        .darkPanelList()
        .padding(.leading, MIDIGrid.leadingInset)
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.interactively)
    }

    private func focusRequest(for command: MIDICommand) -> ((MIDIButtonFocus.Field) -> Bool)? {
        guard let buttonFocus, buttonFocus.wrappedValue.pending == command.id else { return nil }
        return { field in
            guard let current = commands.first(where: { $0.id == command.id }) else { return false }
            return buttonFocus.wrappedValue.take(field, for: current)
        }
    }

    // A field can resign first responder after its row was deleted or moved.
    private func binding(for command: MIDICommand) -> Binding<MIDICommand> {
        Binding(get: { commands.first { $0.id == command.id } ?? command }, set: { value in
            guard let index = commands.firstIndex(where: { $0.id == command.id }) else { return }
            commands[index] = value
        })
    }
}

private struct MIDIPresetEditor: View {
    @State var draft: MIDIPreset
    let save: (MIDIPreset) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var renaming = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        CenteredCard(width: 420, height: 953) {
            VStack(spacing: 0) {
                HStack {
                    CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.selectedRow) { dismiss() }
                    Spacer(minLength: 4)
                    Menu {
                        Button("Rename", systemImage: "character.cursor.ibeam") { renaming = true }
                            .tint(Theme.panel.primaryText)
                        Divider()
                        Menu {
                            Button("Clear All", role: .destructive) { draft.commands = [] }
                            Button("Cancel", role: .cancel) {}
                        } label: {
                            Label("Clear All…", systemImage: "xmark.square").foregroundStyle(.red)
                        }
                        .tint(.red)
                    } label: {
                        HStack(spacing: 5) {
                            Text(draft.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            Image(systemName: "chevron.down.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Theme.panel.secondaryText, Theme.panel.selectedRow)
                        }
                        .foregroundStyle(Theme.panel.primaryText)
                    }
                    .menuOrder(.fixed)
                    Spacer(minLength: 4)
                    FilledCheckButton(label: "Save") {
                        guard !saving else { return }
                        saving = true
                        Task {
                            defer { saving = false }
                            do {
                                try await save(draft)
                                dismiss()
                            } catch { failure = error.localizedDescription }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 64)
                MIDICommandList(commands: $draft.commands)
                CircleIconButton(symbol: "plus", label: "Add", iconSize: 22, fill: Theme.panel.selectedRow) {
                    adding = true
                }
                .padding(.vertical, 10)
            }
            .disabled(saving)
            .background(Theme.panel.metadataBackground)
            .background {
                MIDICommandPicker(isPresented: $adding, segment: .send) {
                    draft.commands.append($0)
                }
                MIDINamePrompt(isPresented: $renaming, name: draft.name) { draft.name = $0 }
            }
        }
        .ignoresSafeArea(.container)
        .background(Theme.panel.scrim.ignoresSafeArea())
        .alert("MIDI Preset", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }
}

private struct MIDINamePrompt: View {
    @Binding var isPresented: Bool
    let name: String
    let submit: (String) -> Void

    var body: some View {
        let creating = name.isEmpty
        PanelPrompt(isPresented: $isPresented, title: creating ? "Save Preset:" : "Rename",
                    initialValue: name, action: creating ? "Create" : "Save",
                    configureField: { $0.placeholder = creating ? MIDIPreset.defaultName : "Name" },
                    isValid: { creating || !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            submit(MIDIPreset.newName($0))
        }
    }
}

/// The iPad reference presents choices at the centre of the window.
/// Match PanelPrompt's action sheet anchoring.
private struct MIDICommandPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let segment: MIDISegment
    var buttonFocus: Binding<MIDIButtonFocus>?
    let select: (MIDICommand) -> Void
    @Environment(AppModel.self) private var app

    final class Presenter: UIViewController {
        var listenerID: UUID?
        var insertionID: UUID?

        func sheet(_ title: String, style: UIUserInterfaceStyle) -> UIAlertController {
            let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
            if let popover = sheet.popoverPresentationController {
                let anchor: UIView = view.window ?? view
                popover.sourceView = anchor
                popover.sourceRect = anchor.bounds
                popover.permittedArrowDirections = []
            }
            sheet.overrideUserInterfaceStyle = style
            sheet.view.tintColor = .label
            return sheet
        }

        func listen(in app: AppModel, style: UIUserInterfaceStyle, select: @escaping (MIDICommand) -> Void) {
            guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
            let id = UUID()
            listenerID = id
            let listening = sheet("Listening…", style: style)
            listening.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
                MIDITransport.shared.cancelLearning(id: id)
            })
            present(listening, animated: true)
            guard listening.presentingViewController != nil else { listenerID = nil; return }
            MIDITransport.shared.learn(in: app, id: id) { [weak self, weak listening] command in
                guard let self, listenerID == id else { return }
                listenerID = nil
                guard let listening, !listening.isBeingDismissed else { return }
                if let command, viewIfLoaded?.window != nil, listening.presentingViewController != nil {
                    select(command)
                }
                listening.dismiss(animated: true)
            }
        }
    }

    func makeUIViewController(context: Context) -> Presenter { Presenter() }

    static func dismantleUIViewController(_ presenter: Presenter, coordinator: ()) {
        if let id = presenter.listenerID { MIDITransport.shared.cancelLearning(id: id) }
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard isPresented, presenter.presentedViewController == nil else { return }
        let style = context.environment.panelStyle
        presenter.insertionID = nil
        let sheet = presenter.sheet("New MIDI Command", style: style)
        for kind in segment.kinds {
            sheet.addAction(UIAlertAction(title: kind.pickerTitle, style: .default) { [weak presenter] _ in
                isPresented = false
                let command = segment.blank(kind)
                // UIKit dismisses the picker itself. Only defer focus, never insertion.
                select(command)
                guard let buttonFocus else { return }
                presenter?.insertionID = command.id
                let focus: @MainActor () -> Void = { [weak presenter] in
                    guard let presenter, presenter.insertionID == command.id, presenter.viewIfLoaded?.window != nil else { return }
                    presenter.insertionID = nil
                    buttonFocus.wrappedValue.pending = command.id
                }
                let transition = presenter?.presentedViewController?.transitionCoordinator
                if transition?.animate(alongsideTransition: nil, completion: { _ in focus() }) != true {
                    focus()
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "Learn…", style: .default) { [weak presenter] _ in
            isPresented = false
            let start: @MainActor () -> Void = { [weak presenter] in
                presenter?.listen(in: app, style: style, select: select)
            }
            if let closing = presenter?.presentedViewController {
                closing.dismiss(animated: true) { start() }
            } else {
                start()
            }
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in isPresented = false })
        presenter.present(sheet, animated: true)
    }
}
