import AVFoundation
import SwiftUI

// MARK: Piano

@MainActor
final class PianoSynth {
    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()

    init() {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
    }

    func start() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            DebugLog.write("piano start failed: \(error.localizedDescription)")
        }
    }

    func stop() { engine.stop() }

    func press(_ note: Int) { sampler.startNote(UInt8(note), withVelocity: 96, onChannel: 0) }
    func release(_ note: Int) { sampler.stopNote(UInt8(note), onChannel: 0) }
}

struct PianoTool: View {
    @State private var synth = PianoSynth()
    @State private var octave = 4
    @State private var held = Set<Int>()

    private static let whiteOffsets = [0, 2, 4, 5, 7, 9, 11]
    private static let blackOffsets: [(offset: Int, afterWhite: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]
    private static let names = ["C", "D", "E", "F", "G", "A", "B"]

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 18) {
                CircleIconButton(symbol: "chevron.left", label: "Octave down") { octave = max(1, octave - 1) }
                    .disabled(octave <= 1)
                Text("C\(octave) – B\(octave + 1)").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText).monospacedDigit()
                CircleIconButton(symbol: "chevron.right", label: "Octave up") { octave = min(6, octave + 1) }
                    .disabled(octave >= 6)
            }
            GeometryReader { proxy in
                let whiteCount = 14
                let width = proxy.size.width / CGFloat(whiteCount)
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(0..<whiteCount, id: \.self) { index in
                            let note = midi(octaveOffset: index / 7, offset: Self.whiteOffsets[index % 7])
                            key(note, label: index % 7 == 0 ? "C\(octave + index / 7)" : nil, isBlack: false)
                                .frame(width: width, height: proxy.size.height)
                        }
                    }
                    ForEach(0..<2, id: \.self) { group in
                        ForEach(Self.blackOffsets, id: \.offset) { black in
                            let note = midi(octaveOffset: group, offset: black.offset)
                            key(note, label: nil, isBlack: true)
                                .frame(width: width * 0.6, height: proxy.size.height * 0.6)
                                .offset(x: width * CGFloat(group * 7 + black.afterWhite + 1) - width * 0.3)
                        }
                    }
                }
            }
            .frame(height: 240)
            .padding(.horizontal, 24)
            Text("Hold a key to sound the note; play several together for chords.")
                .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
        }
        .padding(.top, 20)
        .onAppear { synth.start() }
        .onDisappear {
            held.forEach(synth.release)
            synth.stop()
        }
    }

    private func midi(octaveOffset: Int, offset: Int) -> Int { (octave + 1 + octaveOffset) * 12 + offset }

    private func key(_ note: Int, label: String?, isBlack: Bool) -> some View {
        let isDown = held.contains(note)
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isBlack ? (isDown ? Color(white: 0.35) : Color(white: 0.08)) : (isDown ? Theme.panel.accent.opacity(0.5) : Color.white))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.black.opacity(0.5), lineWidth: 1))
            .overlay(alignment: .bottom) {
                if let label { Text(label).font(.system(size: 12)).foregroundStyle(.gray).padding(.bottom, 8) }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !held.contains(note) else { return }
                        held.insert(note)
                        synth.press(note)
                    }
                    .onEnded { _ in
                        held.remove(note)
                        synth.release(note)
                    }
            )
            .accessibilityLabel(Self.name(of: note))
            .accessibilityAddTraits(.isButton)
    }

    private static func name(of note: Int) -> String {
        let pitch = ["C", "C sharp", "D", "D sharp", "E", "F", "F sharp", "G", "G sharp", "A", "A sharp", "B"][note % 12]
        return "\(pitch) \(note / 12 - 1)"
    }
}

// MARK: Record

@MainActor
@Observable
final class Recorder {
    private(set) var isRecording = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var recordings: [URL] = []
    private(set) var permissionDenied = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?

    init() { reload() }

    func reload() {
        let folder = AudioLibrary.directory
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        recordings = files
            .filter { $0.lastPathComponent.contains("Recording ") }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    func toggle() async {
        if isRecording { stop() } else { await start() }
    }

    private func start() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            permissionDenied = true
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            try FileManager.default.createDirectory(at: AudioLibrary.directory, withIntermediateDirectories: true)
            let name = "\(UUID().uuidString.prefix(8))-Recording \(GeneratedPDF.timestamp).m4a"
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: AudioLibrary.url(for: name), settings: settings)
            recorder.record()
            self.recorder = recorder
            isRecording = true
            elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.elapsed = self?.recorder?.currentTime ?? 0 }
            }
        } catch {
            DebugLog.write("recording failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        reload()
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }
}

private extension URL {
    var creationDate: Date? { (try? resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}

struct RecordTool: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @State private var recorder = Recorder()
    @State private var player = AudioPreviewPlayer()
    @State private var playing: URL?
    @State private var linked: URL?

    var body: some View {
        VStack(spacing: 18) {
            Button { Task { await recorder.toggle() } } label: {
                ZStack {
                    Circle().strokeBorder(Theme.panel.primaryText, lineWidth: 4).frame(width: 84, height: 84)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(Theme.status.recording).frame(width: 32, height: 32)
                    } else {
                        Circle().fill(Theme.status.recording).frame(width: 66, height: 66)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record")
            .accessibilityIdentifier("menu.tool.record.toggle")
            .padding(.top, 20)
            Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                .font(.system(size: 28, weight: .light)).monospacedDigit().foregroundStyle(Theme.panel.primaryText)
            if recorder.permissionDenied {
                Text("Allow microphone access in Settings ▸ Privacy ▸ Microphone.")
                    .font(.system(size: 15)).foregroundStyle(Theme.status.destructive)
            }
            List {
                Section {
                    ForEach(recorder.recordings, id: \.self) { url in row(url) }
                    if recorder.recordings.isEmpty {
                        Text("Recordings appear here.").foregroundStyle(Theme.panel.secondaryText).panelListRow()
                    }
                } header: {
                    PanelSectionHeader(title: "Recordings", size: 17)
                }
            }
            .darkPanelList()
            .contentMargins(.horizontal, 24, for: .scrollContent)
        }
        .onDisappear {
            recorder.stop()
            player.stop()
        }
    }

    private func row(_ url: URL) -> some View {
        let name = url.lastPathComponent
        return HStack(spacing: 14) {
            Button {
                if playing == url { player.stop(); playing = nil } else { player.stop(); player.toggle(url); playing = url }
            } label: {
                Image(systemName: playing == url && player.isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30)).foregroundStyle(Theme.panel.accent)
            }
            .buttonStyle(.borderless)
            Text(AudioLibrary.displayName(for: name).replacingOccurrences(of: ".m4a", with: ""))
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            if let score = tabs.active?.score {
                Button(linked == url || score.audioFilename == name ? "Linked" : "Link to Score") {
                    var updated = score
                    updated.audioFilename = name
                    linked = url
                    Task { await app.save([updated]) }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.panel.accent)
            }
        }
        .frame(minHeight: 52)
        .panelListRow()
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { recorder.delete(url) }
        }
    }
}

// MARK: Dashboard

struct DashboardTool: View {
    @Environment(LibraryModel.self) private var library
    @Environment(AppModel.self) private var app

    var body: some View {
        let scores = library.scores
        let totalBytes = scores.reduce(Int64(0)) { $0 + $1.fileSize }
        let played = scores.filter { $0.lastOpenedAt != nil }
        let lastWeek = played.filter { ($0.lastOpenedAt ?? .distantPast) > Date().addingTimeInterval(-7 * 86_400) }
        let duration = scores.compactMap(\.durationSeconds).reduce(0, +)
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                tile("Scores", "\(scores.count)", symbol: "doc.text")
                tile("Pages", "\(scores.reduce(0) { $0 + $1.pageCount })", symbol: "book.pages")
                tile("Setlists", "\(library.setlists.filter { !$0.isFolder }.count)", symbol: "list.bullet")
                tile("Bookmarks", "\(library.bookmarks.count)", symbol: "bookmark")
                tile("Library size", totalBytes.formatted(.byteCount(style: .file)), symbol: "internaldrive")
                tile("Total duration", MetadataValues.formatDuration(duration), symbol: "timer")
                tile("Played this week", "\(lastWeek.count)", symbol: "clock.arrow.circlepath")
                tile("Never opened", "\(scores.count - played.count)", symbol: "eye.slash")
            }
            .padding(.horizontal, 24)
            VStack(alignment: .leading, spacing: 10) {
                PanelSectionHeader(title: "Recently Played", size: 17)
                ForEach(played.sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }.prefix(8)) { score in
                    HStack {
                        Text(score.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText).lineLimit(1)
                        Spacer()
                        Text(score.lastOpenedAt?.formatted(.relative(presentation: .named)) ?? "")
                            .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                    .onTapGesture { app.open(score) }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 30)
        }
    }

    private func tile(_ title: String, _ value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Theme.panel.accent)
            Text(value).font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.panel.primaryText).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(title).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
