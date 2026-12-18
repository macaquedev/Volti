import Foundation

@main
struct ReaderChecks {
    private static func checkMIDIButton() {
        var draft = PageButtonDraft(lastCategory: .midi)
        precondition(draft.action == .midi && draft.midi.commands.isEmpty)
        var delay = MIDICommand(kind: .delay)
        delay.milliseconds = 42
        let song = MIDICommand(kind: .song)
        draft.midi.commands = [delay, song]
        let encoded = draft.buttonValue { _ in false }!
        var marker = PageButton(id: 12, scoreID: 1, page: 3, x: 0.4, y: 0.8,
                                action: .midi, value: encoded, label: "QA", isRing: false)
        var edit = PageButtonDraft(editing: marker)
        precondition(edit.midi.commands == [delay, song])
        edit.label = "Test"
        precondition(edit.updatedButton { _ in false }?.value == encoded)
        edit.midi.commands.swapAt(0, 1)
        let moved = edit.updatedButton { _ in false }!
        precondition(PageButtonDraft(editing: moved).midi.commands == [song, delay])
        edit.midi.commands.removeAll()
        let cleared = edit.updatedButton { _ in false }!
        precondition(MIDIButtonValue.read(cleared.value)?.commands.isEmpty == true)
        edit.midi.commands = [delay, delay]
        precondition(edit.buttonValue { _ in false } == nil)
        for invalid in ["broken", edit.midi.encoded] {
            marker.value = invalid
            let damaged = PageButtonDraft(editing: marker)
            precondition(MIDIButtonValue.read(invalid) == nil && damaged.midi.commands.isEmpty)
            precondition(damaged.updatedButton { _ in false } == marker)
        }
        draft.select(.note)
        draft.select(.midi)
        precondition(draft.midi.commands.isEmpty)
        print("MIDI button draft, row order, clear, label edits and damaged data passed")
    }

    private static func checkButtonSettings() {
        var marker = PageButton(id: 1, scoreID: 1, page: 0, x: 0.5, y: 0.5,
                                action: .metronome, value: "", label: "", isRing: false)
        var draft = PageButtonDraft(editing: marker)
        precondition(draft.value.isEmpty && draft.delay.isEmpty)
        precondition(MetronomeButtonValue.read("") == MetronomeButtonValue())
        draft.delay = "25"
        draft.value = "123"
        let metro = draft.updatedButton { _ in false }!
        precondition(MetronomeButtonValue.read(metro.value) == MetronomeButtonValue(tempo: 123, delay: 25))
        precondition(PageButtonDraft(editing: metro).updatedButton { _ in false } == metro)
        draft.delay = "-1"
        precondition(draft.buttonValue { _ in false } == nil)
        precondition(MetronomeButtonValue.read(MetronomeButtonValue(tempo: -1).encoded) == nil)
        draft.select(.tempo)
        precondition(draft.delay.isEmpty && draft.buttonValue { _ in false } == "")
        draft.value = "111"
        precondition(draft.buttonValue { _ in false } == "111")

        draft.tempoInput = "1"
        draft.value = "28"
        precondition(draft.buttonValue { _ in false } == "28")
        draft.select(.metronome)
        precondition(draft.tempoInput == nil)
        draft.tempoInput = "9999"
        draft.value = "300"
        draft.delay = "2:15"
        let focused = draft.updatedButton { _ in false }!
        precondition(MetronomeButtonValue.read(focused.value) == MetronomeButtonValue(tempo: 300, delay: 135))
        draft.tempoInput = nil
        precondition(MetronomeButtonValue.read(draft.buttonValue { _ in false }!) == MetronomeButtonValue.read(focused.value))
        var legacyTempo = marker
        legacyTempo.action = .tempo
        legacyTempo.value = "12.5"
        var renamed = PageButtonDraft(editing: legacyTempo)
        renamed.label = "Renamed"
        precondition(renamed.updatedButton { _ in false }?.value == legacyTempo.value)
        draft.select(.playAudio)
        draft.delay = "2:15"
        draft.value = "15"
        let play = draft.updatedButton { _ in false }!
        precondition(AudioButtonValue(encoded: play.value) == AudioButtonValue(time: 15, delay: 135))
        precondition(PageButtonDraft(editing: play).delay == "2:15")
        for zero in ["", "0", "00", "0:00", "00:00", "0:00:00"] {
            draft.value = zero
            draft.delay = zero
            let saved = draft.updatedButton { _ in false }!
            precondition(AudioButtonValue(encoded: saved.value) == AudioButtonValue(time: 0, delay: 0))
        }
        for invalid in [":", "0:", ":00", "0:0", "0::00", "-1", "bad"] {
            draft.value = invalid
            draft.delay = invalid
            precondition(draft.audioTime == nil && draft.delaySeconds == nil)
        }
        draft.value = "15"
        draft.delay = "99999999999999999999999"
        precondition(draft.buttonValue { _ in false } == nil)

        draft.select(.pitch)
        precondition(PitchButtonValue.read("") == draft.pitch && draft.delay.isEmpty)
        for style in PitchButtonValue.Style.allCases {
            for (note, shift) in [(1, 1), (11, -1)] {
                draft.pitch = PitchButtonValue(pitchClass: note, octaveShift: shift, style: style)
                let button = draft.updatedButton { _ in false }!
                let reopened = PageButtonDraft(editing: button)
                precondition(reopened.pitch == draft.pitch && reopened.updatedButton { _ in false } == button)
            }
        }
        for (note, shift) in [(Int?.none, 1), (12, 0), (-1, 0), (0, 2)] {
            draft.pitch = PitchButtonValue(pitchClass: note, octaveShift: shift)
            precondition(draft.buttonValue { _ in false } == nil && PitchButtonValue.read(draft.pitch.encoded) == nil)
        }
        draft.select(.note)
        precondition(draft.pitch == PitchButtonValue())
        for action in [ButtonAction.pitch, .metronome] {
            marker.action = action
            marker.value = "future payload"
            var untouched = PageButtonDraft(editing: marker)
            untouched.label = "New label"
            precondition(untouched.updatedButton { _ in false }?.value == marker.value)
        }
        marker.action = .note
        marker.label = "QA14"
        marker.value = "Note"
        var held = PageButtonDraft(editing: marker)
        precondition(!held.hasUnsavedChanges)
        held.label += "T"
        precondition(held.hasUnsavedChanges && held.original == marker)
        held.label = marker.label
        precondition(!held.hasUnsavedChanges)
        held.value = ""
        precondition(held.hasUnsavedChanges && held.updatedButton { _ in true } == nil)
        held.value = marker.value
        held.isRing.toggle()
        precondition(held.hasUnsavedChanges)
        held.isRing.toggle()
        held.select(.navigation)
        precondition(held.hasUnsavedChanges && held.action == nil)
        marker.action = .goTo
        marker.value = ButtonDestination(scoreID: 99).encoded
        held = PageButtonDraft(editing: marker)
        precondition(!held.hasUnsavedChanges && held.updatedButton { _ in false } == nil)
        held.chooseDestination(nil)
        precondition(held.hasUnsavedChanges)
        marker.action = .metronome
        marker.value = #"{"delay": 0, "tempo": 0}"#
        held = PageButtonDraft(editing: marker)
        held.value = "0"
        precondition(!held.hasUnsavedChanges)
        held.delay = "5"
        precondition(held.hasUnsavedChanges)
        held = PageButtonDraft(editing: play)
        held.delay = "135"
        precondition(!held.hasUnsavedChanges)
        held.delay = "1"
        precondition(held.hasUnsavedChanges)
        var placing = PageButtonDraft()
        placing.label = "Adding"
        precondition(!placing.hasUnsavedChanges)
        print("Button tempo, duration, pitch, discard and retained payloads passed")
    }

    private static func checkButtonDestinations() {
        let score = ButtonDestination(scoreID: 42)
        var bookmark = ButtonDestination(scoreID: 42, bookmarkID: 17, offset: 1)
        for destination in [score, bookmark] {
            precondition(ButtonDestination(encoded: destination.encoded) == destination)
        }
        precondition(score.page(in: 0..<20) == 0)
        precondition(bookmark.page(in: 3..<7) == 4 && bookmark.page(in: 8..<13) == 9)
        precondition(bookmark.page(in: 3..<4) == nil)
        bookmark.offset = -1
        precondition(bookmark.page(in: 3..<7) == nil)
        precondition(ButtonDestination.legacyPage("3") == 2)
        precondition(ButtonDestination.legacyPage("0") == nil)
        precondition(ButtonDestination.legacyPage(score.encoded) == nil)
        precondition(ButtonDestination(encoded: "3") == nil)
        let audio = AudioButtonValue(time: 75, delay: 15)
        precondition(AudioButtonValue(encoded: audio.encoded) == audio)
        print("Button destinations, moved bookmarks, legacy page numbers and audio settings passed")
    }

    private static func checkButtonDraft() {
        let target = ButtonDestination(scoreID: 8, bookmarkID: 3, offset: 1)
        let marker = PageButton(id: 7, scoreID: 2, page: 4, x: 0.2, y: 0.6,
                                action: .goTo, value: target.encoded, label: "Coda", isRing: false)
        func available(_ item: ButtonDestination) -> Bool {
            item.scoreID == 8 && item.bookmarkID == 3 && item.page(in: 0..<2) != nil
        }

        var draft = PageButtonDraft(editing: marker)
        precondition(draft.category == .navigation && draft.navigation == .goTo && draft.value == "2")
        precondition(draft.updatedButton(available: available) == marker)
        precondition(draft.updatedButton { _ in false } == nil)
        for invalid in ["", "-1", "0", "3", "14", String(Int.max)] {
            draft.value = invalid
            precondition(draft.updatedButton(available: available) == nil)
        }
        draft.value = "1"
        draft.label = "Repeat"
        draft.isRing = true
        let changed = draft.updatedButton(available: available)!
        precondition(changed.id == marker.id && changed.scoreID == marker.scoreID && changed.page == marker.page)
        precondition(changed.x == marker.x && changed.y == marker.y && changed.label == "Repeat" && changed.isRing)
        precondition(ButtonDestination(encoded: changed.value) == ButtonDestination(scoreID: 8, bookmarkID: 3))
        precondition(draft.original == marker && marker.label == "Coda" && !marker.isRing)
        var appearance = PageButtonDraft(editing: changed)
        precondition(appearance.isRing && appearance.label == "Repeat")
        appearance.isRing = false
        let centered = appearance.updatedButton(available: available)!
        precondition(!centered.isRing && centered.label == changed.label && centered.value == changed.value)
        precondition(ButtonAction.partialTurn.symbol == "square.slash")
        draft.select(.note)
        precondition(draft.destination == nil && draft.navigation == nil && draft.value.isEmpty)
        precondition(draft.updatedButton(available: available) == nil)
        draft.value = "Return"
        precondition(draft.updatedButton(available: available)?.action == .note)

        var legacy = marker
        legacy.value = "3"
        let legacyDraft = PageButtonDraft(editing: legacy)
        precondition(legacyDraft.updatedButton { $0.scoreID == 2 && $0.offset == 2 } == legacy)
        for offset in [Int.max, -1] {
            legacy.value = ButtonDestination(scoreID: 2, offset: offset).encoded
            precondition(PageButtonDraft(editing: legacy).updatedButton { _ in true } == nil)
        }

        var audio = marker
        audio.action = .playAudio
        audio.value = AudioButtonValue(time: 128, delay: 23).encoded
        var playback = PageButtonDraft(editing: audio)
        precondition(playback.value == "2:08" && playback.delay == "23")
        precondition(playback.updatedButton(available: available) == audio)
        playback.delay = "-1"
        precondition(playback.updatedButton(available: available) == nil)
        playback.select(.seekAudio)
        precondition(playback.value == "0" && playback.delay.isEmpty)
        let seek = playback.updatedButton(available: available)!
        precondition(AudioButtonValue(encoded: seek.value) == AudioButtonValue(time: 0, delay: 0))

        for action in ButtonAction.allCases {
            var original = marker
            original.action = action
            switch action {
            case .goTo: original.value = target.encoded
            case .seekAudio, .playAudio: original.value = audio.value
            case .openLink: original.value = "https://example.invalid/synthetic"
            case .note: original.value = "Second ending"
            case .tempo: original.value = "124"
            case .midi: original.value = MIDIButtonValue(commands: []).encoded
            default: original.value = ""
            }
            let reopened = PageButtonDraft(editing: original)
            precondition(reopened.updatedButton(available: available) == original)
        }

        // The Current Item shortcut and picker rows start at page one of
        // the chosen entry, independent of a previously edited destination.
        var picker = PageButtonDraft(editing: marker)
        picker.chooseDestination(ButtonDestination(scoreID: marker.scoreID))
        precondition(picker.value == "1")
        let current = picker.updatedButton { $0 == ButtonDestination(scoreID: marker.scoreID) }!
        precondition(ButtonDestination(encoded: current.value) == ButtonDestination(scoreID: marker.scoreID))
        picker.value = "2"
        picker.chooseDestination(nil)
        precondition(picker.destination == nil && picker.value.isEmpty)
        precondition(picker.updatedButton { _ in true } == nil)
        picker.chooseDestination(ButtonDestination(scoreID: 8, bookmarkID: 3))
        precondition(picker.value == "1" && picker.original == marker)
        picker.value = "2"
        precondition(picker.updatedButton(available: available) == marker)

        var page = PageButtonDraft(editing: marker)
        page.label = "Unrelated edit"
        precondition(page.updatedButton { $0.offset == 0 } == nil)
        for (typed, expected) in [("3", 3), ("9", 4), ("0", 1), ("", 1)] {
            page.editPage(typed, pageCount: 4)
            precondition(page.pageInput == typed && page.value == String(expected))
            let saved = page.updatedButton { $0.page(in: 0..<4) != nil }!
            precondition(ButtonDestination(encoded: saved.value)?.offset == expected - 1)
            page.pageInput = nil
            precondition(PageButtonDraft(editing: saved).value == page.value)
        }
        page.editPage("9", pageCount: 2)
        precondition(page.updatedButton(available: available)?.value == marker.value)
        precondition(page.updatedButton { _ in false } == nil)
        page.chooseDestination(.init(scoreID: 2))
        precondition(page.pageInput == nil && page.value == "1")
        page.editPage("2", pageCount: 0)
        precondition(page.updatedButton { _ in true } == nil)
        page.select(.note)
        precondition(page.pageInput == nil)

        let next = PageButtonDraft(lastCategory: marker.action.category)
        precondition(next.category == .navigation && next.navigation == nil)
        precondition(next.destination == nil && next.value.isEmpty && next.label.isEmpty)
        let editing = PageButtonDraft(editing: marker, lastCategory: .tempo)
        precondition(editing.updatedButton(available: available) == marker)
        var fresh = PageButtonDraft()
        precondition(fresh.action == nil && fresh.updatedButton(available: available) == nil)
        fresh.select(.tempo)
        precondition(fresh.buttonValue(available: available) == "")
        fresh.value = "nan"
        precondition(fresh.buttonValue(available: available) == nil)
        print("Button draft isolation, identity, bounded Go To pages, legacy and audio values passed")
    }

    private static func checkReaderTaps() {
        let page = ReadingPosition(page: 2)
        var taps = ReaderTapSequence()
        for visible in [false, true] {
            precondition(taps.beginCentre(position: page, controls: visible, now: 1))
            precondition(!taps.beginCentre(position: page, controls: !visible, now: 1.126))
            precondition(taps.initialControls(position: page, now: 1.126) == visible)
            taps.consume(at: 1.126)
            precondition(!taps.accepts(1.127) && taps.accepts(1.2))
            precondition(taps.initialControls(position: page, now: 1.2) == nil)
        }
        precondition(taps.beginCentre(position: page, controls: true, now: 2))
        precondition(!taps.beginCentre(position: page, controls: false, now: 2.44))
        precondition(taps.beginCentre(position: ReadingPosition(page: 2, half: true), controls: false, now: 2.5))
        precondition(taps.initialControls(position: page, now: 2.6) == nil)
        precondition(taps.beginCentre(position: page, controls: true, now: 3))
        precondition(taps.initialControls(position: page, now: 3.7) == nil)
        taps.menuVisible = true
        precondition(!taps.accepts(10))
        taps.menuVisible = false
        taps.consume(at: 10)
        precondition(!taps.accepts(10.01) && taps.accepts(10.2))
    }

    private static func checkDocumentSnippets() {
        func check(_ page: NSString, _ term: String, _ expected: String, backwards: Bool = false) {
            let match = page.range(of: term, options: backwards ? .backwards : [])
            let snippet = DocumentSnippet(page: page, match: match, fallback: "missing")
            precondition(snippet.text == expected)
            let text = AttributedString(snippet.text)
            let focus = Range(Range(snippet.focus, in: snippet.text)!, in: text)!
            precondition(String(text[focus].characters) == term)
            precondition(snippet.focus == (expected as NSString).range(of: term, options: backwards ? .backwards : []))
        }
        let page = "Volti 4731 / Test study / 4\n4\nAndante · Lantern\n0OSQA4731DF14Music Test document" as NSString
        check(page, "Test", "Volti 4731 / Test study / 4 4 Andante…")
        check(page, "Andante", "… / Test study / 4 4 Andante · Lantern 0OSQA4731…")
        check(page, "Test", "… 0OSQA4731DF14Music Test document", backwards: true)
        check("Test study", "t", "Test study", backwards: true)
        check("🎵 test\ntest", "test", "🎵 test test", backwards: true)
        check("🎵1234567890123456789end", "end", "🎵1234567890123456789end")
        let missing = DocumentSnippet(page: page, match: NSRange(location: NSNotFound, length: 1), fallback: "Test")
        precondition(missing.text == "Test" && missing.focus == NSRange(location: 0, length: 4))
        print("PDF snippets passed repeated occurrences, multiline context, page limits and Unicode checks")
    }

    static func main() {
        checkDocumentSnippets()
        checkTabHistory()
        checkReaderTaps()
        checkMIDIButton()
        checkButtonDraft()
        checkButtonDestinations()
        checkPageNumbers()
        checkSeekBar()
        checkTurnDirection()
        checkFingerSwipes()
        checkPageTurns()
        checkButtonSettings()
        let order = SearchCategory.ordered("tags,invalid,scores,tags")
        precondition(order.prefix(2) == [.tags, .items])
        precondition(Set(order) == Set(SearchCategory.allCases) && order.count == SearchCategory.allCases.count)
        precondition(SearchCategory.ordered("") == [.items, .text, .composers, .genres, .tags, .labels, .setlists, .actions])
        precondition(SearchCategory.ordered("bookmarks,actions,annotations,scores").prefix(3) == [.actions, .text, .items])
        let results = ["Era set", "Sét Sonata", "Setting", "Reset", "My Setlist"]
        precondition(SearchCategory.ranked(results, matching: "set", title: { $0 }) ==
            ["Sét Sonata", "Setting", "Era set", "Reset", "My Setlist"])
        // A composer-only match still supplies a score whose title lacks
        // the query. Prefix priority must survive category order and filters.
        let matchesByCategory: [SearchCategory: [String]] = [
            .items: ["Piece", "0OSQA"], .composers: ["QA Composer"], .genres: ["QA Genre"],
            .tags: ["QA Tag"], .labels: ["QA Label"], .setlists: ["0OSQA Setlist"]
        ]
        func rankedQA(_ order: String, excluding hidden: Set<SearchCategory> = []) -> [String] {
            let hits = SearchCategory.ordered(order).filter { !hidden.contains($0) }
                .flatMap { matchesByCategory[$0] ?? [] }
            return SearchCategory.ranked(hits, matching: "qa", title: { $0 })
        }
        precondition(rankedQA("") ==
            ["QA Composer", "QA Genre", "QA Tag", "QA Label", "Piece", "0OSQA", "0OSQA Setlist"])
        precondition(rankedQA("setlists,tags,scores", excluding: [.genres, .labels]) ==
            ["QA Tag", "QA Composer", "0OSQA Setlist", "Piece", "0OSQA"])
        precondition(rankedQA("", excluding: [.items, .genres, .tags, .labels]) ==
            ["QA Composer", "0OSQA Setlist"])
        precondition(SearchCategory.ranked(["Piece", "QA Composer"], matching: "QA Composer", title: { $0 }) ==
            ["QA Composer", "Piece"])
        struct Piece: Identifiable { let id: Int }
        let pieces = [1, 2, 1, 1, 3].map(Piece.init)
        let repeatEntry = PlaybackQueue(pieces, playing: pieces[2], at: 2)
        precondition(repeatEntry.moved(by: -1)?.current.id == 2)
        precondition(repeatEntry.moved(by: 1)?.moved(by: 1)?.current.id == 3)
        precondition(repeatEntry.moved(by: 2)?.moved(by: 1) == nil)
        precondition(repeatEntry.moved(by: -2)?.moved(by: -1) == nil)
        precondition(PlaybackQueue(pieces, playing: pieces[4], at: 0).index == 4)
        precondition(PlaybackQueue([], playing: pieces[0]).index == nil)
        let portrait = CGSize(width: 1024, height: 1366)
        let landscape = CGSize(width: 1366, height: 1024)
        let start = ReadingPosition(page: 0)
        for fraction in [0.27, 0.29, 0.30] {
            precondition(TapZone(fraction: fraction) == .left)
        }
        for fraction in [153.75 / 512.0, 0.31, 0.5, 358.25 / 512.0] {
            precondition(TapZone(fraction: fraction) == .centre)
        }
        for fraction in [0.70, 0.71, 0.72, 0.73, 0.75] {
            precondition(TapZone(fraction: fraction) == .right)
        }
        precondition(TapZone(fraction: 0.32, performance: true) == .left)
        precondition(TapZone(fraction: 1.0 / 3, performance: true) == .right)
        precondition(TapZone(fraction: 0.5, performance: true) == .right)
        let standard = SpreadLayout(container: portrait, options: .init(displayMode: .standard), isHalfStep: false)
        let fit = SpreadLayout(container: portrait, options: .init(displayMode: .bestFit), isHalfStep: false)
        let zoomed = SpreadLayout(container: portrait, options: .init(displayMode: .zoomed), isHalfStep: false)
        for layout in [standard, fit, zoomed] {
            let withToolbar = SpreadLayout(container: CGSize(width: 1024, height: 1280),
                                           options: layout.options, isHalfStep: false, viewport: portrait)
            for (aspect, width, height) in [(595.0 / 842, 945.9, 1338.56), (0.5, 669.28, 1338.56),
                                            (1.4, 1024, 731.43), (1.0, 1024, 1024)] {
                let page = layout.geometry(aspects: [aspect]).frames[0]
                precondition(abs(page.width - width) < 0.1 && abs(page.height - height) < 0.1)
                precondition(page.midX == portrait.width / 2 && page.minY == 0)
                precondition(page == withToolbar.geometry(aspects: [aspect]).frames[0])
            }
        }
        // Scroll leaves paper full size even with the tab row present.
        for inset: CGFloat in [86, 146] {
            let bars = SpreadLayout(container: CGSize(width: 1024, height: 1366 - inset), options: fit.options,
                                    isHalfStep: false, viewport: portrait)
            let sheet = bars.geometry(aspects: [612.0 / 792])
            precondition(sheet.frames[0].width == 1024 && sheet.content.height > bars.container.height)
            precondition(!bars.scrollsBeforeTurning(contentHeight: sheet.content.height, zoomed: false))
            precondition(bars.scrollsBeforeTurning(contentHeight: sheet.content.height, zoomed: true))
            precondition(bars.scrollsBeforeTurning(contentHeight: 1600, zoomed: false))
        }
        // Portrait Best Fit with the tab row visible leaves 1160 pt for paper.
        let belowBars = SpreadLayout(container: CGSize(width: 1024, height: 1160), options: fit.options,
                                     isHalfStep: false, viewport: portrait, fitBelowControls: true)
        let page = belowBars.geometry(aspects: [612.0 / 792]).frames[0]
        precondition(abs(page.minX - 64) < 0.5 && abs(page.width - 896) < 0.5)
        precondition(page.maxY <= 1160.001 && page.midX == portrait.width / 2)
        let scoreFrame = fit.geometry(aspects: [612.0 / 800]).frames[0]
        precondition(scoreFrame.minX == 0 && scoreFrame.width == portrait.width)
        precondition(abs(scoreFrame.height - 1338.56) < 0.01)
        let narrow = CGSize(width: 820, height: 1180)
        let wide = SpreadLayout(container: narrow, options: zoomed.options, isHalfStep: false).geometry(aspects: [0.9])
        precondition(wide.offset.x > 0 && wide.offset.x * 2 == wide.content.width - narrow.width)
        precondition(fit.geometry(aspects: [1.4]) == zoomed.geometry(aspects: [1.4]))
        // R7: the landscape Fit Width page has 220 device pixels of travel at 2x.
        let scrolling = SpreadLayout(container: landscape, options: .init(), isHalfStep: false)
        let aspect = landscape.width / 1076.5
        let top = scrolling.geometry(aspects: [aspect])
        let bottom = scrolling.geometry(aspects: [aspect], anchor: .bottom)
        precondition(scrolling.scrollsBeforeTurning(contentHeight: top.content.height, zoomed: false))
        precondition(top.scrollsVertically && top.offset == .zero)
        precondition(top.frames == bottom.frames && top.frames[0].minY == 32)
        precondition(abs(bottom.offset.y - 110) < 0.001)
        precondition(abs(bottom.content.height - bottom.frames[0].maxY - 25.5) < 0.001)
        let fitPage = SpreadLayout(container: landscape, options: .init(landscapeScroll: false), isHalfStep: false)
        let fitted = fitPage.geometry(aspects: [aspect], anchor: .bottom)
        precondition(!fitted.scrollsVertically && fitted.offset == .zero && fitted.content == landscape)
        let singleStep = SpreadLayout(container: landscape, options: .init(twoUp: true, pageAdvance: .singlePage),
                                      isHalfStep: false)
        let pair = singleStep.geometry(aspects: [0.66, 0.72])
        precondition(pair.frames.allSatisfy { $0.maxY <= landscape.height })
        for count in 1...50 {
            let rules = singleStep.rules(pageCount: count)
            for page in 0..<count {
                let position = ReadingPosition(page: page)
                precondition(rules.spreadPages(at: position) == Array(page..<min(page + 2, count)))
                precondition(rules.next(after: position)?.page == (page + 1 < count ? page + 1 : nil))
                precondition(rules.previous(before: position)?.page == (page > 0 ? page - 1 : nil))
            }
        }
        for count in 1...50 {
            for (size, twoUp, half, expectedSteps) in [
                (portrait, false, false, count),
                (portrait, true, true, count * 2 - 1),
                (landscape, true, true, (count + 1) / 2),
                (landscape, false, true, count)
            ] {
                var options = ViewingOptions(twoUp: twoUp, halfPageTurns: half)
                options.showTurnIndicators = true
                let layout = SpreadLayout(container: size, options: options, isHalfStep: false)
                let rules = layout.rules(pageCount: count)
                precondition(rules.previous(before: start) == nil)
                precondition(rules.normalized(.init(page: count, half: true)) == .init(page: count - 1))
                var cursor = start
                var seen = Set<Int>()
                for step in 1...expectedSteps {
                    let pages = rules.spreadPages(at: cursor)
                    seen.formUnion(pages)
                    let spread = SpreadLayout(container: size, options: options, isHalfStep: cursor.half)
                    let geometry = spread.geometry(for: cursor, pageCount: count, aspect: { _ in 0.7 },
                                                   guide: { _ in nil }).geometry
                    let preview = size == portrait && half && !cursor.half && cursor.page + 1 < count
                    precondition((geometry.indicatorPoint != nil) == preview)
                    precondition(geometry.frames.count == pages.count)
                    precondition((geometry.divider != nil) == cursor.half)
                    let next = rules.next(after: cursor)
                    precondition((next == nil) == (step == expectedSteps))
                    if let next {
                        precondition(rules.previous(before: next) == cursor)
                        cursor = next
                    }
                }
                precondition(seen == Set(0..<count))
            }
        }
        let spread = SpreadLayout(container: landscape, options: .init(twoUp: true), isHalfStep: false)
        let threePages = spread.rules(pageCount: 3)
        precondition(threePages.spreadPages(at: start) == [0, 1])
        precondition(threePages.next(after: start) == ReadingPosition(page: 2))
        precondition(threePages.spreadPages(at: .init(page: 2)) == [2])
        precondition(threePages.previous(before: .init(page: 1)) == start)
        let twoPages = spread.geometry(aspects: [0.75, 0.75])
        let frames = twoPages.frames
        precondition(frames.map(\.minX) == [0, 683])
        precondition(frames.allSatisfy { $0.width == 683 && $0.minY == 32 })
        let acrossGutter = CGRect(x: 673, y: 115, width: 20, height: 20)
        precondition(twoPages.visibleBounds(of: acrossGutter, on: 0) == CGRect(x: 0, y: 0, width: 10, height: 20))
        precondition(twoPages.visibleBounds(of: acrossGutter, on: 1) == CGRect(x: 10, y: 0, width: 10, height: 20))
        // A cropped page can project a marker's centre into the adjacent sheet.
        let outside = CGRect(x: 800, y: 350, width: 20, height: 20)
        precondition(twoPages.visibleBounds(of: outside, on: 0).isEmpty)
        let half = SpreadLayout(container: portrait, options: .init(halfPageTurns: true), isHalfStep: true)
            .geometry(aspects: [0.75, 0.75])
        let plain = ViewingOptions(halfPageTurns: false)
        let splitting = ViewingOptions(halfPageTurns: true)
        let aspects: [CGFloat] = [612 / 792, 0.68]
        for top in [32, 86, 146] {
            let area = CGSize(width: portrait.width, height: portrait.height - CGFloat(top))
            let layout = SpreadLayout(container: area, options: splitting, isHalfStep: true, viewport: portrait)
            let normal = SpreadLayout(container: area, options: plain, isHalfStep: false, viewport: portrait)
            let full = SpreadLayout(container: area, options: splitting, isHalfStep: false, viewport: portrait)
            let sheets = layout.geometry(aspects: aspects)
            precondition(sheets.divider == 672)
            precondition(sheets.frames == aspects.map { normal.geometry(aspects: [$0]).frames[0] })
            precondition(full.geometry(aspects: [aspects[0]]).frames == [sheets.frames[0]])
            var enabled = splitting
            enabled.showTurnIndicators = true
            let preview = SpreadLayout(container: area, options: enabled, isHalfStep: false, viewport: portrait)
            func outgoing(_ layout: SpreadLayout, fraction: CGFloat? = nil) -> SpreadGeometry {
                layout.geometry(for: .init(page: 2), pageCount: 4, aspect: { _ in aspects[0] },
                                guide: { _ in fraction }).geometry
            }
            let hinted = outgoing(preview)
            precondition(outgoing(full).indicatorPoint == nil && hinted.divider == nil)
            precondition(hinted.indicatorPoint == CGPoint(x: 1006, y: 672))
            precondition(hinted.frames == outgoing(full).frames && hinted.offset == outgoing(full).offset)
            let reversed = layout.geometry(aspects: aspects.reversed())
            precondition(reversed.divider == 676)
            let guide = HalfTurnGuide(pageHeight: sheets.frames[0].height, visibleHeight: area.height)
            precondition(guide.fraction(at: -5) == nil && guide.fraction(at: .nan) == nil)
            precondition(guide.position(for: .infinity) == sheets.divider)
            let moved = layout.geometry(aspects: aspects, dividerFraction: guide.fraction(at: 748))
            precondition(moved.frames == sheets.frames && moved.divider == 748)
            precondition(outgoing(preview, fraction: guide.fraction(at: 748)).indicatorPoint?.y == moved.divider)
            precondition(guide.position(for: guide.fraction(at: area.height + 120)) == area.height - 30)
            precondition(guide.position(for: guide.fraction(at: 0)) == sheets.divider)
            precondition(!moved.scrollsVertically && moved.offset == .zero)
            precondition(layout.geometry(aspects: [aspects[0]]).divider == nil)
        }
        let edge = CGRect(x: 240, y: half.divider! - 10, width: 20, height: 20)
        for slot in 0...1 {
            let delta: CGFloat = slot == 0 ? 100 : -100
            let visible = half.visibleBounds(of: edge.offsetBy(dx: 0, dy: delta), on: slot)
            precondition(visible == CGRect(origin: .zero, size: edge.size))
            precondition(half.visibleBounds(of: edge.offsetBy(dx: 0, dy: -delta), on: slot).isEmpty)
            let partial = half.visibleBounds(of: edge, on: slot)
            precondition(partial.contains(CGPoint(x: 10, y: 15)) == (slot == 0))
            precondition(partial.contains(CGPoint(x: 10, y: 5)) == (slot == 1))
        }
        let box = CGSize(width: 100, height: 200)
        precondition(box.fittingPage(aspect: 2) == CGSize(width: 100, height: 50))
        precondition(box.fittingPage(aspect: 0.25) == CGSize(width: 50, height: 200))
        precondition(box.fittingPage(aspect: 0) == .zero)
        print("Reader geometry and paging passed for 200 document layouts")
    }

    static func checkPageNumbers() {
        for (first, preview, labels) in [
            (1, 0, ["1", "2", "3", "4"]),
            (37, 0, ["37", "38", "39", "40"]),
            (0, 1, ["i", "1", "2", "3"]),
            (-1, 2, ["i", "ii", "1", "2"]),
            (-20, 0, ["i", "ii", "iii", "iv"]),
        ] {
            let pages = PageNumbering(first: first, count: labels.count)
            precondition(pages.previewPage == preview && pages.lastLabel == labels.last)
            precondition(labels.indices.map(pages.label) == labels)
            let offset = PageNumbering.offset(count: labels.count) { labels[$0] }
            let imported = PageNumbering(first: offset, count: labels.count)
            precondition(labels.indices.map(imported.label) == labels)
        }
        precondition(PageNumbering(first: -100, count: 120).label(98) == "xcix")
        precondition(PageNumbering.offset(count: 3) { ["i", "A", "1"][$0] } == nil)
        precondition(PageNumbering.offset(count: 3) { ["3", "4a", "5"][$0] } == nil)
        precondition(PageNumbering.offset(count: 1) { _ in "1" } == nil)
        precondition(PageNumbering(count: 0).lastLabel == "1")
        print("PASS: printed numbers, front matter, preview position and PDF labels")
    }

    private static func checkPageTurns() {
        let size = CGSize(width: 1366, height: 1024)
        let layout = SpreadLayout(container: size, options: .init(), isHalfStep: false)
        let aspects: [CGFloat] = [0.7, 1.6, 0.8]
        let start = ReadingPosition(page: 0)
        let middle = ReadingPosition(page: 1)
        func turn(_ direction: TurnDirection, from current: ReadingPosition, atEdge: Bool) -> SpreadLayout.Turn {
            layout.turn(direction, from: current, pageCount: aspects.count,
                        contentHeight: layout.geometry(aspects: [aspects[current.page]]).content.height,
                        zoomed: false, atEdge: atEdge)
        }
        precondition(turn(.previous, from: start, atEdge: false) == .scroll(.top))
        precondition(turn(.previous, from: start, atEdge: true) == .flip)
        precondition(turn(.next, from: start, atEdge: false) == .scroll(.bottom))
        precondition(turn(.next, from: start, atEdge: true) == .page(middle, anchor: .top))
        // The short outgoing sheet still lands at the bottom of its taller predecessor.
        let back = turn(.previous, from: middle, atEdge: true)
        precondition(back == .page(start, anchor: .bottom))
        let partial = SpreadLayout(container: CGSize(width: 1024, height: 1366),
                                   options: .init(halfPageTurns: true), isHalfStep: false)
        let half = partial.turn(.previous, from: middle, pageCount: 3, contentHeight: 1500, zoomed: false, atEdge: true)
        precondition(half == .page(.init(page: 0, half: true), anchor: .top))
    }

    static func checkTurnDirection() {
        for reversed in [false, true] {
            var options = ViewingOptions(rightToLeft: reversed)
            let leading: CGFloat = reversed ? 0.9 : 0.1
            let trailing = 1 - leading
            precondition(options.tapZone(at: leading) == .left)
            precondition(options.tapZone(at: trailing) == .right)
            precondition(options.tapZone(at: 0.5) == .centre)
            precondition(options.tapZone(at: 0.3) == (reversed ? .right : .left))
            precondition(options.tapZone(at: 0.7) == (reversed ? .left : .right))
            for x: CGFloat in [0, 0.3, 0.5, 0.7, 1] {
                precondition(options.tapZone(at: x, tapEnabled: false) == .centre)
                precondition(options.tapZone(at: x, zoomed: true) == .centre)
            }
            options.performanceMode = true
            precondition(options.tapZone(at: leading, tapEnabled: false) == .left)
            precondition(options.tapZone(at: trailing, tapEnabled: false) == .right)
            precondition(options.tapZone(at: leading) == .left)
            precondition(options.tapZone(at: 0.5) == .right && options.tapZone(at: trailing) == .right)
            precondition(options.horizontalTurn(.next) == (reversed ? .previous : .next))
            precondition(options.horizontalTurn(.previous) == (reversed ? .next : .previous))
            precondition(options.horizontalOffset(leading - trailing) < 0)

            let earlier: CGFloat = reversed ? 1024 : -1024
            options.pageTransition = .stack
            precondition(options.pageOffsets(for: .next, width: 1024) == (earlier, 0))
            precondition(options.pageOffsets(for: .previous, width: 1024) == (0, earlier))
            options.pageTransition = .slide
            precondition(options.pageOffsets(for: .next, width: 1024) == (earlier, -earlier))
            precondition(options.pageOffsets(for: .previous, width: 1024) == (-earlier, earlier))
        }
        print("Horizontal tap, performance mode, swipe and drag directions passed")
    }

    static func checkFingerSwipes() {
        for rtl in [false, true] {
            let options = ViewingOptions(rightToLeft: rtl)
            func swipe(_ x: CGFloat, _ dx: CGFloat, _ dy: CGFloat, _ seconds: Double) -> TurnDirection? {
                options.fingerTurn(startFraction: x / 1024, translation: CGSize(width: dx, height: dy),
                                   duration: seconds)
            }

            // Upright 1024 pt iPad. Slow swipes from the margins keep their side.
            let left: TurnDirection = rtl ? .next : .previous
            let right = left.flipped
            precondition(swipe(198, 0, -294, 0.75) == left)
            precondition(swipe(876, 0, 294, 0.75) == right)
            precondition(swipe(208, -120, 0, 0.44) == left)
            precondition(swipe(870, 100, 0, 0.34) == right)
            precondition(swipe(198, 0, -294, 0.195) == .next)
            precondition(swipe(876, 0, 294, 0.195) == .previous)
            precondition(swipe(208, -120, 0, 0.15) == right)
            precondition(swipe(874, 120, 0, 0.14) == left)
            precondition(swipe(482, 0, -294, 0.75) == .next)
            precondition(swipe(484, 0, 294, 0.75) == .previous)
            precondition(swipe(718, 0, 290, 0.75) == .previous)
            precondition(swipe(360, 268, -218, 0.61) == left)
            precondition(swipe(484, -332, 0, 0.9) == right)
            precondition(swipe(488, 0, -34, 0.24) == nil)
            precondition(swipe(488, 0, -35, 0.32) == .next)
            precondition(swipe(522, -34, 0, 0.32) == nil)
            precondition(swipe(522, -36, 0, 0.32) == right)
        }
        print("Finger swipes, side drags and short releases passed")
    }

    static func checkSeekBar() {
        // Measured on a 1024 pt iPad. Dot centres are in native pixels.
        for (count, markers, firstX) in [(4, 4, 879), (7, 7, 747), (10, 10, 615),
                                        (28, 28, 41), (42, 40, 41), (396, 40, 41)] {
            let layout = SeekBarLayout(width: 1024, pages: count)
            precondition(layout.markers == markers && layout.markerX(0) * 2 == CGFloat(firstX))
            precondition(layout.markerX(markers - 1) * 2 == CGFloat(2048 - firstX))
        }
        let parent = SeekBarLayout(width: 1024, pages: 4)
        precondition((0..<4).map { parent.isMinor($0, itemPages: 1..<3) } == [true, false, false, true])
        precondition((0..<4).map { parent.isMinor($0, itemPages: 3..<4) } == [true, true, true, false])
        let full = SeekBarLayout(width: 1024, pages: 4, fullWidth: true)
        precondition(full.markers == 22 && full.inset == 20.5)
        for index in 0..<full.markers {
            precondition(full.isMinor(index) == !index.isMultiple(of: 7))
            if !full.isMinor(index) { precondition(full.markerX(index) == full.thumbX(index / 7)) }
        }
        let reversed = SeekBarLayout(width: 1024, pages: 4, rightToLeft: true)
        for (page, centre) in [1169, 1073, 975].enumerated() {
            precondition(reversed.isMinor(page, itemPages: 1..<3) == (page == 0))
            precondition(abs(reversed.thumbX(page) * 2 - CGFloat(centre)) < 1)
            precondition(reversed.page(at: CGFloat(centre) / 2) == page)
        }
        for width: CGFloat in [320, 768, 1024, 1366] {
            for count in 2...396 {
                let layout = SeekBarLayout(width: width, pages: count)
                let fullRTL = SeekBarLayout(width: width, pages: count, rightToLeft: true, fullWidth: true)
                precondition(fullRTL.inset == 20.5 && fullRTL.markers <= Int(width / 25))
                let mirrored = SeekBarLayout(width: width, pages: count, rightToLeft: true)
                precondition(mirrored.page(at: -50) == count - 1 && mirrored.page(at: width + 50) == 0)
                precondition(mirrored.markerX(0) == layout.markerX(layout.markers - 1))
                precondition(layout.page(at: -50) == 0 && layout.page(at: width + 50) == count - 1)
                for page in 0..<count {
                    precondition(fullRTL.page(at: fullRTL.thumbX(page)) == page)
                    precondition(layout.page(at: layout.thumbX(page)) == page)
                    precondition(mirrored.thumbX(page) == layout.thumbX(count - 1 - page))
                    precondition(mirrored.page(at: mirrored.thumbX(page)) == page)
                    if layout.markers == count { precondition(layout.markerX(page) == layout.thumbX(page)) }
                }
            }
        }
        print("PASS: seek bar marker positions, endpoints and page selection")
    }
}

// The generic queue is checked without the database-backed setlist model.
struct SetlistOrder: Sendable {}
