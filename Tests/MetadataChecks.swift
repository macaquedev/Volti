import Foundation

@main
enum MetadataChecks {
    @MainActor private static func checkLibraryDraft(_ score: Score) {
        let alto: Int64 = 11, zone: Int64 = 22
        var preview = score
        preview.pageCount = 4
        precondition(MetadataOpenTarget.preview.startPage(for: preview, previewIndex: 1) == 1)
        precondition(MetadataOpenTarget.newTab.startPage(for: preview, previewIndex: 1) == 0)
        preview.pageCount = 2
        precondition(MetadataOpenTarget.preview.startPage(for: preview, previewIndex: 3) == 1)
        precondition(MetadataOpenTarget.preview.startPage(for: preview, previewIndex: -1) == 0)
        let single = MetadataEditor(scores: [score], library: LibraryModel())
        precondition(single.libraries.canEdit && single.visibleFields == MetadataField.allCases)
        precondition(single.libraries.selection(for: nil) == .all && !single.hasUnsavedChanges)
        single.libraries.toggle(alto)
        single.libraries.toggle(zone)
        precondition(single.libraries.selection(for: alto) == .all)
        precondition(single.libraries.selection(for: zone) == .all)
        precondition(single.libraries.selection(for: nil) == .none)
        precondition(single.libraries.changes?.original == [1: []])
        precondition(single.libraries.changes?.desired == [1: [alto, zone]])
        precondition(single.hasUnsavedChanges && single.updatedScores() == [score])
        single.libraries.toggle(alto)
        precondition(single.libraries.changes?.desired == [1: [zone]])
        single.libraries.toggle(nil)
        precondition(single.libraries.changes == nil && !single.hasUnsavedChanges)

        // Only deselecting a named library on a single physical score and
        // tapping Save can detach that library's setlist occurrences.
        let assigned = MetadataEditor(scores: [score], library: LibraryModel(), libraryScores: [zone: [1], alto: [1]])
        precondition(!assigned.libraries.allowsDetachment(on: .checkmark))
        assigned.libraries.toggle(zone)
        precondition(assigned.libraries.changes?.desired == [1: [alto]])
        precondition(assigned.libraries.allowsDetachment(on: .checkmark))
        for target in [MetadataOpenTarget.preview, .newTab] {
            precondition(!assigned.libraries.allowsDetachment(on: .open(target)))
        }
        assigned.libraries.toggle(zone)
        precondition(!assigned.libraries.allowsDetachment(on: .checkmark) && !assigned.hasUnsavedChanges)
        assigned.libraries.toggle(zone)
        assigned.libraries.toggle(nil)
        precondition(!assigned.libraries.allowsDetachment(on: .checkmark))
        precondition(assigned.libraries.changes?.desired == [1: []])
        single.libraries.toggle(zone)
        precondition(!single.libraries.allowsDetachment(on: .checkmark))

        var other = score
        other.id = 2
        var lists = LibraryModel()
        lists.setlists = [(10, false), (11, false), (12, false), (13, false), (14, true)]
        lists.itemsBySetlist = [
            10: [.init(scoreID: 1), .init(scoreID: nil), .init(scoreID: 2)],
            11: [.init(scoreID: nil), .init(scoreID: 2), .init(scoreID: 1)],
            12: [.init(scoreID: 2), .init(scoreID: nil)],
            13: [.init(scoreID: 1), .init(scoreID: 1)]
        ]
        let one = MetadataEditor(scores: [score], library: lists)
        precondition(one.setlistMembership == [10: true, 11: true, 12: false, 13: true])
        precondition(one.membershipChanges.isEmpty)
        one.setlistMembership[12] = true
        precondition(one.membershipChanges == [12: true])
        let two = MetadataEditor(scores: [score, other], library: lists)
        precondition(two.setlistMembership == [10: true, 11: true, 12: false, 13: false])
        precondition(two.membershipChanges.isEmpty)
        print("PASS: setlist membership for single and batch edits, placeholders, repeats and folders")

        // One of two selected scores belongs to Zone. Score 3 is outside the batch.
        let batch = MetadataEditor(scores: [score, other], library: LibraryModel(),
                                   libraryScores: [zone: [1, 3], alto: [3]])
        precondition(batch.libraries.canEdit && batch.visibleFields.first == .composers)
        batch.previewIndex = 1
        precondition(batch.previewScore == other && !batch.hasUnsavedChanges)
        precondition(batch.libraries.selection(for: zone) == .mixed)
        precondition(batch.libraries.selection(for: nil) == .none)
        precondition(batch.libraries.selection(for: alto) == .none)
        batch.libraries.toggle(zone)
        precondition(batch.libraries.selection(for: zone) == .all)
        precondition(batch.libraries.changes?.original == [2: []])
        precondition(batch.libraries.changes?.desired == [2: [zone]])
        batch.libraries.toggle(zone)
        precondition(batch.libraries.selection(for: zone) == .none)
        precondition(batch.libraries.selection(for: nil) == .all)
        precondition(!batch.libraries.allowsDetachment(on: .checkmark))
        precondition(batch.libraries.changes?.original == [1: [zone]])
        precondition(batch.libraries.openingMembers == [zone: [1, 3], alto: [3]])
        precondition(batch.libraries.changes?.desired == [1: []])
        batch.libraries.toggle(zone)
        batch.libraries.toggle(nil)
        precondition(batch.libraries.selection(for: nil) == .all)
        precondition(batch.libraries.changes?.desired == [1: []])
        precondition(batch.hasUnsavedChanges && batch.updatedScores() == [score, other])
        // Manual and title order change row positions. Membership follows the library ID.
        let manual = [(id: zone, title: "Zone"), (id: alto, title: "Alto")]
        let byTitle = SortKey.ordered(manual, ignoreArticles: false, by: \.title)
        precondition(byTitle.map(\.id) == [alto, zone])
        var shared = LibraryMembershipDraft(itemIDs: [1, 2], members: [zone: [1], alto: [1, 2]])
        precondition(manual.map { shared.selection(for: $0.id) } == [.mixed, .all])
        precondition(byTitle.map { shared.selection(for: $0.id) } == [.all, .mixed])
        shared.toggle(byTitle[1].id)
        precondition(shared.changes?.original == [2: [alto]])
        precondition(shared.changes?.desired == [2: [alto, zone]])
        shared.toggle(manual[0].id)
        precondition(shared.changes?.original == [1: [alto, zone]])
        precondition(shared.changes?.desired == [1: [alto]])
        shared.toggle(nil)
        precondition(shared.changes?.original == [1: [alto, zone], 2: [alto]])
        precondition(shared.changes?.desired == [1: [], 2: []])
        print("PASS: single and mixed library selections, No Libraries, stable IDs across sorting and changed scores")
    }

    @MainActor private static func checkBatchCategories(_ base: Score) {
        var first = base
        first.tags = "Study"
        first.genres = "Choir"
        first.labels = "Blue"
        first.composer = "Composer"
        var second = first
        second.id = 23
        second.title = "Suite"
        // Shared scalar fields must survive differing titles and blank batch lists.
        // A later mismatch can clear the last common value, never restore it.
        var other = second
        other.rating = 0
        other.durationSeconds = nil
        other.tempo = nil
        other.musicalKey = "B♭m"
        var sharedKey = MetadataValues()
        sharedKey.key = "B♭m"
        precondition(MetadataValues.common([first, other, first]) == sharedKey)
        var different = other
        different.musicalKey = nil
        precondition(MetadataValues.common([first, other, different, first]) == MetadataValues())
        precondition(MetadataValues.common([first]) == MetadataValues(first))

        let scores = [first, second]
        let editor = MetadataEditor(scores: scores, library: LibraryModel())
        let lists: Set<MetadataField> = [.composers, .genres, .tags, .labels]
        editor.stepPreview(forward: false, count: scores.count)
        precondition(editor.previewIndex == 0 && editor.previewScore == first)
        editor.stepPreview(forward: true, count: scores.count)
        editor.stepPreview(forward: true, count: scores.count)
        precondition(editor.previewIndex == 1 && editor.previewScore == second)
        editor.stepPreview(forward: false, count: scores.count)
        precondition(editor.previewIndex == 0 && editor.previewScore == first)
        precondition(editor.adding == lists && editor.applied == lists)
        precondition(editor.values.composers == "" && editor.values.tags == "" &&
                     editor.values.genres == "" && editor.values.labels == "")
        precondition(!editor.hasUnsavedChanges && editor.updatedScores() == scores)

        editor.focus(.tags)
        editor.edit("Recital", in: .tags)
        precondition(editor.updatedScores().allSatisfy { $0.tags == "Study, Recital" })
        editor.toggle(.tags)
        precondition(editor.updatedScores().allSatisfy { $0.tags == "Recital" })
        precondition(editor.adding == lists.subtracting([.tags]) && editor.applied == lists)
        editor.edit("", in: .tags)
        precondition(editor.updatedScores().allSatisfy { $0.tags == nil && $0.genres == first.genres })
        editor.focus(.reference)
        precondition(editor.updatedScores().allSatisfy { $0.tags == nil })
        editor.toggle(.tags)
        precondition(!editor.hasUnsavedChanges && editor.updatedScores() == scores)
        editor.edit("Demo", in: .reference)
        precondition(editor.updatedScores().allSatisfy { $0.reference == "Demo" && $0.tags == "Study" })

        // Even identical persisted lists open blank, and duplicate-only Add
        // must preserve the original separators and repeated entries.
        let categoryFields: [(MetadataField, WritableKeyPath<Score, String?>)] = [
            (.composers, \.composer), (.genres, \.genres), (.tags, \.tags), (.labels, \.labels)
        ]
        for (field, key) in categoryFields {
            let original = scores.map { score in
                var copy = score
                copy[keyPath: key] = "  Shared,Shared  "
                return copy
            }
            let draft = MetadataEditor(scores: original, library: LibraryModel())
            draft.focus(field)
            draft.edit("Shared, Shared", in: field)
            precondition(draft.adding.contains(field) && !draft.hasUnsavedChanges)
            precondition((try? draft.scoresForSaving(parent: nil)) == original)

            draft.edit("Shared, Added, Added", in: field)
            var expected = original
            for index in expected.indices { expected[index][keyPath: key] = "Shared, Shared, Added" }
            precondition((try? draft.scoresForSaving(parent: nil)) == expected)
            draft.edit("", in: field)
            draft.toggle(field)
            for index in expected.indices { expected[index][keyPath: key] = nil }
            precondition(draft.hasUnsavedChanges && (try? draft.scoresForSaving(parent: nil)) == expected)
            draft.endEditing(field)
            precondition((try? draft.scoresForSaving(parent: nil)) == expected)
            draft.toggle(field)
            precondition(draft.adding.contains(field) && !draft.hasUnsavedChanges)
            precondition((try? draft.scoresForSaving(parent: nil)) == original)

            let empty = MetadataEditor(scores: expected, library: LibraryModel())
            empty.toggle(field)
            precondition(!empty.adding.contains(field) && !empty.hasUnsavedChanges)
            precondition((try? empty.scoresForSaving(parent: nil)) == expected)
            empty.toggle(field)
            precondition(empty.adding.contains(field) && !empty.hasUnsavedChanges)
        }

        let single = MetadataEditor(scores: [first], library: LibraryModel())
        precondition(single.adding.isEmpty && single.applied.isEmpty && single.values.tags == "Study")
        single.edit("Solo", in: .tags)
        precondition(single.updatedScores().first?.tags == "Solo" && single.adding.isEmpty)
        single.toggle(.tags)
        precondition(!single.hasUnsavedChanges && single.updatedScores() == [first])
        print("PASS: batch category Add and Replace, empty edits, single-score toggles")
    }

    @MainActor private static func checkMixedItemEdits(_ parent: Score) {
        checkBatchCategories(parent)
        var score = parent
        score.tags = "Strings,  Strings, strings"
        score.composer = "Score Artist"
        score.fileSize = 8_420
        var item = parent
        item.fileSize = score.fileSize
        item.id = 21
        item.filename = ".Bookmarks/17"
        item.bookmarkID = 17
        item.parentScoreID = parent.id
        item.parentFilename = parent.filename
        item.parentAddedAt = parent.addedAt
        item.bookmarkStart = 1
        item.bookmarkEnd = 2
        item.pageCount = 2
        item.composer = "Item Artist"
        item.tags = "  Brass"
        item.title = "Item"
        var page = item
        page.id = 22
        page.bookmarkID = 18
        page.filename = ".Bookmarks/18"
        page.bookmarkEnd = nil
        page.pageCount = 1
        // Even a stale Libraries action cannot edit the parent or any child.
        for selection in [[item], [page], [item, page], [score, item], [item, score]] {
            let draft = MetadataEditor(scores: selection, library: LibraryModel(), libraryScores: [11: [1, 21, 22]])
            precondition(!draft.libraries.canEdit)
            draft.libraries.toggle(nil)
            draft.libraries.toggle(12)
            precondition(draft.libraries.changes == nil && !draft.hasUnsavedChanges)
            precondition(!draft.libraries.allowsDetachment(on: .checkmark))
            precondition(draft.updatedScores() == selection)
        }
        let original = [score, item]
        let batch = MetadataEditor(scores: original, library: LibraryModel())
        precondition(batch.visibleFields == MetadataField.allCases.filter { $0 != .title })
        precondition(MetadataField.tempo.adjacent(backwards: false, in: batch.visibleFields) == .composers)
        precondition(MetadataField.composers.adjacent(backwards: true, in: batch.visibleFields) == .tempo)
        precondition(batch.previewScore == score && batch.previewBytes == 16_840)
        batch.previewIndex = 1
        precondition(batch.previewScore == score && !batch.hasUnsavedChanges)
        precondition(batch.updatedScores() == original)
        let reversed = MetadataEditor(scores: [item, score], library: LibraryModel())
        precondition(reversed.previewScore == score)
        var stale = score
        stale.sha256 += "-changed"
        let mismatch = MetadataEditor(scores: [item, stale], library: LibraryModel())
        precondition(mismatch.previewScore == item)
        let childOnly = MetadataEditor(scores: [item, page], library: LibraryModel())
        precondition(childOnly.previewScore == item)
        // A stale first match must not silently fall through to a later duplicate.
        let duplicate = MetadataEditor(scores: [item, stale, score], library: LibraryModel())
        precondition(duplicate.previewScore == item)

        var secondParent = score
        secondParent.id = 30
        secondParent.filename = "Second.pdf"
        var secondItem = item
        secondItem.id = 31
        secondItem.bookmarkID = 19
        secondItem.parentScoreID = secondParent.id
        secondItem.parentFilename = secondParent.filename
        var unassigned = score
        unassigned.id = nil
        let mixed = [item, page, unassigned, secondParent, secondItem, score]
        let covers = [score, page, unassigned, secondParent, secondParent, score]
        let previews = MetadataEditor(scores: mixed, library: LibraryModel())
        for index in mixed.indices.reversed() {
            previews.previewIndex = index
            precondition(previews.previewScore == covers[index])
        }
        precondition(previews.scores == mixed && !previews.hasUnsavedChanges)
        batch.focus(.composers)
        batch.edit("  \t", in: .composers)
        precondition(!batch.hasUnsavedChanges && batch.updatedScores() == original)
        batch.focus(.tags)
        batch.toggle(.tags)
        batch.toggle(.tags)
        precondition(batch.adding.contains(.tags))
        precondition(!batch.hasUnsavedChanges && batch.updatedScores() == original)
        // A duplicate-only Add must not silently rewrite one row while
        // another row receives the same tag and both receive other edits.
        let simultaneous = MetadataEditor(scores: original, library: LibraryModel())
        simultaneous.focus(.tags)
        simultaneous.edit("STRINGS, Strings", in: .tags)
        simultaneous.focus(.reference)
        simultaneous.edit("Cue", in: .reference)
        simultaneous.focus(.duration)
        simultaneous.edit("12345", in: .duration)
        simultaneous.focus(.tempo)
        simultaneous.edit("999", in: .tempo)
        var expectedBatch = original
        expectedBatch[1].tags = "Brass, STRINGS"
        for index in expectedBatch.indices {
            expectedBatch[index].reference = "Cue"
            expectedBatch[index].durationSeconds = 5025
            expectedBatch[index].tempo = 300
        }
        precondition(simultaneous.updatedScores() == expectedBatch)
        simultaneous.focus(nil)
        precondition((try? simultaneous.scoresForSaving(parent: nil)) == expectedBatch)
        let repeated = MetadataEditor(scores: expectedBatch, library: LibraryModel())
        repeated.edit("strings", in: .tags)
        precondition(!repeated.hasUnsavedChanges && repeated.updatedScores() == expectedBatch)
        repeated.edit("strings, Flute, flute", in: .tags)
        let added = repeated.updatedScores().map(\.tags)
        precondition(added == ["Strings, Strings, strings, Flute", "Brass, STRINGS, Flute"])
        // A deliberate Replace on the empty field still clears mixed values.
        batch.toggle(.composers)
        precondition(batch.updatedScores().allSatisfy { $0.composer == nil })
        batch.toggle(.composers)
        let longTitle = String(repeating: "🎵/e\u{301}", count: 4096)
        let expected = String(repeating: "🎵e\u{301}", count: 4096)
        batch.focus(.title)
        batch.edit("  " + longTitle + "  ", in: .title)
        score.title = expected
        item.title = expected
        precondition((try? batch.scoresForSaving(parent: nil)) == [score, item])
        batch.toggle(.title)
        precondition(batch.updatedScores() == original && !batch.hasUnsavedChanges)
        print("PASS: batch fields preserve mixed values, empty Add, explicit clear, long titles and Item identity")
    }

    @MainActor private static func checkItemMetadata(_ parent: Score) {
        var item = parent
        item.id = 20
        item.filename = ".Bookmarks/7"
        item.bookmarkID = 7
        item.parentScoreID = parent.id
        item.parentFilename = parent.filename
        item.parentAddedAt = parent.addedAt
        item.bookmarkStart = 1
        item.bookmarkEnd = 2
        item.pageCount = 2
        let editor = MetadataEditor(scores: [item], library: LibraryModel())
        precondition(editor.previewScore == item)
        precondition(editor.visibleFields.first == .title && !editor.libraries.canEdit)
        func checkResolution(_ update: ItemPageDraft.Resolution.Update,
                             invalidStart: Bool = false, invalidEnd: Bool = false) {
            guard let result = editor.itemPages?.resolve(in: parent.pageCount) else { preconditionFailure() }
            precondition(result.update == update)
            precondition(result.invalidStart == invalidStart && result.invalidEnd == invalidEnd)
            if case .item(let range) = update { precondition(result.previewRange == range) }
            else { precondition(result.previewRange == nil) }
        }
        precondition(editor.itemPages?.start.text == "2" && editor.itemPages?.end.text == "3")
        precondition(!editor.hasUnsavedChanges)
        editor.itemPages?.start.text = "1"
        precondition(editor.hasUnsavedChanges)
        editor.itemPages?.start.applied = false
        checkResolution(.item(1...2))
        precondition(!editor.hasUnsavedChanges)
        editor.values.title = "Item"
        editor.values.composers = "Item Artist"
        editor.marginZoom = 1.25
        editor.itemPages?.end.text = String(parent.pageCount)
        var expected = item
        expected.title = "Item"
        expected.composer = "Item Artist"
        expected.bookmarkEnd = parent.pageCount - 1
        precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        editor.itemPages?.start.applied = true
        expected.bookmarkStart = 0
        precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        precondition(editor.scores == [item])
        var stale = parent
        stale.sha256 += "changed"
        precondition((try? editor.scoresForSaving(parent: stale)) == nil)
        precondition((try? editor.scoresForSaving(parent: nil)) == nil)
        expected.bookmarkStart = item.bookmarkStart
        expected.bookmarkEnd = item.bookmarkEnd
        for invalid in ["", "4", "99"] {
            editor.itemPages?.end.text = "3"
            editor.itemPages?.start.text = invalid
            checkResolution(.unchanged, invalidStart: true)
            precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        }
        editor.itemPages?.start.text = "3"
        for invalid in ["", "-1", "00", "2", "3.5", String(parent.pageCount + 1), String(Int.max) + "0"] {
            editor.itemPages?.end.text = invalid
            checkResolution(.unchanged, invalidStart: invalid == "2", invalidEnd: invalid == String(parent.pageCount + 1))
            precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        }
        editor.itemPages?.end.text = "0"
        editor.itemPages?.end.applied = false
        checkResolution(.item(2...2))
        precondition((try? editor.scoresForSaving(parent: parent))?.first?.bookmarkEnd == 2)
        editor.itemPages?.end.applied = true
        checkResolution(.page(2))
        expected.bookmarkStart = 2
        expected.bookmarkEnd = nil
        precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        editor.itemPages?.start.text = "99"
        checkResolution(.unchanged, invalidStart: true)
        precondition((try? editor.scoresForSaving(parent: parent))?.first?.bookmarkEnd == item.bookmarkEnd)
        editor.itemPages?.end.text = "99"
        checkResolution(.unchanged, invalidStart: true, invalidEnd: true)
        precondition((try? editor.scoresForSaving(parent: parent))?.first?.bookmarkEnd == item.bookmarkEnd)
        editor.itemPages?.start.text = "3"
        editor.itemPages?.end.text = "3"
        checkResolution(.item(2...2))
        expected.bookmarkEnd = 2
        precondition((try? editor.scoresForSaving(parent: parent)) == [expected])
        var page = item
        page.bookmarkEnd = nil
        page.pageCount = 1
        for scores in [[parent], [page], [item, parent]] {
            let other = MetadataEditor(scores: scores, library: LibraryModel())
            precondition(other.itemPages == nil && !other.hasUnsavedChanges)
            precondition((try? other.scoresForSaving(parent: nil)) == scores)
        }
        print("PASS: Item-only metadata, parent identity, inclusive bounds and unchecked endpoints")
    }

    private static func checkMetadataDescriptors() {
        let expected = [
            ("composers", "Composers", "signature"), ("genres", "Genres", "theatermasks"),
            ("tags", "Tags", "circle.grid.2x1"), ("labels", "Labels", "tag")
        ]
        precondition(ScoresSegment.allCases.map(\.rawValue) == ["allScores", "recent"] + expected.map { $0.0 })
        precondition(ScoresSegment.allScores.descriptor == .init("All Scores", "music.note.square.stack"))
        precondition(ScoresSegment.recent.descriptor == .init("Recents", "clock.arrow.circlepath"))
        precondition(FilterCategory.setlists.descriptor == .init("Setlists", "music.note.list"))
        for (key, title, symbol) in expected {
            let field = MetadataField(rawValue: key)!
            let segment = ScoresSegment(rawValue: key)!
            let filter = FilterCategory(rawValue: key)!
            precondition(field.descriptor == .init(title, symbol) && segment.descriptor == field.descriptor)
            precondition(filter.descriptor == field.descriptor && field.category == filter && segment.category == filter)
        }
        precondition(MetadataField.title.descriptor == .init("Title", "a.circle"))
        print("PASS: stable metadata, score and filter keys, segment order and shared titles and symbols")
    }

    @MainActor private static func checkEmbeddedFields(_ score: Score) {
        var original = score
        original.genres = "Old genre"
        original.tags = "Old tag"
        let empty = PDFDocumentInfo(title: nil, author: nil, subject: nil, keywords: nil)
        precondition(empty.changes.isEmpty && empty.applyingBulkFetch(to: original) == original)
        let title = PDFDocumentInfo(title: original.title, author: nil, subject: nil, keywords: nil)
        precondition(title.confirmation == "Fetch will make the following changes:\nTitle: \(original.title)")
        let extra = PDFDocumentInfo(title: nil, author: nil, subject: "Solo", keywords: "Trio")
        precondition(extra.applyingBulkFetch(to: original) == original)
        let full = PDFDocumentInfo(title: "Piece", author: "Bach", subject: "Solo", keywords: "Trio, Wind")
        precondition(full.changes.map(\.field) == [.title, .composers, .genres, .tags])
        precondition(full.confirmation == "Fetch will make the following changes:\nTitle: Piece\nComposers: Bach\nGenres: Solo\nTags: Trio, Wind")
        var expected = original
        expected.title = "Piece"
        expected.composer = "Bach"
        precondition(full.applyingBulkFetch(to: original) == expected)
        let editor = MetadataEditor(scores: [original], library: LibraryModel())
        full.apply(to: &editor.values)
        expected.genres = "Solo"
        expected.tags = "Trio, Wind"
        precondition(editor.updatedScores() == [expected])
        print("PASS: single Fetch confirmation, four fields applied together and bulk title/author only")
    }

    @MainActor private static func checkPropertyEdits() {
        let suite = "VoltiTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("keep", forKey: "Other")
        let store = MetadataProperties(defaults: defaults)
        let palette = MetadataPropertyDraft.palette
        precondition(palette.count == 102 && Set(palette).count == palette.count)
        typealias Artwork = MetadataPropertyDraft.Artwork
        precondition(palette[13] == Artwork.clefBook.rawValue && palette[14] == Artwork.noteBook.rawValue)
        precondition(palette[17] == Artwork.pencil.rawValue)
        precondition(palette[34] == "target" && palette[63] == Artwork.amplifier.rawValue)
        precondition(palette[84] == "deskclock" && palette[87] == "music.note.house")
        precondition(palette[99] == Artwork.replay.rawValue)
        // An older selection may no longer be a default. Preserve its exact
        // stored ID, and avoid duplicate rows for symbols newly built in.
        let legacy = """
            {"fields":{"genres":{"symbol":"music.note.list"}},"customSymbols":["target","music.note.tv"]}
            """
        defaults.set(Data(legacy.utf8), forKey: "metadata.propertyOverrides")
        let migrated = MetadataPropertyDraft(.genres, preferences: MetadataProperties(defaults: defaults))
        precondition(migrated.symbol == "music.note.list" && !migrated.isChanged)
        precondition(migrated.symbols == palette + ["music.note.tv", "music.note.list"])
        defaults.removeObject(forKey: "metadata.propertyOverrides")
        print("PASS: property symbol grid order, legacy selections and custom palette deduplication")
        for field in MetadataField.allCases {
            var draft = MetadataPropertyDraft(field, preferences: store)
            precondition(!draft.isChanged && draft.symbols.contains(draft.symbol))
            draft.title = ""
            precondition(!draft.isChanged && draft.value == field.defaultDescriptor)
            draft.title = "Variants"
            precondition(draft.isChanged == (field != .title))
            draft.select("star")
            precondition(draft.symbols == palette && draft.symbol == "star")
            precondition(store.descriptor(for: field) == field.defaultDescriptor)
        }
        var title = MetadataPropertyDraft(.title, preferences: store)
        title.title = "Cannot Rename"
        title.select("star")
        store.save(title)
        var labels = MetadataPropertyDraft(.labels, preferences: store)
        labels.title = "Variants"
        labels.select("music.note.tv")
        store.save(labels)
        let reloaded = MetadataProperties(defaults: defaults)
        let changed = reloaded.descriptor(for: .labels)
        precondition(changed.title == "Variants" && changed.defaultTitle == "Labels" && changed.symbol == "music.note.tv")
        let category = ScoresSegment.labels.category!
        precondition(category.descriptor(using: reloaded) == changed)
        precondition(category.rawValue == "labels" && category.emptyName == "No Labels")
        precondition(FilterCategory.setlists.emptyName == "No Setlists")
        precondition(reloaded.descriptor(for: .title) == .init("Title", "star"))
        precondition(reloaded.descriptor(for: .composers) == MetadataField.composers.defaultDescriptor)
        var reset = MetadataPropertyDraft(.labels, preferences: reloaded)
        precondition(reset.symbols.last == "music.note.tv" && !reset.isChanged)
        reset.title = ""
        reset.select("tag")
        reloaded.save(reset)
        precondition(MetadataProperties(defaults: defaults).descriptor(for: .labels) == MetadataField.labels.defaultDescriptor)
        precondition(defaults.string(forKey: "Other") == "keep")
        precondition(MetadataCSV.columns[5] == "Labels")
        print("PASS: property edit isolation, Title exception, icon deduplication, persistence, reset and stable IDs")
    }

    @MainActor private static func checkTypingTitle(_ score: Score) {
        let editor = MetadataEditor(scores: [score], library: LibraryModel())
        let input = "0OSQA4731DF14E: 1/2?!.pdf"
        let title = editor.edit(input, in: .title)
        precondition(title == "0OSQA4731DF14E: 12?!.pdf" && editor.updatedScores().first?.title == title)
        precondition(editor.edit(input, in: .composers) == input)
        precondition(MetadataField.title.selection(3..<5, from: "🎵/A/B", to: "🎵AB") == 2..<3)
        precondition(MetadataField.title.selection(2..<2, from: "A/B", to: "AB") == 1..<1)
        print("PASS: slash stripping only during title entry, with UTF-16 caret preservation")
    }

    @MainActor private static func checkMIDIDraft(_ score: Score) {
        var legacy = score
        legacy.midiProgram = 37
        precondition(legacy.midi == ScoreMIDI() && !legacy.hasSameStoredMIDI(as: score))
        var channelOnly = score
        channelOnly.midiChannel = 2
        precondition(!channelOnly.hasSameStoredMIDI(as: score))
        let programOnly = legacy
        legacy.midiChannel = 16
        let editor = MetadataEditor(scores: [legacy], library: LibraryModel())
        let original = legacy.midi
        precondition(original == editor.midi && original.send.count == 1)
        precondition(original.open?.channel == 16 && original.open?.program == 37)
        precondition(original.send[0].program == 37 && original.send[0].msb == nil && original.send[0].lsb == nil)
        editor.midiAddRequest += 1
        precondition(!editor.hasUnsavedChanges && editor.updatedScores() == [legacy])
        editor.values.rating = 3
        let unrelated = editor.updatedScores()[0]
        precondition(unrelated.hasSameStoredMIDI(as: legacy) && unrelated.midi == original)
        editor.values.rating = legacy.rating
        var delay = MIDICommand(kind: .delay)
        delay.milliseconds = 300
        editor.midi.send.insert(delay, at: 0)
        precondition(editor.hasUnsavedChanges)
        let saved = editor.updatedScores()[0]
        precondition(saved.midiProgram == nil && saved.midiChannel == nil && saved.midi == editor.midi)
        let reopened = MetadataEditor(scores: [saved], library: LibraryModel())
        precondition(reopened.midi.send.first == delay && !reopened.hasUnsavedChanges)
        reopened.midi = ScoreMIDI(presetID: UUID())
        precondition(reopened.updatedScores()[0].midi == reopened.midi)
        editor.midi = original
        precondition(!editor.hasUnsavedChanges)
        editor.midi = ScoreMIDI()
        let cleared = editor.updatedScores()[0]
        precondition(cleared.midiData == nil && cleared.midi == ScoreMIDI())
        let batch = MetadataEditor(scores: [legacy, saved], library: LibraryModel())
        batch.midi = ScoreMIDI(send: [delay])
        precondition(batch.updatedScores() == [legacy, saved])
        var absent = score
        absent.id = 2
        let mixed = MetadataEditor(scores: [legacy, absent], library: LibraryModel())
        precondition(mixed.batchMIDI.isEditable && !mixed.hasUnsavedChanges)
        mixed.batchMIDI.draft.send = [delay]
        let appended = mixed.updatedScores()
        precondition(appended[0].midi.open == original.open && appended[0].midi.send == original.send + [delay])
        precondition(appended[1].midi == ScoreMIDI(send: [delay]))

        var outOfRange = legacy
        outOfRange.midiProgram = 128
        var duplicate = score
        duplicate.midi = ScoreMIDI(send: [delay, delay])
        var encodedEmpty = score
        encodedEmpty.midiData = Data(#"{"send":[]}"#.utf8)
        legacy.midiData = Data([0xFF])
        for invalid in [programOnly, channelOnly, outOfRange, duplicate, encodedEmpty, legacy] {
            precondition(invalid.midi == ScoreMIDI() && invalid.midiDraft == nil)
            let blocked = MetadataEditor(scores: [invalid, absent], library: LibraryModel())
            blocked.batchMIDI.mode = .replace
            blocked.batchMIDI.draft.send = [delay]
            precondition(!blocked.batchMIDI.isEditable && !blocked.hasUnsavedChanges)
            precondition(blocked.updatedScores() == [invalid, absent])
        }
        let damaged = MetadataEditor(scores: [legacy], library: LibraryModel())
        precondition(damaged.midi == ScoreMIDI() && damaged.updatedScores() == [legacy])
        var otherDamage = legacy
        otherDamage.midiData = Data([0xFE])
        precondition(otherDamage.midi == legacy.midi && !otherDamage.hasSameStoredMIDI(as: legacy))
        print("PASS: legacy MIDI projection, stable identity, ordered edits, clear, preset-only, malformed and batch isolation")
    }

    @MainActor private static func checkAudioDraft(_ first: Score) {
        let order: [ScoreTrack] = [.document("♪ Music.mp3"), .file("Recording.m4a"), .music(UInt64.max)]
        let editor = MetadataEditor(scores: [first], library: LibraryModel())
        editor.audioTracks = order
        let saved = editor.updatedScores()[0]
        precondition(editor.hasUnsavedChanges && saved.audioTracks == order)
        let reopened = MetadataEditor(scores: [saved], library: LibraryModel())
        precondition(reopened.audioTracks == order && !reopened.hasUnsavedChanges)
        let replacement = ScoreTrack.document("Renamed.mp3")
        reopened.audioFilesChanged([order[0]: replacement], [order[1]])
        precondition(!reopened.hasUnsavedChanges && reopened.audioTracks == [replacement, order[2]])
        reopened.setAudioTracks([order[2], replacement, order[2], order[1]])
        reopened.values.tags = "Draft"
        reopened.audioFilesChanged([replacement: order[0]], [order[2]])
        precondition(reopened.scores[0].audioTracks == [order[0]])
        precondition(reopened.updatedScores()[0].audioTracks == [order[0], order[1]])
        precondition(reopened.updatedScores()[0].tags == "Draft" && reopened.hasUnsavedChanges)
        let collision = MetadataEditor(scores: [saved], library: LibraryModel())
        collision.audioFilesChanged([order[0]: order[2]], [])
        precondition(collision.audioTracks == [order[1], order[2]] && !collision.hasUnsavedChanges)
        reopened.audioTracks = []
        precondition(reopened.updatedScores()[0].audioData == nil)
        var damaged = first
        damaged.audioData = Data([0xFE])
        let invalid = MetadataEditor(scores: [damaged], library: LibraryModel())
        invalid.audioFilesChanged([order[0]: replacement], [])
        precondition(invalid.audioTracks.isEmpty && invalid.updatedScores()[0] == damaged)
        let batch = MetadataEditor(scores: [saved, damaged], library: LibraryModel())
        batch.audioFilesChanged([order[0]: replacement], [order[1]])
        batch.setAudioTracks([])
        precondition(batch.audioTracks == order)
        batch.audioTracks = []
        precondition(batch.updatedScores() == [saved, damaged])
        print("PASS: ordered audio tracks, clear, damaged data and batch isolation")
    }

    @MainActor private static func checkPageNumber(_ score: Score) async throws {
        let editor = MetadataEditor(scores: [score], library: LibraryModel())
        editor.previewIndex = 6
        let rejected = ScoreStore { first, original in
            precondition(first == -2 && original == score)
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            try await editor.setPageNumber("-2", store: rejected)
            preconditionFailure("Numbering failure was ignored")
        } catch CocoaError.fileWriteUnknown {}
        precondition(editor.scores == [score] && editor.previewIndex == 6 && !editor.hasUnsavedChanges)

        editor.values.title = "Draft"
        let accepted = ScoreStore { first, original in
            precondition(first == -2 && original == score)
        }
        try await editor.setPageNumber("-2", store: accepted)
        precondition(editor.scores[0].firstPageNumber == -2 && editor.previewIndex == 3)
        precondition(editor.previewScore == editor.scores[0] && editor.previewBytes == score.fileSize)
        precondition(editor.updatedScores()[0].title == "Draft" && editor.hasUnsavedChanges)
        editor.values.title = score.title
        precondition(!editor.hasUnsavedChanges)
        print("PASS: immediate numbering updates only the committed baseline and preview after success")
    }

    @MainActor static func main() async throws {
        let score = Score(id: 1, filename: "Score.pdf", title: "Score", pageCount: 8,
                          addedAt: Date(), lastPage: 0, sha256: "", fileSize: 0, modifiedAt: Date(),
                          rating: 2, durationSeconds: 83, tempo: 88, musicalKey: "B♭ minor")
        try await checkPageNumber(score)
        checkMIDIDraft(score)
        checkAudioDraft(score)
        checkMetadataDescriptors()
        checkMixedItemEdits(score)
        checkItemMetadata(score)
        checkLibraryDraft(score)
        checkPropertyEdits()
        checkTypingTitle(score)
        checkEmbeddedFields(score)
        checkScoreRows(score)
        checkPageCoordinates(score)
        checkBookmarkMenu(score)
        checkCategoryRows(score)
        checkFilteredSections(score)
        checkScoreSorts(score)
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
        checkCSV(score)
        checkCSVPlan(score)
        checkLegacyCSV(score)
        checkCSVFormats(score)
        checkForScoreCSV(score)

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
        precondition(bulk.updatedScores().map(\.tags) == ["Classical", "Brass, Classical"])
        bulk.values.tags = ""
        precondition(bulk.adding == [.composers, .genres, .tags, .labels] && !bulk.hasUnsavedChanges)
        print("PASS: Info edits, field order, duration, tempo, keys, CSV, mixed values and overflow")
    }

    private static func checkCSV(_ sample: Score) {
        var first = sample
        first.title = "First\r\nSecond"
        first.reference = "𝄞, \"Café\"\n日本語\rB♭"
        first.composer = "A,\u{301}B\"\u{301}C"
        var second = sample
        second.id = 2
        second.filename = "Other, \"QA\".pdf"
        second.tags = "A\r\nB\nC"
        let scores = [first, second]
        // Fixed legacy input remains independent of the forScore writer.
        let csv = "Filename,Title,Composers,Reference,Tags\r\n"
            + "Score.pdf,\"First\r\nSecond\",\"A,\u{301}B\"\"\u{301}C\",\"𝄞, \"\"Café\"\"\n日本語\rB♭\",\r\n"
            + "\"Other, \"\"QA\"\".pdf\",Score,,,\"A\r\nB\nC\"\r\n"
        precondition(csv.contains("\"First\r\nSecond\""))
        precondition(MetadataCSV.apply(csv, to: scores) == scores)
        let withBOM = String(decoding: [0xEF, 0xBB, 0xBF] + csv.utf8, as: UTF8.self)
        precondition(MetadataCSV.apply(withBOM, to: scores) == scores)
        precondition(DelimitedText.csv.parse("a,b,\rc,d,\ne,\"f\"\"g\",") == [["a", "b", ""], ["c", "d", ""], ["e", "f\"g", ""]])
        precondition(DelimitedText.csv.parse("\" a \",\"\r\nb\r\n\"") == [[" a ", "\r\nb\r\n"]])
        for malformed in ["\"unfinished\r\nScore.pdf,Other", "\"end\"junk", "stray\"quote"] {
            let input = "Filename,Title\r\nScore.pdf,Valid\r\nScore.pdf," + malformed
            precondition(MetadataCSV.apply(input, to: scores).isEmpty)
        }
        var expected = first
        expected.title = "Updated"
        precondition(MetadataCSV.apply("Title,Filename\nUpdated,SCORE.PDF", to: scores) == [expected])
        print("PASS: metadata CSV multiline fields, Unicode, BOM, escaping, malformed quotes and partial headers")
    }

    private static func checkCSVPlan(_ sample: Score) {
        var other = sample
        other.id = 2
        other.filename = "Other.pdf"
        var bookmark = sample
        bookmark.bookmarkID = 1
        let scores = [sample, other, bookmark]
        let header = "Filename,Title,Tags\n"
        let first = "Score.pdf,\"One\nTwo\",A"
        let repeated = "\"Score.pdf\",\"One\nTwo\",\"A\""
        let text = header + [first, "Missing.pdf,X", repeated, "Other.pdf,Y"].joined(separator: "\n")
        let plan = try! MetadataCSV.plan(text, to: scores)
        precondition(plan.matchedCount == 2 && plan.unmatchedCount == 1 && plan.duplicateCount == 1)
        precondition(plan.edits.map(\.title) == ["One\nTwo", "Y"])
        let unchanged = "Score.pdf,Score"
        let same = try! MetadataCSV.plan(header + unchanged + "\n" + unchanged, to: scores)
        precondition(same.matchedCount == 1 && same.duplicateCount == 1 && same.edits.isEmpty)

        func reject(_ csv: String, _ expected: MetadataCSV.PlanError, using input: [Score]) {
            do {
                _ = try MetadataCSV.plan(csv, to: input)
                preconditionFailure("Accepted invalid metadata CSV")
            } catch {
                precondition(error as? MetadataCSV.PlanError == expected)
            }
        }
        for (a, b) in [(unchanged, first), (first, unchanged), (first, first + " "),
                       (unchanged, unchanged + ","), (unchanged, "SCORE.PDF,Score")] {
            let csv = header + [a, "Other.pdf,Y", b].joined(separator: "\n")
            reject(csv, .conflict(filename: "Score.pdf", firstRecord: 2, secondRecord: 4), using: scores)
            precondition(MetadataCSV.apply(csv, to: scores).isEmpty)
        }
        reject(header + first + "\n\"", .invalidCSV, using: scores)
        reject("Title\nNew", .missingFilename, using: scores)
        let strayItem = "Filename,Title\nScore.pdf,Part,2,3,Bach,,,,,2,1,,,0,0\n"
        reject(strayItem, .invalidCSV, using: scores)
        precondition((try? MetadataCSV.plan(Data(strayItem.utf8), to: scores)) == nil)
        precondition(MetadataCSV.apply(strayItem, to: scores).isEmpty)
        reject("Filename,Title,filename\nScore.pdf,New,Other.pdf\n", .ambiguousHeader, using: scores)
        reject("Filename,Title, Title \nScore.pdf,First,Last\n", .ambiguousHeader, using: scores)
        other.filename = "SCORE.PDF"
        reject(header + first, .ambiguousFilename("Score.pdf"), using: [sample, other])
        print("PASS: CSV duplicate, conflicting, unchanged, ambiguous and unmatched records")
    }

    private static func checkLegacyCSV(_ sample: Score) {
        var other = sample
        other.id = 2
        other.filename = "Other.pdf"
        let scores = [sample, other]
        let stray = "Filename,Title,Start Page,End Page\nScore.pdf,Part,2,3"
        var invalid = [stray, "Filename,Title,\nScore.pdf,Part,"]
        let overflow = String(Int.max) + "0"
        for (column, value) in [("Rating", "bad"), ("Rating", "6"), ("Difficulty", "-1"),
                                ("Difficulty", "4"), ("Duration", "bad"), ("Duration", overflow),
                                ("Tempo", "bad"), ("Tempo", "-1"), ("Tempo", overflow)] {
            invalid.append("Filename,Title,\(column)\nOther.pdf,Valid\nScore.pdf,Part,\(value)")
        }
        let accepted = invalid.filter { (try? MetadataCSV.plan(Data($0.utf8), to: scores)) != nil }
        precondition(accepted.isEmpty, "Accepted malformed legacy records \(accepted)")
        precondition(invalid.allSatisfy { MetadataCSV.apply($0, to: scores).isEmpty })
        let csv = " Rating ,FILENAME,Difficulty,Duration,Tempo,Tags\n5,Score.pdf,3,1:05,120"
        var expected = sample
        expected.rating = 5
        expected.difficulty = 3
        expected.durationSeconds = 65
        expected.tempo = 120
        precondition(MetadataCSV.apply(csv, to: scores) == [expected])
        expected.rating = 0
        expected.difficulty = 0
        expected.durationSeconds = nil
        expected.tempo = nil
        for duration in ["", "0", "0:00"] {
            let clear = "Filename,Rating,Difficulty,Duration,Tempo\nScore.pdf,,,\(duration),"
            precondition(MetadataCSV.apply(clear, to: scores) == [expected])
        }
        print("PASS: legacy CSV header, numeric validation, partial values and explicit clears")
    }

    private static func checkCSVFormats(_ sample: Score) {
        var changed = sample
        changed.title = "Café, 日本語; 𝄞\t\"B♭\"\r\nSecond"
        changed.tags = "Comma,\u{301}semicolon;\u{301}tab\tmark"
        let legacy = "Filename,Title,Composers,Genres,Tags,Labels,Reference,Rating,Difficulty,Duration,Tempo,Key\r\n"
            + "Score.pdf,\"Café, 日本語; 𝄞\t\"\"B♭\"\"\r\nSecond\",,,\"Comma,\u{301}semicolon;\u{301}tab\tmark\",,,2,,1:23,88,B♭ minor\r\n"
        let legacyPlan = try! MetadataCSV.plan(Data(legacy.utf8), to: [sample])
        precondition(legacyPlan.edits == [changed] && !legacyPlan.isForScore)
        for encoding in MetadataCSV.Encoding.allCases {
            for separator in MetadataCSV.Separator.allCases {
                let data = try! MetadataCSV.prepareExport([changed], activeID: nil, encoding: encoding, separator: separator).data
                let text: String
                switch encoding {
                case .utf8:
                    text = String(data: data, encoding: .utf8)!
                    precondition(!data.starts(with: [0xef, 0xbb, 0xbf]))
                case .utf16:
                    precondition(data.starts(with: [0xff, 0xfe]))
                    text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian)!
                }
                let delimiter = [MetadataCSV.Separator.comma: ",", .semicolon: ";", .tab: "\t"][separator]!
                precondition(text.hasPrefix(MetadataCSV.forScoreColumns.joined(separator: delimiter) + "\n"))
                let plan = try! MetadataCSV.plan(data, to: [sample])
                precondition(plan.edits == [changed] && plan.matchedCount == 1 && plan.unmatchedCount == 0)
            }
        }
        let csv = "\"Title\";FILENAME\r\n\"A;B\";Score.pdf\r\n\"A;B\";Score.pdf"
        for data in [Data([0xef, 0xbb, 0xbf]) + Data(csv.utf8),
                     Data([0xfe, 0xff]) + csv.data(using: .utf16BigEndian)!] {
            let plan = try! MetadataCSV.plan(data, to: [sample])
            precondition(plan.edits.map(\.title) == ["A;B"] && plan.duplicateCount == 1)
        }
        func reject(_ data: Data, _ expected: MetadataCSV.PlanError) {
            do {
                _ = try MetadataCSV.plan(data, to: [sample])
                preconditionFailure("Accepted invalid CSV format")
            } catch {
                precondition(error as? MetadataCSV.PlanError == expected)
            }
        }
        reject(Data([0xff, 0xfe, 0x41]), .invalidEncoding)
        reject(Data([0xfe, 0xff, 0x00]), .invalidEncoding)
        reject(Data([0xc3, 0x28]), .invalidEncoding)
        reject(csv.data(using: .utf16LittleEndian)!, .invalidEncoding)
        reject(Data("Filename,Title;Filename\nScore.pdf,\"A\"".utf8), .ambiguousHeader)
        reject(Data("Filename\tfilename\tTitle".utf8), .ambiguousHeader)
        reject(Data("Filename\nScore.pdf".utf8), .ambiguousHeader)
        reject(Data("Title;Tags\nX;Y".utf8), .missingFilename)
        reject(Data("Filename;Title\nScore.pdf;\"unfinished".utf8), .invalidCSV)
        reject(Data("Filename\tTitle\nScore.pdf\tX\nScore.pdf\tY".utf8),
               .conflict(filename: "Score.pdf", firstRecord: 2, secondRecord: 3))
        print("PASS: metadata CSV encodings, separators, header ambiguity and invalid data")
    }

    private static func checkForScoreCSV(_ sample: Score) {
        var item = sample
        item.id = 3
        item.filename = "Internal.pdf"
        item.title = "Part"
        item.bookmarkID = 8
        item.parentScoreID = sample.id
        item.parentFilename = sample.filename
        item.bookmarkStart = 1
        item.bookmarkEnd = 2
        item.pageCount = 2
        item.rating = 0
        item.durationSeconds = nil
        item.musicalKey = nil
        var page = item
        page.id = 4
        page.bookmarkID = 9
        page.bookmarkEnd = nil
        let scores = [item, sample, page]
        let header = "Filename,Title,Start Page (Bookmark),End Page (Bookmark),Composers,Genres,Tags,Labels,Reference,Rating,Difficulty,Minutes,Seconds,keysf,keymi"
        let parent = "Score.pdf,Score,,,,,,,,2,0,1,23,-5,1"
        let child = "Score.pdf,Part,2,3,,,,,,0,0,,,,"
        func format(_ input: [Score], _ id: Int64? = nil, separator: MetadataCSV.Separator = .comma) -> MetadataCSV.Export {
            try! MetadataCSV.prepareExport(input, activeID: id, encoding: .utf8, separator: separator)
        }
        func exported(_ input: [Score]) -> String {
            String(decoding: format(input).data, as: UTF8.self)
        }
        precondition(exported(scores) == header + "\n" + parent + "\n" + child + "\n")
        precondition(exported([item, page]) == header + "\n")
        precondition(format([item, page]).warning != nil && format(scores).warning == nil)
        var later = sample
        later.lastPage = 2
        let reviewed = format([sample, item])
        precondition(reviewed == format([later, item]))
        precondition(reviewed != format([sample, item], 2))
        precondition(reviewed != format([sample, item], separator: .semicolon))
        var other = item
        other.id = 4
        let replaced = format([sample, other])
        precondition(reviewed.data == replaced.data && reviewed != replaced)
        later.addedAt = sample.addedAt.addingTimeInterval(60)
        precondition(reviewed != format([later, item]))
        other = item
        other.title = "Later"
        precondition(reviewed != format([sample, other]))
        func preview(_ rows: [String]) -> MetadataCSV.Plan {
            try! MetadataCSV.plan(([header] + rows).joined(separator: "\n"), to: scores)
        }
        let original = preview([child, parent])
        precondition(original.isForScore && original.matchedCount == 2 && original.matchedParentIDs == [1])
        precondition(original.edits.isEmpty && original.warning == nil && original.additions.isEmpty)
        let orphan = preview([child])
        precondition(orphan.unmatchedItemCount == 1 && orphan.edits.isEmpty && orphan.additions.isEmpty)
        precondition(MetadataCSV.apply(header + "\n" + child, to: scores).isEmpty)
        let moved = child.replacingOccurrences(of: "2,3", with: "3,6")
        var expected = item
        expected.bookmarkStart = 2
        expected.bookmarkEnd = 5
        precondition(preview([parent, moved]).edits == [expected])
        let renamed = preview([parent, child.replacingOccurrences(of: "Part", with: "part")])
        precondition(renamed.omittedItemCount == 1 && renamed.removals.isEmpty && renamed.warning != nil)
        precondition(renamed.edits.isEmpty && renamed.additions.count == 1)
        let addition = renamed.additions[0]
        precondition(addition.id == nil && addition.bookmarkID == nil && addition.parentScoreID == sample.id)
        precondition(addition.title == "part" && addition.bookmarkStart == 1 && addition.bookmarkEnd == 2)
        func terminated(_ rows: [String], using input: [Score]) -> MetadataCSV.Plan {
            let data = Data((([header] + rows).joined(separator: "\n") + "\n").utf8)
            return try! MetadataCSV.plan(data, to: input)
        }
        let removal = terminated([parent], using: scores)
        precondition(removal.removals == [item] && removal.omittedItemCount == 0 && removal.warning == nil)
        precondition(removal.matchedParentIDs == [1] && removal.edits.isEmpty)
        let newTitle = child.replacingOccurrences(of: "Part", with: "New")
        let replacement = terminated([parent, newTitle], using: scores)
        precondition(replacement.removals == [item] && replacement.additions.map(\.title) == ["New"])
        let orphanRow = child.replacingOccurrences(of: "Score.pdf", with: "Missing.pdf")
        let unknownKey = parent.replacingOccurrences(of: "-5,1", with: "8,0")
        let invalid = parent.replacingOccurrences(of: ",2,0,1,23,", with: ",9,0,1,23,")
        let malformed = newTitle.replacingOccurrences(of: ",2,3,", with: ",2,,")
        let unknownParent = parent.replacingOccurrences(of: "Score.pdf", with: "Missing.pdf")
        for rows in [[parent, parent], [parent, orphanRow], [parent, unknownParent], [parent, malformed],
                     [parent, newTitle, newTitle], [parent, "Score.pdf,Partial"], [unknownKey], [invalid]] {
            let held = terminated(rows, using: scores)
            precondition(held.removals.isEmpty && held.warning != nil)
        }
        for empty in [",,", String(repeating: ",", count: 14), "\"\"", "\"\",\"\""] {
            let held = terminated([parent, empty], using: scores)
            precondition(held.incompleteCount == 1 && held.removals.isEmpty && held.omittedItemCount == 1)
            precondition(DelimitedText.csv.parse(empty + "\n").isEmpty)
        }
        precondition(terminated([parent, ""], using: scores).removals == [item])
        var sameTitle = item
        sameTitle.id = 6
        sameTitle.bookmarkID = 12
        let ambiguousOmission = terminated([parent], using: scores + [sameTitle])
        precondition(ambiguousOmission.removals.isEmpty && ambiguousOmission.omittedItemCount == 2)
        let duplicate = preview([parent, child, moved])
        precondition(duplicate.edits.isEmpty && duplicate.ambiguousItemCount > 0)
        let badRange = preview([parent, child.replacingOccurrences(of: "2,3", with: ",3")])
        precondition(badRange.incompleteCount == 1 && badRange.edits.isEmpty && badRange.removals.isEmpty)
        let changed = parent.replacingOccurrences(of: ",Score,", with: ",New,")
        let reverted = preview([changed, parent, child])
        precondition(reverted.duplicateCount == 1 && reverted.edits.isEmpty && reverted.matchedCount == 2)
        let last = preview([parent, changed, "Score.pdf,Short"])
        precondition(last.edits.map(\.title) == ["New"] && last.incompleteCount == 1)
        for (index, value) in [(9, "6"), (9, "A"), (10, "4"), (10, "-1"), (11, "35791395"), (13, "x"), (14, "m")] {
            var fields = parent.components(separatedBy: ",")
            fields[index] = value
            let invalid = preview([fields.joined(separator: ","), moved])
            precondition(invalid.incompleteCount == 1 && invalid.edits.isEmpty && invalid.removals.isEmpty)
        }
        let reversed = [header, parent, moved].map {
            $0.components(separatedBy: ",").reversed().joined(separator: ",")
        }.joined(separator: "\n")
        let reordered = try! MetadataCSV.plan(Data(reversed.utf8), to: scores)
        precondition(reordered.edits == [expected])
        let partial = "Filename,Title,Start Page (Bookmark)\nScore.pdf,Wrong,2"
        precondition((try? MetadataCSV.plan(partial, to: scores)) == nil)
        precondition(MetadataCSV.apply(partial, to: scores).isEmpty)
        var another = item
        another.id = 5
        another.bookmarkID = 10
        let ambiguous = try! MetadataCSV.plan(header + "\n" + parent + "\n" + moved, to: scores + [another])
        precondition(ambiguous.ambiguousItemCount > 0 && ambiguous.edits.isEmpty)
        for mode in 0...1 {
            for fifths in -7...7 {
                let row = parent.replacingOccurrences(of: "-5,1", with: "\(fifths),\(mode)")
                let score = preview([row]).edits.first ?? sample
                precondition(exported([score]) == header + "\n" + row + "\n")
            }
        }
        var unusual = sample
        unusual.musicalKey = "D# major"
        let special = exported([unusual])
        precondition(special.hasSuffix(",-10,0\n") && format([unusual]).warning != nil)
        let preserved = try! MetadataCSV.plan(special, to: [unusual])
        precondition(preserved.edits.isEmpty && preserved.unsupportedKeyCount == 1)
        let cleared = try! MetadataCSV.plan(special, to: [sample])
        precondition(cleared.edits.count == 1 && cleared.edits.first?.musicalKey == nil && cleared.warning != nil)
        print("PASS: forScore CSV layout, parent scope, Item identity, omissions, duplicate parents and key signatures")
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

    private static func checkScoreSorts(_ sample: Score) {
        precondition(ScoreSort.allCases == [.title, .newest, .reference, .rating, .difficulty, .key, .tempo, .duration])
        func row(_ id: Int64, _ title: String, _ reference: String?, _ rating: Int, _ difficulty: Int,
                 _ key: String?, _ tempo: Int?, _ seconds: Int?) -> Score {
            var score = sample
            score.id = id
            score.title = title
            score.addedAt = Date(timeIntervalSince1970: Double(id))
            score.reference = reference
            score.rating = rating
            score.difficulty = difficulty
            score.musicalKey = key
            score.tempo = tempo
            score.durationSeconds = seconds
            return score
        }
        // Input is in title order. Newest first would reverse each tied pair.
        let a = row(1, "A", nil, 0, 0, nil, nil, nil)
        let b = row(2, "B", "10", 3, 1, "D♯", 90, 120)
        let c = row(3, "C", "2", 2, 2, "Bm", 60, 180)
        let d = row(4, "D", "Demo", 3, 3, "D♭", 90, 30)
        let e = row(5, "E", "Demo", 4, 1, "C♯", 120, 30)
        let empty = ScoreSort.available(in: [a])
        precondition(ScoreSort.title.choices(in: empty) == [.title, .newest, .tempo])
        precondition(ScoreSort.reference.choices(in: empty) == [.title, .newest, .reference, .tempo])
        precondition(ScoreSort.available(in: [a, b]) == Set(ScoreSort.allCases))
        precondition(ScoreSort.rating.sections(for: [a], score: { $0 }).isEmpty)
        precondition(ScoreSort.rating.sections(for: [b], score: { $0 }).map(\.letter) == ["★★★"])
        func check(_ sort: ScoreSort, _ expected: [Score], _ labels: [String]) {
            let list = ScoreListDerived.make(scores: [a, b, c, d, e], sort: sort, recentOnly: false,
                                             query: "", filter: ScoreFilter(), groupsByLetter: true, ignoreArticles: false)
            precondition(list.visible == expected, sort.title)
            precondition(list.sections.map(\.letter) == labels, sort.title)
            if !labels.isEmpty { precondition(list.sections.flatMap(\.rows) == expected, sort.title) }
        }
        check(.title, [a, b, c, d, e], ["A", "B", "C", "D", "E"])
        check(.newest, [e, d, c, b, a], [])
        precondition(ScoreSort.rating.sectionHeading(for: nil) == "×")
        precondition(ScoreSort.tempo.sectionHeading(for: nil) == nil)
        check(.reference, [c, b, d, e, a], ["#", "D", "×"])
        check(.rating, [e, b, d, c, a], ["★★★★", "★★★", "★★", "×"])
        check(.difficulty, [d, c, b, e, a], ["●●●", "●●", "●", "×"])
        check(.key, [e, d, b, c, a], ["C♯", "D♭", "D♯", "B m", "×"])
        check(.tempo, [c, b, d, e, a], [])
        check(.duration, [d, e, b, c, a], [])

        // Individual occurrences must survive projection, including repeats and placeholders.
        let occurrences: [Score?] = [d, a, nil, b, c, d, nil]
        let order = ScoreSort.tempo.ordered(Array(occurrences.indices), score: { occurrences[$0] })
        precondition(order == [4, 0, 3, 5, 1, 2, 6])
    }

    private static func checkFilteredSections(_ sample: Score) {
        var a = sample, b = sample, excluded = sample
        a.title = "The Air"
        b.title = "Ballad"
        b.id = 2
        excluded.title = "Another"
        excluded.tags = "Skip"
        excluded.id = 3
        let filter = ScoreFilter(rules: SetlistContentFilter(clauses: [
            FilterClause(category: .tags, values: ["Skip"], rule: .not)
        ]))
        for smart in [false, true] {
            let scores = SortKey.ordered([a, excluded, b, a], ignoreArticles: smart)
            // Empty search can bypass filtering only when there are no active clauses.
            for query in ["", "  \n"] {
                let all = ScoreListDerived.make(scores: scores, sort: .title, recentOnly: false, query: query,
                                                filter: ScoreFilter(), groupsByLetter: false, ignoreArticles: smart)
                precondition(all.visible == scores && all.sections.isEmpty)
                let subset = ScoreListDerived.make(scores: scores, sort: .title, recentOnly: false, query: query,
                                                   filter: filter, groupsByLetter: false, ignoreArticles: smart)
                precondition(subset.visible == scores.filter { $0.id != excluded.id })
            }
            let textOnly = ScoreListDerived.make(scores: scores, sort: .title, recentOnly: false, query: "Air",
                                                 filter: ScoreFilter(), groupsByLetter: false, ignoreArticles: smart)
            precondition(textOnly.visible == [a, a])
            let rows = ScoreListDerived.make(scores: scores, sort: .title, recentOnly: false, query: "  a ",
                                             filter: filter, groupsByLetter: true, ignoreArticles: smart)
            precondition(rows.sections.map(\.letter) == (smart ? ["A", "B"] : ["B", "T"]))
            precondition(rows.visible == (smart ? [a, a, b] : [b, a, a]))
            precondition(rows.sections.flatMap(\.rows) == rows.visible)
        }
        print("PASS: score list and picker section order, filtering and repeated titles")
    }

    @MainActor private static func checkSearchRows(_ sample: Score) {
        var parent = sample, excluded = sample, item = sample
        parent.tags = "Listed"
        excluded.tags = "Skip"
        excluded.id = 2
        item.id = 3
        item.parentScoreID = parent.id
        item.bookmarkID = 11
        item.bookmarkStart = 0
        item.bookmarkEnd = 1
        item.tags = "Hidden"
        var page = item
        page.id = 4
        page.bookmarkID = 12
        page.bookmarkEnd = nil
        page.tags = "Skip"
        let filter = ScoreFilter(rules: SetlistContentFilter(clauses: [
            FilterClause(category: .tags, values: ["Skip"], rule: .not)
        ]))
        let listed = [parent, excluded]
        let expanded = [page, parent, excluded, item]
        var visits = 0
        func includes(_ score: Score) -> Bool {
            visits += 1
            return filter.matches(score.isBookmark && !score.isItemBookmark ? parent : score)
        }
        let shared = SearchRows(listed: listed, expanded: nil, includeCategories: true, isFiltering: true, includes: includes)
        precondition(visits == listed.count && shared.scores == [parent] && shared.categories == shared.scores)
        let mixed = SearchRows(listed: listed, expanded: expanded, includeCategories: true, isFiltering: true, includes: includes)
        precondition(mixed.scores == [page, parent, item] && mixed.categories == [parent])
        visits = 0
        func unusedCategories() -> [Score] { preconditionFailure("Blank query requested category rows") }
        let blank = SearchRows(listed: unusedCategories(), expanded: expanded, includeCategories: false,
                               isFiltering: true, includes: includes)
        precondition(visits == expanded.count && blank.scores == mixed.scores && blank.categories == nil)
        let unfiltered = SearchRows(listed: listed, expanded: expanded, includeCategories: true, isFiltering: false, includes: includes)
        precondition(visits == expanded.count && unfiltered.scores == expanded && unfiltered.categories == listed)
    }

    @MainActor private static func checkCategoryRows(_ sample: Score) {
        checkSearchRows(sample)
        var first = sample, second = sample, empty = sample
        first.composer = "Bach 10, Bach 2, , Bach 2"
        first.genres = "Solo"
        first.tags = "Study, Stage"
        first.labels = "Red"
        second.id = 2
        second.composer = "Bach 10"
        second.tags = "Study"
        empty.id = 3
        let scores = [first, second, empty]
        var articles = sample
        articles.composer = "The Aria, A Zither, Bass, Aria"
        let cache = SearchCategoryNames()
        for smart in [true, false, true] {
            cache.prepare(for: [articles], ignoreArticles: smart)
            let expected = smart ? ["Aria", "The Aria", "Bass", "A Zither"] : ["A Zither", "Aria", "Bass", "The Aria"]
            precondition(cache.names(for: .composers) == expected)
            let raw = FilterCategory.composers.rows(in: [articles], empty: .first, query: "the a", ignoreArticles: smart)
            precondition(raw.map(\.name) == ["The Aria"])
            let clause = FilterClause(category: .composers, values: Set(expected), rule: .contains)
            precondition(clause.summary(ignoreArticles: smart) == expected.joined(separator: ", "))
        }
        let composers = FilterCategory.composers
        let groups = composers.rows(in: scores, empty: .alphabetical)
        precondition(groups.map(\.name) == ["Bach 2", "Bach 10", "No Composers"])
        precondition(groups.map(\.count) == [2, 2, 1])
        precondition(composers.rows(in: scores, empty: .first).first?.name == "No Composers")
        precondition(composers.rows(in: scores, empty: .hidden).map(\.name) == ["Bach 2", "Bach 10"])
        precondition(composers.rows(in: scores, empty: .alphabetical, query: "cH 1").map(\.name) == ["Bach 10"])
        precondition(FilterCategory.genres.values(of: first) == ["Solo"])
        precondition(FilterCategory.labels.values(of: first) == ["Red"])

        let membership: [Int64: [String]] = [1: ["Encore", "Night"], 2: ["Encore"]]
        let lists = FilterCategory.setlists.rows(in: scores, empty: .first, setlistTitlesByScore: membership)
        precondition(lists.map(\.name) == ["No Setlists", "Encore", "Night"] && lists.map(\.count) == [1, 2, 1])
        let rules = SetlistContentFilter(clauses: [
            FilterClause(category: .tags, values: ["Study", "No Tags"], rule: .contains),
            FilterClause(category: .setlists, values: ["Night"], rule: .not)
        ])
        var snapshots = 0
        func snapshot() -> [Int64: [String]] {
            snapshots += 1
            return membership
        }
        let tagOnly = SetlistContentFilter(clauses: [rules.clauses[0]])
        let tags = ScoreFilter(rules: tagOnly, setlistTitlesByScore: snapshot())
        precondition(scores.allSatisfy(tags.matches) && snapshots == 0)
        var reserved = first
        reserved.tags = "No Tags"
        precondition(!tags.matches(reserved))
        let filter = ScoreFilter(rules: rules, setlistTitlesByScore: snapshot())
        precondition([first, second, second, empty].filter(filter.matches) == [second, second, empty])
        precondition(snapshots == 1)
        // An empty score can match "No Tags". A placeholder has no score to match.
        let items: [Score?] = [nil, first, second, nil, second, empty]
        precondition(filter.isActive && items.filter(filter.matches) == [second, second, empty])
        let reset = ScoreFilter(setlistTitlesByScore: snapshot())
        precondition(!reset.isActive && items.filter(reset.matches) == items && snapshots == 1)
        let picked = composers.rows(in: scores.lazy.filter(filter.matches), empty: .hidden)
        precondition(picked.map(\.name) == ["Bach 10"] && picked.first?.count == 1)
        print("PASS: Scores, picker and filter category counts, search, empty groups, membership and ordering")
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
        var bookmark = PageBookmark(scoreID: 1, title: "Item", startPage: 0, endPage: 2, createdAt: Date())
        let range = ScoreRowDetails(bookmark: bookmark, entry: score, visible: .items)
        precondition(range.subtitle == "Demo · Pages 1-3" && range.minimumHeight == 72.5)
        precondition(range.badges.map(\.field) == [.rating, .difficulty])
        precondition(range.badges.map(\.value) == ["2", "3"])
        bookmark.endPage = 0
        let kept = ScoreRowDetails(bookmark: bookmark, entry: score, visible: .items)
        precondition(kept.subtitle == "Demo · Page 1" && kept.badges.count == 2)
        let hidden = ScoreRowDetails(bookmark: bookmark, entry: score, visible: [])
        precondition(hidden.subtitle == kept.subtitle && hidden.badges.isEmpty && hidden.minimumHeight == 56)
        let missing = ScoreRowDetails(bookmark: bookmark, entry: nil, visible: .items)
        precondition(missing.subtitle == "Page 1" && missing.badges.isEmpty)
        bookmark.endPage = nil
        let page = ScoreRowDetails(bookmark: bookmark, entry: score, visible: .items)
        precondition(page.subtitle == "Page 1" && page.badges.isEmpty && page.minimumHeight == 56)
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
        precondition(RowMetadata.items.rawValue == 31 && RowMetadata.setlists.rawValue == 19)
        precondition(RowMetadata.itemFields == full.badges.map(\.field))
        precondition(RowMetadata.setlistFields == summary.badges.map(\.field))
        for bits in 0..<32 {
            let visible = RowMetadata(rawValue: bits)
            var toggled = RowMetadata.items
            for (index, field) in RowMetadata.itemFields.enumerated() where bits & (1 << index) == 0 {
                toggled.toggle(field)
            }
            precondition(toggled == visible)
            let item = ScoreRowDetails(score, visible: visible)
            precondition(item.badges.map(\.field) == RowMetadata.itemFields.filter(visible.shows))
            precondition(item.subtitle == full.subtitle && item.minimumHeight == (bits == 0 ? 56 : 72.5))
            precondition(item.searchHeight == (bits == 0 ? 68 : 72.5))
            let list = ScoreRowDetails(setlistCount: 3, scores: [score, score], visible: visible)
            precondition(list.badges.map(\.field) == RowMetadata.setlistFields.filter(visible.shows))
            precondition(list.subtitle == "3 Items" && list.minimumHeight == (bits & 19 == 0 ? 56 : 74.5))
        }
        print("PASS: independent item and setlist badge masks, toggle order, row and search heights")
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
        precondition(ScoreRowDetails(score, visible: []).searchHeight == 52)
        let tempoOnly = ScoreRowDetails(score)
        precondition(tempoOnly.searchHeight == 68 && ScoreRowDetails(nil).searchHeight == 52)
        precondition(tempoOnly.minimumHeight == 56 && tempoOnly.subtitle.isEmpty)
        precondition(tempoOnly.badges.map(\.field) == [.tempo] && tempoOnly.badges.first?.value == "120")
        score.composer = "QA Composer"
        precondition(ScoreRowDetails(score).minimumHeight == 72.5)
        score.tempo = nil
        let composerOnly = ScoreRowDetails(score)
        precondition(composerOnly.searchHeight == 68)
        precondition(composerOnly.minimumHeight == 56 && composerOnly.subtitle == "QA Composer")
        precondition(composerOnly.badges.isEmpty)
        print("PASS: compact and detailed score and setlist rows, metadata order, key, duration and empty values")
    }

    private static func checkPageCoordinates(_ parent: Score) {
        precondition(parent.physicalPage(forRelativePage: 0) == 0)
        precondition(parent.physicalPage(forRelativePage: parent.pageCount) == nil)
        var entry = parent
        entry.id = 2
        entry.parentScoreID = parent.id
        entry.bookmarkID = 1
        entry.bookmarkStart = 3
        entry.bookmarkEnd = 4
        entry.pageCount = 2
        precondition(entry.physicalPage(forRelativePage: -1) == nil)
        precondition(entry.physicalPage(forRelativePage: 0) == 3)
        precondition(entry.physicalPage(forRelativePage: 1) == 4)
        precondition(entry.physicalPage(forRelativePage: 2) == nil)
        entry.bookmarkEnd = nil
        precondition(entry.physicalPage(forRelativePage: 0) == nil)
        entry.pageCount = 1
        precondition(entry.physicalPage(forRelativePage: 0) == 3)
        entry.bookmarkStart = Int.max
        precondition(entry.physicalPage(forRelativePage: 0) == nil)
        entry.bookmarkStart = nil
        precondition(entry.physicalPage(forRelativePage: 0) == nil)
        entry.bookmarkStart = 0
        entry.parentScoreID = nil
        precondition(entry.physicalPage(forRelativePage: 0) == nil)
        print("PASS: physical pages for scores, items, page bookmarks and inconsistent ranges")
    }
}
