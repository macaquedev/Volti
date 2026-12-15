import UIKit

@MainActor
enum StampLibrary {
    nonisolated static let defaultID = "music.half"

    static let sets: [StampSet] = {
        let symbolSets = [
            ("symbols", "Symbols"), ("people", "People"), ("arrows", "Arrows"),
            ("alphanumeric", "Letters & Numbers"), ("media", "Media"),
        ].map { id, title in
            StampSet(id: id, title: title, stamps: availableSymbols(in: id).map(Stamp.symbol))
        }
        return [StampSet(id: "music", title: "Stamps", stamps: musicStamps), StampSet(id: "pro", title: "Pro Stamps", stamps: proStamps)] + symbolSets
    }()

    private static let stampsByID: [String: Stamp] = Dictionary(
        sets.flatMap(\.stamps).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Marks saved before stamp sets stored a `StampKind` raw value.
    private static let legacyIDs = [
        "halfNote": "music.half", "quarterNote": "music.quarter", "eighthNote": "music.eighth",
        "flat": "music.flat", "natural": "music.natural", "sharp": "music.sharp",
        "glasses": "sf.eyeglasses", "breath": "music.breath", "fermata": "music.fermata",
        "accent": "music.accent", "circle": "sf.circle", "check": "sf.checkmark",
    ]

    static func stamp(id: String) -> Stamp {
        let resolved = legacyIDs[id] ?? id
        if let stamp = stampsByID[resolved] { return stamp }
        if resolved.hasPrefix("img.") { return CustomStamps.shared.stamp(id: resolved) }
        if resolved.hasPrefix("sf.") { return .symbol(String(resolved.dropFirst(3))) }
        return stampsByID[defaultID]!
    }

    static func set(containing id: String) -> StampSet {
        let resolved = stamp(id: id).id
        let custom = CustomStamps.shared.set
        if custom.stamps.contains(where: { $0.id == resolved }) { return custom }
        return sets.first { set in set.stamps.contains { $0.id == resolved } } ?? sets[0]
    }

    private static func availableSymbols(in setID: String) -> [String] {
        let names = symbolNames[setID] ?? []
        let missing = names.filter { UIImage(systemName: $0) == nil }
        if !missing.isEmpty { DebugLog.write("stamp symbols missing from \(setID): \(missing.joined(separator: ", "))") }
        return names.filter { !missing.contains($0) }
    }
}
