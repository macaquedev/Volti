import Foundation

@main
struct AnnotationToolChecks {
    static func main() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let pen = UUID(), stamp = UUID()
        let presets = [(pen, "pen"), (stamp, "stamp")]
        func entry() -> AnnotationTool { .onEntry(presets: presets, defaults: defaults) }
        precondition(entry() == .preset(pen))
        AnnotationTool.preset(stamp).remember(in: defaults)
        precondition(entry() == .preset(stamp))
        defaults.set(false, forKey: "setting.rememberTool")
        defaults.set("text", forKey: "setting.defaultAnnotationTool")
        AnnotationTool.eraser.remember(in: defaults)
        precondition(entry() == .text)
        defaults.set(true, forKey: "setting.rememberTool")
        precondition(entry() == .preset(stamp))
        AnnotationTool.preset(UUID()).remember(in: defaults)
        precondition(entry() == .text)
        defaults.set("unknown", forKey: "setting.defaultAnnotationTool")
        precondition(entry() == .preset(pen))
        print("Remembered, default, removed and unknown annotation tool checks passed")
    }
}
