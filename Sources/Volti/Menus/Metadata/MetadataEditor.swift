import Foundation
import Observation

/// Display strings and glyphs can change independently of stored field IDs.
struct MetadataDescriptor: Equatable, Sendable {
    static let ringsSymbol = "circle.grid.2x1"

    let defaultTitle: String
    var title: String
    var symbol: String

    init(_ title: String, _ symbol: String) {
        self.defaultTitle = title
        self.title = title
        self.symbol = symbol
    }
}

enum MetadataField: String, CaseIterable, Identifiable, Codable {
    case title, composers, genres, tags, labels, reference, rating, difficulty, duration, tempo, key

    var id: String { rawValue }

    enum Property {
        case text(WritableKeyPath<MetadataValues, String>)
        case scale(WritableKeyPath<MetadataValues, Int>)

        func differs(_ lhs: MetadataValues, _ rhs: MetadataValues) -> Bool {
            switch self {
            case .text(let key): lhs[keyPath: key] != rhs[keyPath: key]
            case .scale(let key): lhs[keyPath: key] != rhs[keyPath: key]
            }
        }
    }

    var property: Property {
        switch self {
        case .title: .text(\.title)
        case .composers: .text(\.composers)
        case .genres: .text(\.genres)
        case .tags: .text(\.tags)
        case .labels: .text(\.labels)
        case .reference: .text(\.reference)
        case .rating: .scale(\.rating)
        case .difficulty: .scale(\.difficulty)
        case .duration: .text(\.duration)
        case .tempo: .text(\.tempo)
        case .key: .text(\.key)
        }
    }

    /// The category picker and batch Add apply to the same list-valued fields.
    var category: FilterCategory? { FilterCategory(rawValue: rawValue) }
    static let batchLists = Set(allCases.filter { $0.category != nil })

    func adjacent(backwards: Bool, in visible: [Self] = Self.allCases) -> Self? {
        let fields = visible.filter {
            if case .text = $0.property { return $0 != .key }
            return false
        }
        guard let index = fields.firstIndex(of: self) else { return nil }
        return fields[(index + (backwards ? fields.count - 1 : 1)) % fields.count]
    }

    var defaultDescriptor: MetadataDescriptor {
        switch self {
        case .title: .init("Title", "a.circle")
        case .composers: .init("Composers", "signature")
        case .genres: .init("Genres", "theatermasks")
        case .tags: .init("Tags", MetadataDescriptor.ringsSymbol)
        case .labels: .init("Labels", "tag")
        case .reference: .init("Reference", "person.text.rectangle")
        case .rating: .init("Rating", "star")
        case .difficulty: .init("Difficulty", "circle")
        case .duration: .init("Duration", "timer")
        case .tempo: .init("Tempo", "metronome")
        case .key: .init("Key", "tuningfork")
        }
    }

    var descriptor: MetadataDescriptor { MetadataProperties.shared.descriptor(for: self) }
    var label: String { descriptor.title }
    var symbol: String { descriptor.symbol }
}

/// A batch shows common scalar values and starts with empty lists for new additions.
struct MetadataValues: Codable, Equatable {
    var title = ""
    var composers = ""
    var genres = ""
    var tags = ""
    var labels = ""
    var reference = ""
    var rating = 0
    var difficulty = 0
    var duration = ""
    var tempo = ""
    var key = ""

    init() {}

    init(_ score: Score) {
        title = score.title
        composers = score.composer ?? ""
        genres = score.genres ?? ""
        tags = score.tags ?? ""
        labels = score.labels ?? ""
        reference = score.reference ?? ""
        rating = score.rating
        difficulty = score.difficulty
        duration = score.durationSeconds.map(Self.formatDuration) ?? ""
        tempo = score.tempo.map(String.init) ?? ""
        key = score.displayKey
    }

    static func common(_ scores: [Score]) -> MetadataValues {
        guard let first = scores.first else { return MetadataValues() }
        var merged = MetadataValues(first)
        guard scores.count > 1 else { return merged }
        let fields = MetadataField.allCases.filter { !MetadataField.batchLists.contains($0) }
        for field in MetadataField.batchLists {
            if case .text(let key) = field.property { merged[keyPath: key] = "" }
        }
        for score in scores.dropFirst() {
            // Merging only clears fields, so an empty draft cannot change again.
            if merged == MetadataValues() { break }
            let other = MetadataValues(score)
            for field in fields where field.property.differs(merged, other) {
                switch field.property {
                case .text(let key): merged[keyPath: key] = ""
                case .scale(let key): merged[keyPath: key] = 0
                }
            }
        }
        return merged
    }

    func apply(_ fields: Set<MetadataField>, adding: Set<MetadataField>, to score: inout Score) {
        var batch = [score]
        apply(fields, adding: adding, to: &batch)
        score = batch[0]
    }

    /// Prepare each applied field once. Only Add depends on the individual score.
    func apply(_ fields: Set<MetadataField>, adding: Set<MetadataField>, to scores: inout [Score]) {
        func optional(_ text: String) -> String? { text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        func replace<T>(_ key: WritableKeyPath<Score, T>, with value: T) {
            for index in scores.indices { scores[index][keyPath: key] = value }
        }
        for field in fields {
            func list(_ text: String, _ key: WritableKeyPath<Score, String?>) {
                guard adding.contains(field) else { return replace(key, with: optional(text)) }
                let additions = Score.values(in: text)
                guard !additions.isEmpty else { return }
                for index in scores.indices {
                    let original = scores[index][keyPath: key]
                    scores[index][keyPath: key] = MetadataLists.adding(
                        additions, to: Score.values(in: original), preserving: original)
                }
            }
            switch field {
            case .title: if let value = optional(title) { replace(\.title, with: value) }
            case .composers: list(composers, \.composer)
            case .genres: list(genres, \.genres)
            case .tags: list(tags, \.tags)
            case .labels: list(labels, \.labels)
            case .reference: replace(\.reference, with: optional(reference))
            case .rating: replace(\.rating, with: rating)
            case .difficulty: replace(\.difficulty, with: difficulty)
            case .duration: replace(\.durationSeconds, with: Self.parseDuration(duration))
            case .tempo: replace(\.tempo, with: Int(tempo.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil })
            case .key: replace(\.musicalKey, with: optional(key))
            }
        }
    }
}

/// Item fields use one-based physical PDF pages. Keep incomplete input local until Save.
struct ItemPageField {
    private let original: String
    var text: String {
        didSet { applied = text != original }
    }
    var applied = false

    init(_ index: Int) {
        original = String(index + 1)
        text = original
    }

    var hasChanges: Bool { applied && text != original }

    var index: Int? {
        let value = applied ? text : original
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(value), number > 0 else { return nil }
        return number - 1
    }
}

struct ItemPageDraft {
    var start: ItemPageField
    var end: ItemPageField

    init?(_ score: Score) {
        guard score.isItemBookmark, let first = score.bookmarkStart, let last = score.bookmarkEnd,
              first >= 0, first <= last, last < Int.max else { return nil }
        start = ItemPageField(first)
        end = ItemPageField(last)
    }

    struct Resolution {
        enum Update: Equatable {
            case unchanged
            case item(ClosedRange<Int>)
            case page(Int)
        }

        let update: Update
        let invalidStart: Bool
        let invalidEnd: Bool

        var previewRange: ClosedRange<Int>? {
            if case .item(let range) = update { return range }
            return nil
        }
    }

    func resolve(in pageCount: Int) -> Resolution {
        let first = start.index
        let last = end.index
        // A reversed range marks Start. A blank End leaves the saved range intact.
        let invalidEnd = (last ?? -1) >= pageCount
        guard let first, first < pageCount, first <= (last ?? first) else {
            return Resolution(update: .unchanged, invalidStart: true, invalidEnd: invalidEnd)
        }
        let update: Resolution.Update
        if let last, !invalidEnd {
            update = .item(first...last)
        } else if end.applied, end.text == "0" {
            update = .page(first)
        } else {
            update = .unchanged
        }
        return Resolution(update: update, invalidStart: false, invalidEnd: invalidEnd)
    }
}

@MainActor
@Observable
final class MetadataEditor {
    private(set) var scores: [Score]
    private let original: MetadataValues
    private(set) var focusedField: MetadataField?
    private var beforeEditing = ""
    var values: MetadataValues {
        didSet { markChangedFields(from: oldValue) }
    }
    // In a batch the checkmark switches a list from Add to Replace. Only an
    // explicit Replace can clear that list. Typing never changes its mode.
    private var replacing: Set<MetadataField> = []
    private var batchLists: Set<MetadataField> { scores.count > 1 ? MetadataField.batchLists : [] }
    var applied: Set<MetadataField> { replacing.union(batchLists) }
    var adding: Set<MetadataField> { batchLists.subtracting(replacing) }
    var itemPages: ItemPageDraft?
    /// Steps through pages of one score, or through the selected scores in a batch.
    var previewIndex: Int
    let previewBytes: Int64

    // Batch order and IDs stay fixed. Build only when previewing an Item,
    // keeping the first occurrence and validating the current parent below.
    @ObservationIgnored private lazy var firstIndexByID: [Int64: Int] = {
        var indices: [Int64: Int] = [:]
        for (index, score) in scores.enumerated() {
            if let id = score.id, indices[id] == nil { indices[id] = index }
        }
        return indices
    }()

    var previewScore: Score? {
        let index = isSingle ? 0 : previewIndex
        guard scores.indices.contains(index) else { return nil }
        let entry = scores[index]
        // In a mixed batch the selected parent and its Item share a cover.
        // Keep an Item's own range when the parent is outside this selection.
        guard !isSingle, entry.isItemBookmark, let id = entry.parentScoreID,
              let parentIndex = firstIndexByID[id] else { return entry }
        return (try? document(for: entry, parent: scores[parentIndex])) ?? entry
    }
    var marginZoom: Double
    var libraries: LibraryMembershipDraft
    var setlistMembership: [Int64: Bool] = [:]
    var audioTracks: [ScoreTrack]
    private let originalMIDI: ScoreMIDI
    var midi: ScoreMIDI
    var batchMIDI: MIDIBatchDraft
    var midiAddRequest = 0

    init(scores: [Score], library: LibraryModel, libraryScores: [Int64: Set<Int64>] = [:]) {
        self.scores = scores
        original = MetadataValues.common(scores)
        values = original
        let first = scores.first
        itemPages = scores.count == 1 ? ItemPageDraft(scores[0]) : nil
        previewIndex = scores.count == 1 ? scores[0].numbering.previewPage : 0
        previewBytes = scores.reduce(Int64(0)) { total, score in
            total + min(Int64.max - total, max(0, score.fileSize))
        }
        marginZoom = MarginZoom.clamped(first?.marginZoom ?? 1)
        audioTracks = first?.audioTracks ?? []
        originalMIDI = scores.count == 1 ? scores[0].midi : ScoreMIDI()
        midi = originalMIDI
        batchMIDI = MIDIBatchDraft(scores.count > 1 ? scores.map(\.midiDraft) : [])
        let ids = Set(scores.compactMap(\.id))
        // A bookmark inherits its parent's libraries. A mixed selection must
        // not change just the physical subset while editing shared fields.
        let editableIDs: Set<Int64> = scores.contains(where: \.isBookmark) ? [] : ids
        libraries = LibraryMembershipDraft(itemIDs: editableIDs, members: libraryScores)
        for setlist in library.setlists where !setlist.isFolder {
            guard let setlistID = setlist.id else { continue }
            let items = library.unsortedItems(in: setlistID)
            if ids.count == 1, let id = ids.first {
                setlistMembership[setlistID] = items.contains { $0.scoreID == id }
            } else {
                setlistMembership[setlistID] = !ids.isEmpty && ids.isSubset(of: Set(items.compactMap(\.scoreID)))
            }
        }
        originalMembership = setlistMembership
    }

    @ObservationIgnored private var originalMembership: [Int64: Bool] = [:]

    var isSingle: Bool { scores.count == 1 }
    var visibleFields: [MetadataField] {
        isSingle ? MetadataField.allCases : MetadataField.allCases.filter { $0 != .title }
    }

    func stepPreview(forward: Bool, count: Int) {
        let next = previewIndex + (forward ? 1 : -1)
        guard next >= 0 && next < count else { return }
        previewIndex = next
    }

    func setAudioTracks(_ selection: [ScoreTrack]) {
        guard isSingle else { return }
        var seen = Set<ScoreTrack>()
        audioTracks = selection.filter { seen.insert($0).inserted }
    }

    /// File operations commit independently of the metadata draft. Keep the
    /// optimistic save baseline in sync without applying staged link changes.
    func audioFilesChanged(_ renamed: [ScoreTrack: ScoreTrack], _ removed: Set<ScoreTrack>) {
        guard isSingle else { return }
        let saved = scores[0].audioTracks
        let updated = saved.remappingTracks(renamed, removing: removed)
        if saved != updated { scores[0].audioTracks = updated }
        audioTracks = audioTracks.remappingTracks(renamed, removing: removed)
    }

    /// Unlike the other fields, the offset takes effect as soon as the user chooses Set.
    func setPageNumber(_ text: String, store: ScoreStore) async throws {
        guard isSingle, let score = scores.first, !score.isBookmark, score.id != nil else { return }
        let numbering = PageNumbering(first: Int(text), count: score.pageCount)
        if numbering.first != score.numbering.first {
            try await store.setFirstPageNumber(numbering.first, for: score)
            scores[0].firstPageNumber = numbering.first
        }
        previewIndex = numbering.previewPage
    }

    func toggle(_ field: MetadataField) {
        if !replacing.insert(field).inserted { replacing.remove(field) }
    }

    private func markChangedFields(from old: MetadataValues) {
        for field in MetadataField.allCases where !batchLists.contains(field) && field.property.differs(old, values) {
            // A mixed text field displays an empty placeholder. Typing only
            // whitespace must not implicitly select Replace and clear every score.
            let restoredBlank: Bool
            if !isSingle, case .text(let key) = field.property, original[keyPath: key].isEmpty {
                restoredBlank = values[keyPath: key].allSatisfy(\.isWhitespace)
            } else {
                restoredBlank = false
            }
            if !restoredBlank && field.property.differs(original, values) {
                replacing.insert(field)
            } else {
                replacing.remove(field)
            }
        }
    }

    /// Use the previous keystroke even if SwiftUI has not redrawn this row yet.
    @discardableResult
    func edit(_ input: String, in field: MetadataField) -> String {
        guard case .text(let key) = field.property else { return input }
        let previous = values[keyPath: key]
        let formatted = field.editing(input, previous: previous)
        if formatted != previous { values[keyPath: key] = formatted }
        return formatted
    }

    /// A disappearing row can finish editing after Tab has moved to another field.
    func endEditing(_ field: MetadataField) {
        if focusedField == field { focus(nil) }
    }

    func focus(_ field: MetadataField?) {
        guard field != focusedField else { return }
        if let old = focusedField {
            let enabled = applied.contains(old)
            values = committedValues()
            if !enabled { replacing.remove(old) }
        }
        focusedField = field
        if let field, case .text(let key) = field.property {
            beforeEditing = values[keyPath: key]
        }
    }

    /// Save can run before the active text field loses focus.
    private func committedValues() -> MetadataValues {
        guard let field = focusedField, case .text(let key) = field.property else { return values }
        var copy = values
        let text = values[keyPath: key]
        if text != beforeEditing {
            copy[keyPath: key] = field.committed(text, restoring: beforeEditing)
        }
        return copy
    }

    func updatedScores() -> [Score] {
        let committed = committedValues()
        var fields = applied
        if let field = focusedField, !batchLists.contains(field),
           field.property.differs(values, committed), !field.property.differs(original, committed) {
            // Restoring a mixed, empty field must not clear all the selected scores.
            fields.remove(field)
        }
        var updated = scores
        committed.apply(fields, adding: adding, to: &updated)
        if isSingle {
            let score = scores[0]
            if !score.isBookmark { updated[0].marginZoom = MarginZoom.clamped(marginZoom) }
            if audioTracks != score.audioTracks { updated[0].audioTracks = audioTracks }
            if midi != originalMIDI { updated[0].midi = midi }
        } else if batchMIDI.hasChanges {
            for index in updated.indices {
                let value = scores[index].midi
                let next = batchMIDI.applying(to: value)
                if next != value { updated[index].midi = next }
            }
        }
        return updated
    }

    func document(for score: Score, parent: Score?) throws -> Score {
        guard score.isBookmark else { return score }
        guard let parent, !parent.isBookmark, let id = parent.id, id == score.parentScoreID,
              parent.sha256 == score.sha256, parent.addedAt == score.parentAddedAt,
              parent.filename == score.parentFilename, parent.legacyPDFLength == score.legacyPDFLength
        else { throw CocoaError(.fileReadUnknown) }
        return parent
    }

    /// Only write the editable endpoints. Storage rechecks the original range and
    /// parent identity, and updates derived page counts and reader positions.
    func scoresForSaving(parent: Score?) throws -> [Score] {
        var updated = updatedScores()
        guard isSingle, scores[0].isItemBookmark else { return updated }
        let document = try document(for: scores[0], parent: parent)
        guard let itemPages else { return updated }
        switch itemPages.resolve(in: document.pageCount).update {
        case .unchanged:
            break
        case .item(let range):
            updated[0].bookmarkStart = range.lowerBound
            updated[0].bookmarkEnd = range.upperBound
        case .page(let first):
            updated[0].bookmarkStart = first
            updated[0].bookmarkEnd = nil
        }
        return updated
    }

    var hasUnsavedChanges: Bool {
        itemPages?.start.hasChanges == true || itemPages?.end.hasChanges == true ||
        libraries.hasChanges || setlistMembership != originalMembership || updatedScores() != scores
    }

    var membershipChanges: [Int64: Bool] {
        setlistMembership.filter { originalMembership[$0.key] != $0.value }
    }
}

enum MetadataOpenTarget {
    case preview, newTab

    /// A preview tap opens the displayed page. New Tab starts at the entry's
    /// beginning even if the user has paged through the preview.
    func startPage(for score: Score, previewIndex: Int) -> Int {
        guard self == .preview, score.pageCount > 1 else {
            return score.readerStartPage
        }
        return min(max(0, previewIndex), score.pageCount - 1)
    }
}

enum MetadataSaveAction: Equatable {
    case checkmark
    case open(MetadataOpenTarget)
}

/// Take an immutable baseline when opening Metadata. A later library refresh
/// must not silently replace the memberships we're comparing against on save.
struct LibraryMembershipDraft {
    typealias Memberships = [Int64: Set<Int64>]
    // Includes virtual children whose independent assignments a parent
    // removal would also clear. Retain the original copy-on-write snapshot.
    let openingMembers: Memberships
    private let original: Memberships
    private var desired: Memberships
    private var deselectedByName = Set<Int64>()

    init(itemIDs: Set<Int64>, members: Memberships) {
        openingMembers = members
        var memberships = Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, Set<Int64>()) })
        for (libraryID, items) in members {
            for itemID in items.intersection(itemIDs) {
                memberships[itemID]?.insert(libraryID)
            }
        }
        original = memberships
        desired = memberships
    }

    var canEdit: Bool { !original.isEmpty }
    var hasChanges: Bool { original != desired }

    var changes: (original: Memberships, desired: Memberships)? {
        guard hasChanges else { return nil }
        let changed = desired.filter { original[$0.key] != $0.value }
        return (original.filter { changed[$0.key] != nil }, changed)
    }

    enum Selection { case none, mixed, all }

    func selection(for id: Int64?) -> Selection {
        guard let first = desired.values.first else { return .none }
        guard let id else { return desired.values.allSatisfy(\.isEmpty) ? .all : .none }
        let selected = first.contains(id)
        if desired.values.contains(where: { $0.contains(id) != selected }) { return .mixed }
        return selected ? .all : .none
    }

    /// Only a named deselection committed by the checkmark can detach occurrences.
    func allowsDetachment(on action: MetadataSaveAction) -> Bool {
        guard action == .checkmark, original.count == 1,
              let (item, before) = original.first, let after = desired[item] else { return false }
        let removed = before.subtracting(after)
        return !removed.isEmpty && removed.isSubset(of: deselectedByName)
    }

    mutating func toggle(_ id: Int64?) {
        let remove = selection(for: id) == .all
        if let id {
            if remove { deselectedByName.insert(id) }
            else { deselectedByName.remove(id) }
        } else {
            deselectedByName.removeAll()
        }
        for itemID in original.keys {
            if let id {
                if remove { desired[itemID]?.remove(id) }
                else { desired[itemID]?.insert(id) }
            } else {
                desired[itemID] = []
            }
        }
    }
}
