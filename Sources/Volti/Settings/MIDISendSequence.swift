/// Run the optional preset before the score's own ordered commands. The caller
/// revalidates the reader and its saved settings after every suspension.
enum MIDISendSequence {
    @MainActor
    static func run(
        _ settings: ScoreMIDI,
        loadPresets: () async throws -> [MIDIPreset],
        current: () -> Bool,
        wait: (Int) async throws -> Void = { try await Task.sleep(for: .milliseconds($0)) },
        emit: ([UInt8]) -> Bool
    ) async throws {
        guard !Task.isCancelled, current() else { return }
        var preset: MIDIPreset?
        if let id = settings.presetID {
            preset = try await loadPresets().first { $0.id == id }
            guard !Task.isCancelled, current() else { return }
        }
        for command in (preset?.commands ?? []) + settings.send {
            guard !Task.isCancelled else { return }
            if command.kind == .delay {
                let delay = command.milliseconds ?? 0
                guard MIDICommand.delayRange.contains(delay) else { return }
                guard delay > 0 else { continue }
                try await wait(delay)
                guard !Task.isCancelled, current() else { return }
                if let preset {
                    guard try await loadPresets().contains(preset), !Task.isCancelled, current() else { return }
                }
            } else {
                for packet in command.packets {
                    guard !Task.isCancelled, emit(packet) else { return }
                }
            }
        }
    }
}
