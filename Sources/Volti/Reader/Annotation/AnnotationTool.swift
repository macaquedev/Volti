import Foundation

enum AnnotationTool: Hashable, Codable {
    case preset(UUID)
    case lasso, text, eraser

    static func onEntry(presets: [(id: UUID, kind: String)], defaults: UserDefaults = .standard) -> Self {
        if defaults.object(forKey: "setting.rememberTool") as? Bool ?? true,
           let data = defaults.data(forKey: "annotation.lastTool"),
           let previous = try? JSONDecoder().decode(Self.self, from: data) {
            switch previous {
            case .preset(let id) where !presets.contains(where: { $0.id == id }): break
            default: return previous
            }
        }
        let kind = defaults.string(forKey: "setting.defaultAnnotationTool") ?? "pen"
        switch kind {
        case "lasso": return .lasso
        case "text": return .text
        case "eraser": return .eraser
        default:
            let preset = presets.first { $0.kind == kind } ?? presets.first { $0.kind == "pen" }
            return preset.map { .preset($0.id) } ?? .eraser
        }
    }

    func remember(in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: "setting.rememberTool") as? Bool ?? true else { return }
        defaults.set(try? JSONEncoder().encode(self), forKey: "annotation.lastTool")
    }
}
