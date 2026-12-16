import Foundation

@main
enum MetadataChecks {
    @MainActor static func main() {
        let score = Score(id: 1, filename: "Score.pdf", title: "Score", pageCount: 8,
                          addedAt: Date(), lastPage: 0, sha256: "", fileSize: 0, modifiedAt: Date(),
                          rating: 2, durationSeconds: 83, tempo: 88, musicalKey: "B♭ minor")
        checkScoreRows(score)
        checkLiveInput(score)
        let editor = MetadataEditor(scores: [score], library: LibraryModel())
        precondition(editor.values.key == "B♭m" && editor.updatedScores() == [score])
        let order: [MetadataField] = [.title, .composers, .genres, .tags, .labels, .reference, .duration, .tempo]
        for (before, after) in zip(order, order.dropFirst() + [.title]) {
            precondition(before.adjacent(backwards: false) == after && after.adjacent(backwards: true) == before)
        }
        for other in [MetadataField.key, .rating, .difficulty] {
            precondition(other.adjacent(backwards: false) == nil && other.adjacent(backwards: true) == nil)
        }
        editor.values.composers = "Bach"
        editor.values.rating = 2
        precondition(editor.applied == [.composers])
        editor.values.composers = ""
        editor.values.rating = 3
        editor.values.rating = 2
        precondition(editor.applied.isEmpty && !editor.hasUnsavedChanges)

        let duration = MetadataField.duration
        editor.focus(.duration)
        var typed = ""
        for (keys, display) in [("5", "5"), ("9", "59"), ("3456", "59:34:56"), ("78", "5934:56:78")] {
            typed = duration.editing(typed + keys, previous: typed)
            precondition(typed == display)
        }
        editor.values.duration = typed
        let saved = editor.updatedScores()
        editor.focus(.tempo)
        precondition(editor.values.duration == "5934:57:18" && saved == editor.updatedScores())
        for (keys, display) in [("5", "5"), ("59", "59"), ("60", "1:00"), ("000", "1:00"),
                                 ("123", "1:23"), ("12345", "1:23:45"), ("", "")] {
            editor.focus(.duration)
            editor.values.duration = duration.editing(keys, previous: editor.values.duration)
            if keys == "000" { precondition(editor.values.duration == "0:00") }
            editor.focus(nil)
            precondition(editor.values.duration == display)
        }
        precondition(editor.updatedScores()[0].durationSeconds == nil)
        for (keys, display) in [("999A", "300"), ("090", "90"), ("12345", "300"), ("1", "28"), ("0", "28"), ("", "")] {
            editor.focus(.tempo)
            editor.values.tempo = MetadataField.tempo.editing(keys, previous: editor.values.tempo)
            if keys == "999A" { precondition(editor.values.tempo == "999") }
            let beforeBlur = editor.updatedScores()
            editor.focus(nil)
            precondition(editor.values.tempo == display && editor.updatedScores() == beforeBlur)
        }
        precondition(editor.updatedScores()[0].tempo == nil)
        precondition(MetadataValues.clockDuration(5) == "0:05")
        for seconds in [1, 59, 60, 83, 3600, Int.max] {
            precondition(MetadataValues.parseDuration(MetadataValues.formatDuration(seconds)) == seconds)
        }
        precondition(MetadataValues.parseDuration("\(Int.max):59") == nil)
        precondition(duration.editing(String(repeating: "9", count: 5000), previous: "5") == "5")
        precondition(MetadataCSV.apply(MetadataCSV.export([score]), to: [score]) == [score])

        for (source, result) in [("C major", "C"), ("F# minor", "F♯m"), ("Bb", "B♭"), ("-", ""), ("B♭m", "B♭m")] {
            precondition(MusicalKey(source)?.text == result)
        }
        var key = MusicalKey()
        key.rows = [7, 2, 1]
        editor.values.key = "C"
        precondition(editor.updatedScores()[0].musicalKey == "C")
        editor.values.key = key.text
        precondition(!editor.applied.contains(.key))

        var other = score
        other.tempo = 120
        other.tags = "Brass"
        let bulk = MetadataEditor(scores: [score, other], library: LibraryModel())
        bulk.focus(.tempo)
        bulk.values.tempo = "0"
        precondition(bulk.updatedScores() == [score, other])
        bulk.focus(.tags)
        bulk.values.tags = "Classical"
        bulk.toggle(.tags)
        precondition(bulk.updatedScores().map(\.tags) == ["Classical", "Brass, Classical"])
        bulk.values.tags = ""
        precondition(bulk.adding.isEmpty && bulk.applied.isEmpty && !bulk.hasUnsavedChanges)
        print("PASS: Info edits, field order, duration, tempo, keys, CSV, mixed values and overflow")
    }

    @MainActor private static func checkLiveInput(_ score: Score) {
        let editor = MetadataEditor(scores: [score], library: LibraryModel())
        let duration = MetadataField.duration
        editor.focus(duration)
        var typed = ""
        for (digit, expected) in zip("12345", ["1", "12", "1:23", "12:34", "1:23:45"]) {
            let raw = typed + String(digit)
            typed = editor.edit(raw, in: duration)
            precondition(typed == expected && editor.values.duration == expected)
            let cursor = raw.utf16.count
            let end = typed.utf16.count
            precondition(duration.selection(cursor..<cursor, from: raw, to: typed) == end..<end)
        }
        precondition(duration.selection(2..<4, from: "12345", to: typed) == 3..<6)
        precondition(duration.selection(1..<1, from: "123", to: "1:23") == 1..<1)
        precondition(duration.selection(2..<2, from: "12:3:45", to: typed) == 3..<3)
        precondition(duration.selection(5..<5, from: "1🎶23", to: "1:23") == 4..<4)
        precondition(editor.applied == [.duration] && editor.updatedScores()[0].durationSeconds == 5025)
        editor.focus(duration.adjacent(backwards: false))
        let tempo = MetadataField.tempo
        precondition(editor.focusedField == tempo && editor.values.duration == typed)
        editor.edit("999", in: tempo)
        precondition(editor.values.tempo == "999" && editor.updatedScores()[0].tempo == 300)
        editor.focus(nil)
        precondition(editor.values.tempo == "300")
        editor.focus(tempo)
        editor.edit("120", in: tempo)
        editor.focus(tempo.adjacent(backwards: true))
        precondition(editor.values.tempo == "120" && editor.focusedField == duration)
        editor.edit("", in: duration)
        editor.focus(tempo)
        editor.edit("", in: tempo)
        let cleared = editor.updatedScores()[0]
        editor.focus(nil)
        precondition(cleared.tempo == nil && cleared.durationSeconds == nil && editor.updatedScores()[0] == cleared)
        for field in [MetadataField.title, .composers, .genres, .tags, .labels, .reference] {
            editor.focus(field)
            let raw = "Café  𝄞 "
            let value = editor.edit(raw, in: field)
            guard case .text(let path) = field.property else { preconditionFailure() }
            precondition(value == raw && editor.values[keyPath: path] == raw && editor.applied.contains(field))
        }
        editor.focus(nil)
        print("PASS: live Info formatting, UTF-16 selections, Tab and Shift-Tab transitions, spaces, correction and clearing")
    }

    private static func checkScoreRows(_ sample: Score) {
        var score = sample
        score.reference = "Demo"
        score.composer = "QA Composer"
        score.difficulty = 3
        let full = ScoreRowDetails(score)
        precondition(full.minimumHeight == 72.5 && full.subtitle == "Demo · QA Composer")
        precondition(full.badges.map(\.field) == [.rating, .difficulty, .key, .tempo, .duration])
        precondition(full.badges.map(\.value) == ["2", "3", "B♭m", "88", "1:23"])
        score.musicalKey = "C"
        score.tempo = 120
        score.durationSeconds = 5
        precondition(ScoreRowDetails(score).badges.map(\.value) == ["2", "3", "C", "120", "0:05"])
        score.musicalKey = "D♯"
        score.durationSeconds = 5025
        let entry = ScoreRowDetails(score)
        precondition(entry.badges.map(\.value) == ["2", "3", "D♯", "120", "1:23:45"])
        let summary = ScoreRowDetails(setlistCount: 1, scores: [score])
        precondition(summary.minimumHeight == 74.5 && summary.subtitle == "1 Item")
        precondition(summary.badges.map(\.field) == [.rating, .difficulty, .duration])
        precondition(summary.badges.map(\.value) == ["2", "3", "1:23:45"])
        let repeated = ScoreRowDetails(setlistCount: 3, scores: [score, score])
        precondition(repeated.subtitle == "3 Items")
        precondition(repeated.badges.map(\.value) == ["2", "3", "2:47:30"])
        var corrupt = score
        corrupt.durationSeconds = Int.max
        let overflow = ScoreRowDetails(setlistCount: 2, scores: [score, corrupt])
        precondition(overflow.badges.map(\.field) == [.rating, .difficulty])
        let countOnly = ScoreRowDetails(setlistCount: 2)
        precondition(countOnly.minimumHeight == 56 && countOnly.subtitle == "2 Items" && countOnly.badges.isEmpty)
        score.reference = "  "
        precondition(ScoreRowDetails(score).subtitle == "QA Composer")
        score.composer = nil
        score.rating = 0
        score.difficulty = 0
        score.musicalKey = "-"
        score.tempo = nil
        score.durationSeconds = 0
        for details in [ScoreRowDetails(score), ScoreRowDetails(nil)] {
            precondition(details.subtitle.isEmpty && details.badges.isEmpty && details.minimumHeight == 56)
        }
        score.tempo = 120
        let tempoOnly = ScoreRowDetails(score)
        precondition(tempoOnly.minimumHeight == 56 && tempoOnly.subtitle.isEmpty)
        precondition(tempoOnly.badges.map(\.field) == [.tempo] && tempoOnly.badges.first?.value == "120")
        score.composer = "QA Composer"
        precondition(ScoreRowDetails(score).minimumHeight == 72.5)
        score.tempo = nil
        let composerOnly = ScoreRowDetails(score)
        precondition(composerOnly.minimumHeight == 56 && composerOnly.subtitle == "QA Composer")
        precondition(composerOnly.badges.isEmpty)
        print("PASS: compact and detailed score and setlist rows, metadata order, key, duration and empty values")
    }
}
