import Foundation

/// A default refers to one toolbar slot, whereas remembering applies to an entire tool family.
struct AnnotationToolSettings {
    typealias Preset = (id: UUID, kind: String)

    enum Family: String, CaseIterable {
        case stamps = "stamp", shapes = "arc", lasso, text, erase = "eraser"

        var title: String {
            switch self {
            case .stamps: "Stamps"
            case .shapes: "Shapes"
            case .lasso: "Lasso"
            case .text: "Text"
            case .erase: "Erase"
            }
        }
    }

    private static let ignoredKey = "setting.annotationIgnoredTools"
    private static let presetKey = "setting.defaultAnnotationTool"
    private static let legacyRememberKey = "setting.rememberTool"
    static let doubleSpaceKey = "setting.annotationDoubleSpacePeriod"

    var ignored: Set<Family>
    var defaultID: UUID?

    init(presets: [Preset], defaults: UserDefaults = .standard) {
        let stored = defaults.string(forKey: Self.presetKey)
        if Self.legacyFixedTool(defaults) {
            ignored = Set(Family.allCases)
            defaultID = presets.first { $0.kind == (stored ?? "pen") }?.id
        } else {
            ignored = Set((defaults.stringArray(forKey: Self.ignoredKey) ?? []).compactMap(Family.init(rawValue:)))
            if let stored, let id = UUID(uuidString: stored), presets.contains(where: { $0.id == id }) {
                defaultID = id
            }
        }
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(ignored.map(\.rawValue).sorted(), forKey: Self.ignoredKey)
        defaults.set(defaultID?.uuidString, forKey: Self.presetKey)
        defaults.removeObject(forKey: Self.legacyRememberKey)
    }

    fileprivate static func legacyFixedTool(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: legacyRememberKey) as? Bool == false
    }

    fileprivate static func fallback(presets: [Preset], defaults: UserDefaults) -> AnnotationTool {
        // Older profiles selected a kind rather than an individual preset.
        let kind = defaults.string(forKey: presetKey) ?? "pen"
        switch kind {
        case "lasso": return .lasso
        case "text": return .text
        case "eraser": return .eraser
        default:
            let preset = presets.first { $0.kind == kind } ?? presets.first { $0.kind == "pen" }
                ?? presets.first { $0.kind == "highlighter" }
            return preset.map { .preset($0.id) } ?? .eraser
        }
    }

    /// UIKit offers a replacement of one existing space with ". " for its keyboard shortcut.
    static func overridingPeriod(in text: String, range: NSRange, replacement: String,
                                 defaults: UserDefaults = .standard) -> String? {
        guard replacement == ". ", range.length == 1, !defaults.bool(forKey: doubleSpaceKey),
              let previous = Range(range, in: text), text[previous] == " " else { return nil }
        return text.replacingCharacters(in: previous, with: "  ")
    }
}

enum AnnotationTool: Hashable, Codable {
    case preset(UUID)
    case lasso, text, eraser

    private static let lastKey = "annotation.lastTool"

    static func onEntry(presets: [AnnotationToolSettings.Preset], defaults: UserDefaults = .standard) -> Self {
        let settings = AnnotationToolSettings(presets: presets, defaults: defaults)
        if let id = settings.defaultID { return .preset(id) }
        if !AnnotationToolSettings.legacyFixedTool(defaults),
           let data = defaults.data(forKey: lastKey),
           let previous = try? JSONDecoder().decode(Self.self, from: data),
           previous.canRestore(presets: presets, ignoring: settings.ignored) {
            return previous
        }
        return AnnotationToolSettings.fallback(presets: presets, defaults: defaults)
    }

    private func canRestore(presets: [AnnotationToolSettings.Preset], ignoring: Set<AnnotationToolSettings.Family>) -> Bool {
        switch self {
        case .lasso: return !ignoring.contains(.lasso)
        case .text: return !ignoring.contains(.text)
        case .eraser: return !ignoring.contains(.erase)
        case .preset(let id):
            guard let preset = presets.first(where: { $0.id == id }) else { return false }
            guard let family = AnnotationToolSettings.Family(rawValue: preset.kind) else { return true }
            return !ignoring.contains(family)
        }
    }

    func remember(in defaults: UserDefaults = .standard) {
        guard !AnnotationToolSettings.legacyFixedTool(defaults) else { return }
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.lastKey)
    }
}
