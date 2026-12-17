import Foundation
import GRDB

extension ScoreStore {
    func archiveButtons(for score: Score) async throws -> [ForScoreButton] {
        let pages = try PDFExportPages(score: score, pages: nil)
        return try await dbQueue.read { db in
            guard let id = try score.currentDocument(in: db).documentID else { throw ReaderStorage.Conflict.score }
            let rows = try PageButton.filter(Column("scoreID") == id)
                .filter(pages.physical.contains(Column("page"))).order(Column("id")).fetchAll(db)
            return try rows.map { try ForScoreButton.export($0, pages: pages) }
        }
    }
}

extension ForScoreButton {
    static func export(_ button: PageButton, pages: PDFExportPages) throws -> Self {
        guard let page = pages.destination(for: button.page, start: 0) else { throw invalid }
        let action: Action
        let unsupported = PlistError(message: "Can’t include the “\(button.action.title)” button. Turn off “Include extras” to share without buttons.")
        switch button.action {
        case .tempo: action = .tempo(button.value)
        case .metronome:
            guard let settings = MetronomeButtonValue.read(button.value) else { throw unsupported }
            action = .metronome(tempo: settings.tempo, delay: settings.delay)
        case .pitch:
            guard let pitch = PitchButtonValue.read(button.value),
                  let style = PitchStyle.allCases.first(where: { $0.local == pitch.style }),
                  let octave = PitchOctave.allCases.first(where: { $0.shift == pitch.octaveShift }) else { throw unsupported }
            let note = pitch.pitchClass.map { $0 + 1 } ?? 0
            action = .pitch(note: note, style: style, octave: octave)
        case .openLink: action = .openLink(button.value)
        case .playAudio, .seekAudio:
            guard let audio = AudioButtonValue(encoded: button.value) else { throw unsupported }
            if button.action == .playAudio {
                action = .playAudio(time: audio.time, delay: audio.delay)
            } else {
                guard audio.delay == 0 else { throw unsupported }
                action = .seekAudio(time: audio.time)
            }
        case .note: action = .note(button.value)
        case .nextScore: action = .navigation(.nextScore)
        case .previousScore: action = .navigation(.previousScore)
        case .partialTurn: action = .navigation(.partialTurn)
        case .fullTurn: action = .navigation(.fullTurn)
        case .midi:
            guard let midi = MIDIButtonValue.read(button.value),
                  let list = try? midi.commands.map(MIDI.init) else { throw unsupported }
            action = .midi(list)
        case .goTo:
            // Only destinations on the same exported paper can be rebound
            // without a foreign database identity. Item exports start at page 1.
            let target: Int
            if let legacy = ButtonDestination.legacyPage(button.value) {
                target = legacy
            } else {
                guard let destination = ButtonDestination(encoded: button.value),
                      destination.scoreID == button.scoreID, destination.bookmarkID == nil else { throw unsupported }
                target = destination.offset
            }
            guard let relative = pages.destination(for: target, start: 0) else { throw unsupported }
            action = .goTo(page: relative)
        }
        guard action.isValid else { throw unsupported }
        return Self(page: page, x: button.x, y: button.y, label: button.label, isRing: button.isRing, action: action)
    }

    func record(scoreID: Int64) -> PageButton {
        let type: ButtonAction, value: String
        switch action {
        case .tempo(let bpm): (type, value) = (.tempo, bpm)
        case .metronome(let tempo, let delay):
            type = .metronome
            value = tempo == 0 && delay == 0 ? "" : MetronomeButtonValue(tempo: tempo, delay: delay).encoded
        case .pitch(let note, let style, let octave):
            type = .pitch
            let pitch = PitchButtonValue(pitchClass: note == 0 ? nil : note - 1, octaveShift: octave.shift,
                                         style: style.local)
            value = pitch == PitchButtonValue() ? "" : pitch.encoded
        case .openLink(let address): (type, value) = (.openLink, address)
        case .playAudio(let time, let delay):
            (type, value) = (.playAudio, AudioButtonValue(time: time, delay: delay).encoded)
        case .seekAudio(let time):
            (type, value) = (.seekAudio, AudioButtonValue(time: time, delay: 0).encoded)
        case .note(let text): (type, value) = (.note, text)
        case .navigation(let turn):
            value = ""
            type = switch turn {
            case .nextScore: .nextScore
            case .previousScore: .previousScore
            case .partialTurn: .partialTurn
            case .fullTurn: .fullTurn
            }
        case .midi(let list):
            type = .midi
            value = MIDIButtonValue(commands: list.map(\.local)).encoded
        case .goTo(let target):
            type = .goTo
            value = ButtonDestination(scoreID: scoreID, offset: target).encoded
        }
        return PageButton(scoreID: scoreID, page: page, x: x, y: y, action: type, value: value, label: label, isRing: isRing)
    }
}

private extension ForScoreButton.PitchStyle {
    var local: PitchButtonValue.Style {
        switch self {
        case .standard: .default
        case .clarinet: .clarinet
        case .piano: .piano
        case .tone: .tone
        }
    }
}
