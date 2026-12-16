import Foundation
import Observation

enum MetadataField: String, CaseIterable, Identifiable, Codable {
    case title, composers, genres, tags, labels, reference, rating, difficulty, duration, tempo, key

    var id: String { rawValue }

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
        key = score.musicalKey ?? ""
    }

    static func common(_ scores: [Score]) -> MetadataValues {
        let all = scores.map(MetadataValues.init)
        guard var merged = all.first else { return MetadataValues() }
        for other in all.dropFirst() {
            if merged.title != other.title { merged.title = "" }
            if merged.composers != other.composers { merged.composers = "" }
            if merged.genres != other.genres { merged.genres = "" }
            if merged.tags != other.tags { merged.tags = "" }
            if merged.labels != other.labels { merged.labels = "" }
            if merged.reference != other.reference { merged.reference = "" }
            if merged.rating != other.rating { merged.rating = 0 }
            if merged.difficulty != other.difficulty { merged.difficulty = 0 }
            if merged.duration != other.duration { merged.duration = "" }
            if merged.tempo != other.tempo { merged.tempo = "" }
            if merged.key != other.key { merged.key = "" }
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

    static func formatDuration(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func parseDuration(_ text: String) -> Int? {
        let parts = text.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let total = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return total > 0 ? total : nil
    }
}

@MainActor
@Observable
final class MetadataEditor {
    private(set) var scores: [Score]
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
        values = MetadataValues.common(scores)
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
        let pairs: [(MetadataField, Bool)] = [
            (.title, old.title != values.title), (.composers, old.composers != values.composers),
            (.genres, old.genres != values.genres), (.tags, old.tags != values.tags),
            (.labels, old.labels != values.labels), (.reference, old.reference != values.reference),
            (.rating, old.rating != values.rating), (.difficulty, old.difficulty != values.difficulty),
            (.duration, old.duration != values.duration), (.tempo, old.tempo != values.tempo),
            (.key, old.key != values.key),
        ]
        for (field, changed) in pairs where changed { applied.insert(field) }
    }

    func updatedScores() -> [Score] {
        scores.map { score in
            var copy = score
            values.apply(applied, adding: adding, to: &copy)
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

enum MusicalKeys {
    static let all: [String] = {
        let tonics = ["C", "C\u{266F}", "D\u{266D}", "D", "E\u{266D}", "E", "F", "F\u{266F}", "G\u{266D}", "G", "A\u{266D}", "A", "B\u{266D}", "B"]
        return tonics.map { "\($0) major" } + tonics.map { "\($0) minor" }
    }()
}
