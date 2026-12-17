import Foundation

@main
enum MIDIPaneChecks {
    private static func checkBatch() {
        var delay = MIDICommand(kind: .delay)
        delay.milliseconds = 42
        let first = ScoreMIDI(open: MIDICommand(openKind: .program), send: [delay], presetID: UUID())
        delay.milliseconds = 65
        let second = ScoreMIDI(open: MIDICommand(kind: .song), send: [delay])
        var batch = MIDIBatchDraft([first, second])
        precondition(batch.draft == ScoreMIDI() && batch.mode == .append)
        batch.draft.open = MIDICommand(kind: .hex)
        precondition(!batch.hasChanges && batch.applying(to: second) == second)
        delay.milliseconds = 17
        batch.draft.send.append(delay)
        precondition(batch.hasChanges)
        for item in [first, second] {
            let updated = batch.applying(to: item)
            precondition(updated.open == item.open && updated.presetID == item.presetID)
            precondition(updated.send.first == item.send.first)
            precondition(updated.send.count == 2 && updated.send.last?.milliseconds == 17)
            precondition(updated == batch.applying(to: item))
        }
        batch.draft.send.append(delay)
        let duplicate = batch.applying(to: first)
        precondition(Set(duplicate.send.map(\.id)).count == 3 && duplicate == batch.applying(to: first))
        batch.mode = .replace
        precondition(batch.applying(to: second).send == batch.draft.send)
        precondition(batch.applying(to: first).open == first.open)
        batch.draft.presetID = UUID()
        precondition(batch.applying(to: first).presetID == batch.draft.presetID)
        batch.mode = .append
        precondition(batch.draft.presetID == nil && batch.applying(to: first).presetID == first.presetID)
        let empty = MIDIBatchDraft([ScoreMIDI(), ScoreMIDI()])
        precondition(!empty.offersReplacement && !empty.hasChanges)
        var clear = MIDIBatchDraft([second, ScoreMIDI()])
        precondition(clear.offersReplacement && !clear.hasChanges)
        clear.mode = .replace
        precondition(clear.hasChanges && clear.applying(to: second).send.isEmpty)
        precondition(clear.applying(to: second).open == second.open)
        clear.mode = .append
        precondition(!clear.hasChanges && clear.applying(to: second) == second)
        clear.draft.presetID = UUID()
        precondition(clear.applying(to: second).presetID == clear.draft.presetID)
        var broken = MIDIBatchDraft([first, nil])
        broken.draft = ScoreMIDI(send: [MIDICommand(kind: .song)], presetID: UUID())
        precondition(!broken.hasChanges && broken.applying(to: first) == first)
    }

    private static func checkButtonFocus() {
        var focus = MIDIButtonFocus()
        let targets: [MIDIButtonFocus.Field] = [.channel, .channel, .hex, .song, .delay]
        for (kind, target) in zip(MIDISegment.send.kinds, targets) {
            let row = MIDISegment.send.blank(kind)
            let other = MIDISegment.send.blank(kind)
            precondition(!focus.take(target, for: row))
            focus.pending = row.id
            precondition(!focus.take(target, for: other))
            precondition(!focus.take(target == .channel ? .delay : .channel, for: row))
            precondition(focus.take(target, for: row))
            precondition(!focus.take(target, for: row))
        }
    }

    private static func checkInputLayouts() {
        let hex = MIDIInputLayout.hexadecimal
        precondition(hex.rows.map { $0.dropLast().joined() } == ["0123", "4567", "89AB", "CDEF"])
        precondition(hex.rows.compactMap(\.last) == ["delete.left", "\n", " ", "keyboard.chevron.compact.down"])
        precondition(hex.size.width == 5 * 62 + 4 * hex.spacing && hex.size.height == 4 * 45 + 3 * hex.spacing)
        var text = ""
        var dismissed = false
        func press(_ row: Int, _ column: Int) {
            switch MIDIInputLayout.Action(hex.rows[row][column]) {
            case .insert(let key): text += key
            case .delete: if !text.isEmpty { text.removeLast() }
            case .dismiss: dismissed = true
            }
        }
        for (row, column) in [(0, 1), (2, 2), (0, 2), (2, 3), (2, 4), (3, 0), (3, 3), (0, 4), (1, 4), (3, 1)] {
            press(row, column)
        }
        precondition(text == "1A2B C\nD" && !dismissed)
        press(1, 4)
        for row in 0..<4 { for column in 0..<4 { press(row, column) } }
        precondition(text.hasSuffix("\n0123456789ABCDEF"))
        press(0, 4)
        var next = MIDIInputLayout.deleteDelay
        while next < .milliseconds(840) {
            press(0, 4)
            next += MIDIInputLayout.deleteInterval
        }
        press(3, 4)
        precondition(text == "1A2B C\nD\n0123456789A" && dismissed)

        let decimal = MIDIInputLayout.decimal
        precondition(decimal.rows.prefix(3).flatMap { $0 }.joined() == "123456789")
        precondition(decimal.rows.last == ["keyboard.chevron.compact.down", "0", "delete.left"])
        precondition(decimal.size == CGSize(width: 320, height: 192) && decimal.spacing == 1)
    }

    static func main() {
        checkInputLayouts()
        checkButtonFocus()
        checkBatch()
        precondition(MIDISegment.visible(single: true) == [.open, .send, .presets])
        precondition(MIDISegment.visible(single: false) == [.send, .presets])
        let names = ["Program Change", "Control Change", "Hex Codes", "Song Select"]
        precondition(MIDISegment.open.kinds.map(\.fieldTitle) == names)
        precondition(MIDISegment.send.kinds.map(\.pickerTitle) == names + ["Delay"])
        precondition(MIDICommand.Kind.delay.fieldTitle == "Delay (Milliseconds)")
        precondition(MIDICommand.Kind.delay.rowHeight == 66.5)
        precondition(MIDIGrid.separatorInset == 20 && MIDIGrid.buttonOutset == 4)
        precondition(MIDIGrid.separatorInset - MIDIGrid.buttonOutset == 16)
        precondition(MIDIGrid.leadingInset - MIDIGrid.buttonOutset == 8)
        var draft = ScoreMIDI()
        precondition(MIDISegment.open.kinds == [.program, .control, .hex, .song])
        draft.add(MIDISegment.open.blank(.delay), to: .open)
        precondition(draft.open == nil)
        draft.add(MIDISegment.open.blank(.program), to: .open)
        guard let first = draft.open else { fatalError("No Open command") }
        precondition(first.channel == 1 && first.msb == 0 && first.lsb == 0 && first.program == 0)
        draft.add(MIDISegment.open.blank(.control), to: .open)
        precondition(draft.open == first)
        for kind in MIDISegment.send.kinds { draft.add(MIDISegment.send.blank(kind), to: .send) }
        precondition(draft.send.map(\.kind) == [.program, .control, .hex, .song, .delay])
        var learned = MIDICommand(kind: .control)
        learned.channel = 12
        learned.control = 8
        learned.value = 104
        var other = ScoreMIDI()
        other.add(learned, to: .open)
        other.add(first, to: .open)
        other.add(learned, to: .send)
        precondition(other.open == learned && other.send == [learned])
        let preset = MIDIPreset(name: "Test", commands: draft.send)
        draft.presetID = preset.id
        draft.send[0].channel = 16
        draft.add(MIDISegment.send.blank(.delay), to: .send)
        precondition(preset.commands[0].channel == nil && preset.commands.count == 5)
        precondition(draft.open == first && draft.presetID == preset.id)
        precondition(Set(draft.send.map(\.id)).count == 6)
        precondition(MIDIPreset.newName(" \n ") == "My Preset")
        precondition(MIDIPreset.newName("  Second  ") == "Second")
        let duplicate = MIDIPreset(name: preset.name, commands: [])
        let presets = [duplicate, preset]
        precondition(preset.removing(from: presets) == [duplicate])
        precondition(preset.removing(from: [duplicate]) == nil)
        var changed = preset
        changed.commands.removeAll()
        precondition(preset.removing(from: [changed]) == nil)
        print("PASS: MIDI Open and Send commands, preset names, independent copies and exact deletion")
    }
}
