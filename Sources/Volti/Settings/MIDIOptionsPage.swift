import CoreMIDI
import SwiftUI

private enum MIDIKey {
    static let send = "setting.midi.send"
    static let receive = "setting.midi.receive"
    static let synthesiser = "setting.midi.synthesiser"
}

struct MIDIOptionsPage: View {
    @AppStorage(MIDIKey.send) private var send = false
    @AppStorage(MIDIKey.receive) private var receive = false
    @AppStorage(MIDIKey.synthesiser) private var synthesiser = false

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                option("Send commands", $send)
                option("Receive shortcuts", $receive)
                option("Synthesiser", $synthesiser)
            }
            .padding(.top, 8)
        }
        .environment(\.settingsCardLayout, true)
    }

    private func option(_ label: String, _ enabled: Binding<Bool>) -> some View {
        SettingsCheckRow(title: label, isOn: enabled)
            .accessibilityIdentifier("settings.midi.\(label)")
    }
}

/// One virtual source and destination per process. Other clients choose
/// whether to subscribe or send. Never enumerate or connect to devices.
struct MIDIRouting: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @AppStorage(MIDIKey.send) private var send = false
    @AppStorage(MIDIKey.receive) private var receive = false
    @AppStorage(MIDIKey.synthesiser) private var synthesiser = false

    func body(content: Content) -> some View {
        content
            .onChange(of: [send, receive, synthesiser], initial: true) {
                MIDITransport.shared.configure(app.services, send: send, receive: receive, synthesiser: synthesiser)
            }
            .onChange(of: app.tabs.active?.id) {
                MIDITransport.shared.readerChanged(app)
            }
            .onChange(of: receive ? app.library.scores : [], initial: true) {
                MIDITransport.shared.index(receive ? app.library.scores : [])
            }
            .onChange(of: phase) {
                MIDITransport.shared.sceneChanged(app, active: phase == .active)
            }
            .onChange(of: app.shell.panels.panel?.id) {
                MIDITransport.shared.cancelLearning(in: app)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) { note in
                if let window = note.object as? UIWindow, window === app.window {
                    MIDITransport.shared.cancelLearning(in: app)
                }
            }
            .onChange(of: app.restoringLibrary) {
                if app.restoringLibrary { MIDITransport.shared.suspend() }
            }
            .onDisappear { MIDITransport.shared.sceneChanged(app, active: false) }
    }
}

@MainActor
final class MIDITransport {
    static let shared = MIDITransport()
    private weak var services: AppServices?
    private var client: MIDIClientRef = 0
    private var source: MIDIEndpointRef = 0
    private var destination: MIDIEndpointRef = 0
    private var receiveShortcuts = false
    private var synthesiser = false
    private var piano: PianoSynth?
    private var held = MIDIHeldNotes()
    private var openedByMIDI: UUID?
    private var generation = 0
    private var matcher = MIDIMatcher()
    private var shortcuts: [(id: Int64, command: MIDICommand)] = []
    private var pendingSend: Task<Void, Never>?
    private weak var sendingApp: AppModel?
    private var acceptAfter: UInt64 = 0
    private struct Listener {
        weak var app: AppModel?
        let id: UUID
        let complete: (MIDICommand?) -> Void
    }
    private var listener: Listener?

    private func canLearn(in app: AppModel) -> Bool {
        guard app.services.windows.focused === app, !app.restoringLibrary,
              !Restrictions.preventsMetadataEditing else { return false }
        switch app.shell.panels.panel {
        case .metadata, .tool(.buttons), .editButton: return true
        default: return false
        }
    }

    func learn(in app: AppModel, id: UUID, complete: @escaping (MIDICommand?) -> Void) {
        guard canLearn(in: app) else {
            complete(nil)
            return
        }
        suspend()
        listener = Listener(app: app, id: id, complete: complete)
        // Borrow the existing virtual input without changing any preferences.
        updatePorts(send: source != 0)
        if destination == 0 { finishLearning(nil) }
    }

    func cancelLearning(id: UUID) {
        if listener?.id == id { finishLearning(nil) }
    }

    func cancelLearning(in app: AppModel) {
        if listener?.app === app { finishLearning(nil) }
    }

    private func finishLearning(_ command: MIDICommand?) {
        guard let current = listener else { return }
        listener = nil
        acceptAfter = DispatchTime.now().uptimeNanoseconds
        closeUnusedInput()
        current.complete(command)
    }

    // Decode saved commands on library changes, never once per incoming note.
    func index(_ scores: [Score]) {
        shortcuts = scores.compactMap { score in
            guard let id = score.id, let command = score.midi.open else { return nil }
            return (id, command)
        }
    }

    func sceneChanged(_ app: AppModel, active: Bool) {
        let focused = app.services.windows.focused
        if active || sendingApp === app || listener?.app === app || focused === app || focused == nil { suspend() }
    }

    private func cancelSend() {
        pendingSend?.cancel()
        pendingSend = nil
        sendingApp = nil
    }

    func suspend() {
        finishLearning(nil)
        cancelSend()
        acceptAfter = DispatchTime.now().uptimeNanoseconds
        matcher = MIDIMatcher()
        stopPiano()
    }

    func configure(_ services: AppServices, send: Bool, receive: Bool, synthesiser: Bool) {
        self.services = services
        if receiveShortcuts != receive || self.synthesiser != synthesiser {
            acceptAfter = DispatchTime.now().uptimeNanoseconds
            matcher = MIDIMatcher()
        }
        receiveShortcuts = receive
        self.synthesiser = synthesiser
        if !synthesiser { stopPiano() }
        updatePorts(send: send)
    }

    private var needsInput: Bool { receiveShortcuts || synthesiser || listener != nil }

    private func closeUnusedInput() {
        guard !needsInput, destination != 0 else { return }
        generation += 1
        MIDIEndpointDispose(destination)
        destination = 0
    }

    private func updatePorts(send: Bool) {
        if !send, source != 0 {
            cancelSend()
            MIDIEndpointDispose(source)
            source = 0
        }
        closeUnusedInput()
        guard send || needsInput else { return }
        let name = "Volti" as CFString
        if client == 0 {
            let status = MIDIClientCreateWithBlock(name, &client, nil)
            guard status == 0 else { report(status); return }
        }
        if send, source == 0 {
            let status = MIDISourceCreate(client, name, &source)
            if status != 0 { report(status) }
        }
        if needsInput, destination == 0 {
            let block = Self.input(generation: generation)
            let status = MIDIDestinationCreateWithBlock(client, name, &destination, block)
            if status != 0 { report(status) }
        }
    }

    private func report(_ status: OSStatus) {
        DebugLog.write("MIDI error \(status)")
        services?.windows.focused?.errorMessage = "MIDI is unavailable (\(status))."
    }

    func readerChanged(_ app: AppModel) {
        guard app.services.windows.focused === app else { return }
        cancelSend()
        defer { openedByMIDI = nil }
        guard let reader = app.tabs.active, reader.id != openedByMIDI, let id = reader.score.id,
              let settings = app.library.score(id: id)?.midi,
              settings.presetID != nil || !settings.send.isEmpty else { return }
        send(settings, in: app) { app, _ in app.library.score(id: id)?.midi == settings }
    }

    func runButton(_ button: PageButton, in app: AppModel) {
        guard button.action == .midi, app.services.windows.focused === app,
              let reader = app.tabs.active, reader.score.documentID == button.scoreID,
              reader.buttons.contains(button), let value = MIDIButtonValue.read(button.value),
              !value.commands.isEmpty else { return }
        cancelSend()
        send(ScoreMIDI(send: value.commands), in: app) { _, reader in reader.buttons.contains(button) }
    }

    private func send(_ settings: ScoreMIDI, in app: AppModel,
                      current: @escaping (AppModel, ReaderModel) -> Bool) {
        guard listener == nil, source != 0, !app.restoringLibrary,
              UserDefaults.standard.bool(forKey: MIDIKey.send),
              let reader = app.tabs.active, let id = reader.score.id else { return }
        let readerID = reader.id
        let documentID = reader.score.documentID ?? id
        let store = app.store
        sendingApp = app
        pendingSend = Task { [weak app] in
            do {
                try await MIDISendSequence.run(settings, loadPresets: { try await store.midiPresets() }, current: {
                    guard let app, app.services.windows.focused === app, !app.restoringLibrary,
                          !app.services.removing.contains(id), !app.services.removing.contains(documentID),
                          let active = app.tabs.active, active.id == readerID, active.score.id == id,
                          active.score.documentID == documentID,
                          app.library.score(id: id)?.documentID == documentID else { return false }
                    return current(app, active)
                }, emit: publish)
            } catch {
                if !Task.isCancelled { DebugLog.write("MIDI preset read failed: \(error.localizedDescription)") }
            }
        }
    }

    private func publish(_ bytes: [UInt8]) -> Bool {
        guard listener == nil, source != 0, UserDefaults.standard.bool(forKey: MIDIKey.send),
              !bytes.isEmpty, bytes.count <= MIDICommand.maxPacketSize else { return false }
        var list = MIDIPacketList()
        return withUnsafeMutablePointer(to: &list) { pointer in
            let packet: UnsafeMutablePointer<MIDIPacket> = MIDIPacketListInit(pointer)
            // One bounded command fits the inline packet's 256-byte buffer.
            _ = MIDIPacketListAdd(pointer, numericCast(MemoryLayout<MIDIPacketList>.size),
                                  packet, 0, numericCast(bytes.count), bytes)
            let status = MIDIReceived(source, pointer)
            if status != 0 { report(status) }
            return status == 0
        }
    }

    // Core MIDI owns variable-length packet memory for the duration of the callback.
    // Decode synchronously and hand only value types to the main actor.
    nonisolated private static func input(generation: Int) -> MIDIReadBlock {
        { list, _ in
            let arrived = DispatchTime.now().uptimeNanoseconds
            var batch = MIDIPacketBatch()
            guard let packetOffset = MemoryLayout<MIDIPacketList>.offset(of: \.packet),
                  let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \.data) else { return }
            var packet = UnsafeRawPointer(list).advanced(by: packetOffset).assumingMemoryBound(to: MIDIPacket.self)
            for _ in 0..<list.pointee.numPackets {
                let bytes = UnsafeRawPointer(packet).advanced(by: dataOffset).assumingMemoryBound(to: UInt8.self)
                batch.append(UnsafeBufferPointer(start: bytes, count: Int(packet.pointee.length)))
                packet = UnsafePointer(MIDIPacketNext(UnsafeMutablePointer(mutating: packet)))
            }
            let messages = batch.messages
            guard !messages.isEmpty else { return }
            DispatchQueue.main.async { [messages] in
                guard generation == shared.generation, arrived >= shared.acceptAfter else { return }
                shared.route(messages)
            }
        }
    }

    private func route(_ messages: [MIDIMessage]) {
        if let listener {
            guard let owner = listener.app, canLearn(in: owner) else {
                finishLearning(nil)
                return
            }
            if let command = MIDIMessage.learn(messages) { finishLearning(command) }
            return
        }
        for message in messages { handle(message) }
    }

    private func handle(_ message: MIDIMessage) {
        guard let app = services?.windows.focused, !app.restoringLibrary else { stopPiano(); return }
        if receiveShortcuts, let match = matcher.consume(message) {
            guard UserDefaults.standard.bool(forKey: MIDIKey.receive),
                  !app.shell.panels.isPresented, app.shell.sheet == nil,
                  app.shell.menu == nil, !app.shell.showingImporter, !app.shell.showsDisplayOptions,
                  !app.shell.showsScoreOptions, app.tabs.active?.annotations?.isEditing != true,
                  app.errorMessage == nil else { return }
            let matches = shortcuts.lazy.filter { match.matches($0.command) }.prefix(2)
            guard matches.count == 1, let target = matches.first,
                  let score = app.library.score(id: target.id), score.midi.open == target.command,
                  app.tabs.active?.score.id != target.id, app.canEdit([target.id]) else { return }
            app.open(score)
            if app.tabs.active?.score.id == target.id {
                cancelSend()
                openedByMIDI = app.tabs.active?.id
            }
        }
        switch message {
        case let .note(channel, number, down):
            guard synthesiser, UserDefaults.standard.bool(forKey: MIDIKey.synthesiser) else { return }
            if down {
                if piano == nil { piano = PianoSynth(); piano?.start() }
                if held.press(number, channel: channel) { piano?.press(number) }
            } else if held.release(number, channel: channel) {
                piano?.release(number)
            }
        case let .silence(channel):
            for note in held.silence(channel: channel) { piano?.release(note) }
        default: break
        }
    }

    func stopPiano() {
        piano?.stop()
        piano = nil
        held = MIDIHeldNotes()
    }
}
