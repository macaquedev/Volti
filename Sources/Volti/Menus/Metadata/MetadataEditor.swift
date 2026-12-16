import Foundation
import Observation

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

    func adjacent(backwards: Bool) -> Self? {
        let fields = Self.allCases.filter {
            if case .text = $0.property { return $0 != .key }
            return false
        }
        guard let index = fields.firstIndex(of: self) else { return nil }
        return fields[(index + (backwards ? fields.count - 1 : 1)) % fields.count]
    }

    var label: String {
        switch self {
        case .title: "Title"
        case .composers: "Composers"
        case .genres: "Genres"
        case .tags: "Tags"
        case .labels: "Labels"
        case .reference: "Reference"
        case .rating: "Rating"
        case .difficulty: "Difficulty"
        case .duration: "Duration"
        case .tempo: "Tempo"
        case .key: "Key"
        }
    }

    var symbol: String {
        switch self {
        case .title: "a.circle"
        case .composers: "signature"
        case .genres: "theatermasks"
        case .tags: "circle.grid.2x1"
        case .labels: "tag"
        case .reference: "person.text.rectangle"
        case .rating: "star"
        case .difficulty: "circle"
        case .duration: "timer"
        case .tempo: "metronome"
        case .key: "tuningfork"
        }
    }
}

/// Values shown in the editor; for several scores a field starts empty unless they all agree.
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
        for score in scores.dropFirst() {
            let other = MetadataValues(score)
            for field in MetadataField.allCases where field.property.differs(merged, other) {
                switch field.property {
                case .text(let key): merged[keyPath: key] = ""
                case .scale(let key): merged[keyPath: key] = 0
                }
            }
        }
        return merged
    }

    func apply(_ fields: Set<MetadataField>, adding: Set<MetadataField>, to score: inout Score) {
        func optional(_ text: String) -> String? { text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
        for field in fields {
            func list(_ text: String, current: [String]) -> String? {
                adding.contains(field) ? MetadataLists.adding(Score.values(in: text), to: current) : optional(text)
            }
            switch field {
            case .title: if let value = optional(title) { score.title = value }
            case .composers: score.composer = list(composers, current: score.composerList)
            case .genres: score.genres = list(genres, current: score.genreList)
            case .tags: score.tags = list(tags, current: score.tagList)
            case .labels: score.labels = list(labels, current: score.labelList)
            case .reference: score.reference = optional(reference)
            case .rating: score.rating = rating
            case .difficulty: score.difficulty = difficulty
            case .duration: score.durationSeconds = Self.parseDuration(duration)
            case .tempo: score.tempo = Int(tempo.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
            case .key: score.musicalKey = optional(key)
            }
        }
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
    var applied: Set<MetadataField> = []
    var adding: Set<MetadataField> = []
    var previewPage: Int
    var marginZoom: Double
    var setlistMembership: [Int64: Bool] = [:]
    var audioFilename: String?
    var midiProgram: Int?
    var midiChannel: Int?

    init(scores: [Score], library: LibraryModel) {
        self.scores = scores
        original = MetadataValues.common(scores)
        values = original
        let first = scores.first
        previewPage = first?.numbering.previewPage ?? 0
        marginZoom = MarginZoom.clamped(first?.marginZoom ?? 1)
        audioFilename = first?.audioFilename
        midiProgram = first?.midiProgram
        midiChannel = first?.midiChannel
        let ids = Set(scores.compactMap(\.id))
        for setlist in library.setlists where !setlist.isFolder {
            guard let setlistID = setlist.id else { continue }
            let members = Set(library.items(in: setlistID).compactMap(\.scoreID))
            setlistMembership[setlistID] = !ids.isEmpty && ids.isSubset(of: members)
        }
        originalMembership = setlistMembership
    }

    @ObservationIgnored private var originalMembership: [Int64: Bool] = [:]

    var isSingle: Bool { scores.count == 1 }

    /// Unlike the other fields, the offset takes effect as soon as the user chooses Set.
    func setPageNumber(_ text: String, store: ScoreStore) async throws {
        guard isSingle, let id = scores[0].id else { return }
        let numbering = PageNumbering(first: Int(text), count: scores[0].pageCount)
        if numbering.first != scores[0].numbering.first {
            try await store.setFirstPageNumber(numbering.first, for: id)
            scores[0].firstPageNumber = numbering.first
        }
        previewPage = numbering.previewPage
    }

    func toggle(_ field: MetadataField) {
        if !applied.contains(field) {
            applied.insert(field)
        } else if !isSingle, [.composers, .genres, .tags, .labels].contains(field), !adding.contains(field) {
            adding.insert(field)
        } else {
            applied.remove(field)
            adding.remove(field)
        }
    }

    private func markChangedFields(from old: MetadataValues) {
        for field in MetadataField.allCases where field.property.differs(old, values) {
            if field.property.differs(original, values) {
                applied.insert(field)
            } else {
                applied.remove(field)
                adding.remove(field)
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

    func focus(_ field: MetadataField?) {
        guard field != focusedField else { return }
        if let old = focusedField {
            let enabled = applied.contains(old)
            values = committedValues()
            if !enabled { applied.remove(old) }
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
        if let field = focusedField, field.property.differs(values, committed), !field.property.differs(original, committed) {
            // Restoring a mixed, empty field must not clear all the selected scores.
            fields.remove(field)
        }
        return scores.map { score in
            var copy = score
            committed.apply(fields, adding: adding, to: &copy)
            if isSingle {
                copy.marginZoom = MarginZoom.clamped(marginZoom)
                copy.audioFilename = audioFilename
                copy.midiProgram = midiProgram
                copy.midiChannel = midiChannel
            }
            return copy
        }
    }

    var hasUnsavedChanges: Bool {
        setlistMembership != originalMembership || updatedScores() != scores
    }

    var membershipChanges: (added: [Int64], removed: [Int64]) {
        let changed = setlistMembership.filter { originalMembership[$0.key] != $0.value }
        return (changed.filter(\.value).map(\.key), changed.filter { !$0.value }.map(\.key))
    }
}
