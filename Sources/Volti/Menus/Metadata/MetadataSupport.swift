import AVFoundation
import Foundation
import Observation
@preconcurrency import PDFKit

struct PDFDocumentInfo: Sendable {
    let title: String?
    let author: String?
    let subject: String?
    let keywords: String?

    static func load(_ url: URL) async -> Self {
        await Task.detached(priority: .userInitiated) {
            let attributes = PDFDocument(url: url)?.documentAttributes
            func text(_ key: PDFDocumentAttribute) -> String? {
                (attributes?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            }
            let keywords = (attributes?[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: ", ").nilIfEmpty
            return Self(title: text(.titleAttribute), author: text(.authorAttribute), subject: text(.subjectAttribute),
                        keywords: keywords ?? text(.keywordsAttribute))
        }.value
    }
}

/// Audio linked to scores lives in Application Support so it stays out of the Files-visible library.
enum AudioLibrary {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Audio", isDirectory: true)
    }

    static func url(for filename: String) -> URL { directory.appendingPathComponent(filename) }

    static func displayName(for filename: String) -> String {
        let parts = filename.split(separator: "-", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : filename
    }

    static func store(_ source: URL) -> String? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let name = "\(UUID().uuidString.prefix(8))-\(source.lastPathComponent)"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: url(for: name))
            return name
        } catch {
            DebugLog.write("audio import failed: \(error.localizedDescription)")
            return nil
        }
    }
}

@MainActor
@Observable
final class AudioPreviewPlayer {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if isPlaying {
            stop()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            self.player = player
            isPlaying = true
        } catch {
            DebugLog.write("audio preview failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }
}
