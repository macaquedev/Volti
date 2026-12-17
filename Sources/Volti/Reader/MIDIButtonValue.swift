/// Page buttons have their own ordered commands, independent of the score's
/// Open shortcut, Send list and library presets.
struct MIDIButtonValue: ButtonValue, Equatable {
    var commands: [MIDICommand]

    var hasUniqueIDs: Bool {
        Set(commands.map(\.id)).count == commands.count
    }

    static func read(_ value: String) -> Self? {
        guard let decoded = Self(encoded: value), decoded.hasUniqueIDs else { return nil }
        return decoded
    }
}
