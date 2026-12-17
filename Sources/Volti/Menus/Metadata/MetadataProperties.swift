import Foundation
import Observation

/// A property edit is global, independent of any pending edits to a score.
/// Keep it local until the user confirms, including symbols added with +.
struct MetadataPropertyDraft {
    let field: MetadataField
    let original: MetadataDescriptor
    var title: String
    var symbol: String
    private(set) var symbols: [String]

    init(_ field: MetadataField, preferences: MetadataProperties = .shared) {
        self.field = field
        original = preferences.descriptor(for: field)
        title = original.title
        symbol = original.symbol
        // A saved glyph may predate the current palette, or a custom symbol
        // may now be built in. Keep the selection visible with one row per ID.
        symbols = Self.palette
        for name in preferences.customSymbols + [symbol] where !symbols.contains(name) {
            symbols.append(name)
        }
    }

    var value: MetadataDescriptor {
        var result = field.defaultDescriptor
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if field != .title && !trimmed.isEmpty { result.title = trimmed }
        result.symbol = symbol
        return result
    }

    var isChanged: Bool { value != original }

    mutating func select(_ name: String) {
        if !symbols.contains(name) { symbols.append(name) }
        symbol = name
    }

    enum Artwork: String {
        case clefBook = "volti.clefBook"
        case noteBook = "volti.noteBook"
        case pencil = "volti.pencil"
        case amplifier = "volti.amplifier"
        // Preserve the original stored identifier for this missing system symbol.
        case replay = "play.arrow.trianglehead.clockwise"
    }

    // Eleven columns on iPad. The rings use the same artwork as Tags in Scores.
    static let palette: [String] = [
        "signature", "theatermasks", MetadataDescriptor.ringsSymbol, "tag", "externaldrive",
        "folder.badge.person.crop", "tray", "tray.full", "tray.2", "doc", "doc.text",
        "doc.on.doc", "text.book.closed", Artwork.clefBook.rawValue, Artwork.noteBook.rawValue, "scroll",
        "music.note.square.stack", Artwork.pencil.rawValue, "paperplane", "person.text.rectangle", "heart.text.square", "note.text",
        "calendar", "bookmark", "rosette", "ticket", "paperclip", "seal", "heart", "star", "triangle", "diamond", "octagon",
        "circle", "target", "bell", "bolt", "eyeglasses", "binoculars", "scope",
        "location.north", "signpost.right", "map", "globe",
        "pin", "key", "camera.filters", "rays", "lightbulb", "gift", "studentdesk", "guitars", "music.note",
        "music.quarternote.3", "tuningfork",
        "metronome", "headphones", "speaker.wave.2", "hifispeaker", "megaphone", "music.mic",
        "recordingtape", "waveform.circle", Artwork.amplifier.rawValue, "radio", "person",
        "person.2", "person.crop.circle", "person.crop.square", "hand.thumbsup", "hands.clap", "ear",
        "ellipsis.bubble", "leaf", "drop", "globe.americas", "globe.europe.africa",
        "globe.asia.australia", "display", "desktopcomputer", "opticaldisc", "scanner", "briefcase",
        "timer", "deskclock", "clock.arrow.circlepath", "house", "music.note.house",
        "building.columns", "textformat", "a.circle", "number", "info.circle", "at", "checkmark.circle",
        "checkmark.seal", "exclamationmark.circle", "exclamationmark.triangle", "play.circle",
        Artwork.replay.rawValue, "repeat", "shuffle"
    ]
}

/// Synchronous descriptor lookups also run in library filters. Readers take a
/// locked snapshot and only the main actor publishes changes to all windows.
final class MetadataProperties: Observable, @unchecked Sendable {
    private struct Override: Codable {
        var title: String?
        var symbol: String?
    }
    private struct Snapshot: Codable {
        var fields: [String: Override] = [:]
        var customSymbols: [String] = []
    }

    static let shared = MetadataProperties(defaults: .standard)
    private static let storageKey = "metadata.propertyOverrides"
    private let defaults: UserDefaults
    private let observation = ObservationRegistrar()
    private let lock = NSLock()
    private var state: Snapshot

    init(defaults: UserDefaults) {
        self.defaults = defaults
        state = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? Snapshot()
    }

    private var snapshot: Snapshot {
        observation.access(self, keyPath: \.snapshot)
        return lock.withLock { state }
    }

    var customSymbols: [String] { snapshot.customSymbols }

    func descriptor(for field: MetadataField) -> MetadataDescriptor {
        var result = field.defaultDescriptor
        if let item = snapshot.fields[field.rawValue] {
            if field != .title, let title = item.title { result.title = title }
            if let symbol = item.symbol { result.symbol = symbol }
        }
        return result
    }

    @MainActor func save(_ draft: MetadataPropertyDraft) {
        guard draft.isChanged else { return }
        let key = draft.field.rawValue
        let original = draft.field.defaultDescriptor
        let value = draft.value
        var next = snapshot
        next.fields[key] = value == original ? nil : Override(
            title: value.title == original.title ? nil : value.title,
            symbol: value.symbol == original.symbol ? nil : value.symbol)
        if !MetadataPropertyDraft.palette.contains(value.symbol), !next.customSymbols.contains(value.symbol) {
            next.customSymbols.append(value.symbol)
        }
        guard let data = try? JSONEncoder().encode(next) else { return }
        observation.withMutation(of: self, keyPath: \.snapshot) {
            lock.withLock { state = next }
        }
        defaults.set(data, forKey: Self.storageKey)
    }
}
