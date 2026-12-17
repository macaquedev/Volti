import AVKit
import MediaPlayer
import SwiftUI

extension ScoreTrack {
    /// Resolving an existing link never prompts for access or enumerates songs.
    @MainActor
    static func musicItem(id: UInt64) throws -> MPMediaItem {
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
            throw CocoaError(.fileReadNoPermission)
        }
        guard id != 0 else { throw CocoaError(.fileReadNoSuchFile) }
        let match = MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID)
        let query = MPMediaQuery(filterPredicates: [match])
        guard let item = query.items?.first, item.persistentID == id else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return item
    }
}

/// Presented only by the Add Music action. Loading metadata or showing the
/// player for an existing score must never initiate a permission request.
@MainActor
struct AudioMusicPicker: View {
    let close: () -> Void
    let apply: ([ScoreTrack]) -> Void
    @State private var status: MPMediaLibraryAuthorizationStatus?

    var body: some View {
        if let status {
            if status == .authorized {
                MusicLibraryPicker { tracks in
                    if !tracks.isEmpty { apply(tracks) }
                    close()
                }
            } else {
                VStack(spacing: 16) {
                    Label("Music library access unavailable", systemImage: "music.note")
                    Button("Close", action: close)
                }
            }
        } else {
            ProgressView().task {
                var result = MPMediaLibrary.authorizationStatus()
                if result == .notDetermined {
                    result = await withCheckedContinuation { continuation in
                        MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0) }
                    }
                }
                if !Task.isCancelled { status = result }
            }
        }
    }
}

private struct MusicLibraryPicker: UIViewControllerRepresentable {
    let finish: ([ScoreTrack]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> MPMediaPickerController {
        let picker = MPMediaPickerController(mediaTypes: .music)
        picker.allowsPickingMultipleItems = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: MPMediaPickerController, context: Context) {
        context.coordinator.finish = finish
    }

    static func dismantleUIViewController(_ picker: MPMediaPickerController, coordinator: Coordinator) {
        picker.delegate = nil
    }

    final class Coordinator: NSObject, MPMediaPickerControllerDelegate {
        var finish: ([ScoreTrack]) -> Void
        init(finish: @escaping ([ScoreTrack]) -> Void) { self.finish = finish }

        func mediaPickerDidCancel(_ mediaPicker: MPMediaPickerController) {
            finish([])
        }

        func mediaPicker(_ mediaPicker: MPMediaPickerController, didPickMediaItems collection: MPMediaItemCollection) {
            var seen = Set<UInt64>()
            let tracks = collection.items.compactMap { item -> ScoreTrack? in
                let id = item.persistentID
                guard id != 0, seen.insert(id).inserted else { return nil }
                return .music(id)
            }
            finish(tracks)
        }
    }
}

/// Both controls are system-owned. Creating the view does not change the
/// current volume, audio session, playback queue or output route.
struct TrackVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIStackView {
        let volume = MPVolumeView()
        volume.tintColor = .white
        volume.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let route = AVRoutePickerView()
        route.tintColor = .white
        route.widthAnchor.constraint(equalToConstant: 34).isActive = true
        // The system slider draws its thumb at the top of a taller frame.
        volume.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let stack = UIStackView(arrangedSubviews: [volume, route])
        stack.alignment = .center
        route.heightAnchor.constraint(equalTo: stack.heightAnchor).isActive = true
        return stack
    }

    func updateUIView(_ view: UIStackView, context: Context) {}
}
