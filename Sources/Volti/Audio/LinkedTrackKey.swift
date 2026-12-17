import Foundation

/// Keep the original namespace for imported files. Different prefixes ensure
/// a document or Music item cannot alias a legacy file with the same name.
enum LinkedTrackKey {
    static func settings(scoreID: Int64, track: ScoreTrack) -> String {
        switch track {
        case .file(let name): "linkedTrack.\(scoreID).\(name)"
        case .document(let name): "linkedDocument.\(scoreID).\(name)"
        case .music(let id): "linkedMusic.\(scoreID).\(id)"
        }
    }

    /// Replay cues, loop bounds and tuning belong to the track even when a
    /// user changes its filename. Called only after its database move commits.
    static func moveSettings(
        scoreID: Int64, from old: ScoreTrack, to new: ScoreTrack, defaults: UserDefaults = .standard
    ) {
        guard old != new else { return }
        let source = settings(scoreID: scoreID, track: old)
        let destination = settings(scoreID: scoreID, track: new)
        defaults.set(defaults.data(forKey: source), forKey: destination)
        defaults.removeObject(forKey: source)
    }
}
