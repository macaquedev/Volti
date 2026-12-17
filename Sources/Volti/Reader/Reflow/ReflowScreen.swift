import SwiftUI

struct ReflowScreen: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell

    var body: some View {
        if let reader = tabs.active, let document = reader.annotations?.document,
           document.scoreID == reader.score.documentID, let renderer = reader.renderer,
           reader.documentHash == reader.score.sha256, renderer.documentRange == reader.score.documentRange {
            ReflowDocument(reader: reader, document: document, renderer: renderer)
                .id(reader.id)
        } else {
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                if tabs.active?.isLoading == true {
                    ProgressView()
                } else {
                    ContentUnavailableView("Score Unavailable", systemImage: "doc")
                }
                VStack {
                    HStack {
                        Spacer()
                        Button("Close", systemImage: "xmark") { shell.dismissPanel() }
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .glassCircle()
                    }
                    Spacer()
                }.padding()
            }
        }
    }
}

private struct ReflowDocument: View {
    let reader: ReaderModel
    let document: AnnotationDocument
    private var scoreID: Int64 { document.scoreID }
    let renderer: PageRenderer
    // Zones are stored in the parent PDF's physical coordinates. Only the
    // seek control counts pages from the beginning of the visible entry.
    private var pages: Range<Int> { renderer.documentRange }
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    @AppStorage("setting.reflowZoom") private var zoom = 1.6
    @AppStorage("setting.reflowSpeed") private var speed = 0.0
    @AppStorage("setting.reflowScroll") private var scrolling = false
    @State private var playing = false
    @State private var controlsVisible = true
    @State private var viewport = ReflowViewport()
    @State private var snapshot: ReflowSnapshot?
    @State private var automatic: [Int: [CGRect]] = [:]
    @State private var rescanned: [Int: [CGRect]]?
    @State private var editing = false
    @State private var editPage = 0
    @State private var nextPage: Int?
    @State private var draft: [Int: [CGRect]] = [:]
    @State private var problem: String?
    @State private var work = Work.load

    // Changing jobs cancels the previous scan, including on dismissal.
    private enum Work { case load, detect, rescan, save, idle }

    private var current: Bool {
        tabs.active === reader && reader.renderer === renderer
            && reader.score.documentID == scoreID && pages == reader.score.documentRange
            && reader.documentHash == reader.score.sha256 && !app.restoringLibrary
    }

    var body: some View {
        let job = work
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            if editing {
                ReflowEditor(renderer: renderer, scoreID: scoreID, automatic: rescanned ?? automatic,
                             overrides: $draft, page: $editPage,
                             saving: work == .save || work == .rescan,
                             onCancel: cancel, onSave: { save() }, onRescan: { work = .rescan },
                             onTurn: { save(turnTo: $0) })
            } else {
                ReflowReader(renderer: renderer, viewport: viewport, speed: $speed,
                             scrolling: scrolling, playing: $playing, controlsVisible: $controlsVisible)
                    .ignoresSafeArea()
                if controlsVisible {
                    ReflowControls(zoom: $zoom, speed: $speed, scrolling: $scrolling,
                                   page: max(0, viewport.page - pages.lowerBound), count: pages.count,
                                   canEdit: snapshot != nil, edit: edit, close: close,
                                   seek: { seek(pages.lowerBound + $0) })
                        .environment(\.colorScheme, .light)
                }
            }
            if job == .load || job == .rescan || (job == .detect && !editing && viewport.layout.isEmpty) {
                ProgressView()
            }
        }
        .task(id: job) { await perform(job) }
        .onChange(of: zoom) { refreshLayout() }
        .onChange(of: scrolling) { playing = scrolling && !editing }
        .alert("Reflow", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            if snapshot == nil {
                Button("Retry") { work = .load }
                Button("Close", role: .cancel) { shell.dismissPanel() }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(problem ?? "")
        }
    }

    private func refreshLayout() {
        let range = pages
        var zones = automatic
        for (page, custom) in snapshot?.zones ?? [:] where range.contains(page) {
            zones[page] = custom
        }
        viewport.update(zones: zones, zoom: CGFloat(zoom))
    }

    private func seek(_ target: Int) {
        guard pages.contains(target) else { return }
        if work == .detect && snapshot?.zones[target] == nil && automatic[target] == nil {
            viewport.open(target)
        } else {
            viewport.seek(target)
        }
    }

    private func close() {
        if current, snapshot != nil, reader.physicalPage != viewport.page {
            reader.show(physicalPage: viewport.page)
        }
        shell.dismissPanel()
    }

    private var canEdit: Bool {
        current && reader.annotations?.isEditing != true && app.canEdit([scoreID])
    }

    private func edit() {
        guard let snapshot, canEdit else { return }
        playing = false
        // Preserve siblings' overrides when committing the complete snapshot.
        draft = snapshot.zones
        editPage = viewport.page
        editing = true
    }

    private func cancel() {
        rescanned = nil
        nextPage = nil
        draft = [:]
        if work == .idle { work = .detect }
        editing = false
        controlsVisible = true
        playing = scrolling
    }

    // A page turn commits the outgoing page. X discards just the current
    // page, leaving edits on pages already visited in the saved snapshot.
    private func save(turnTo target: Int? = nil) {
        guard canEdit, let snapshot, work != .save, work != .rescan else { return }
        if let target {
            guard pages.contains(target), target != editPage else { return }
            if rescanned == nil && draft == snapshot.zones {
                editPage = target
                return
            }
        }
        nextPage = target
        work = .save
    }

    // An older detector can return between requesting Save and SwiftUI
    // cancelling its task. Never publish results for a superseded job.
    private func active(_ job: Work) -> Bool {
        work == job && current && !Task.isCancelled
    }

    private func perform(_ job: Work) async {
        guard active(job) else { return }
        do {
            switch job {
            case .idle: return
            case .load:
                let loaded = try await app.store.loadReflow(for: document)
                guard active(job) else { return }
                guard loaded.pageCount == renderer.physicalCount else { throw ReflowSnapshot.Failure.changed }
                snapshot = loaded
                refreshLayout()
                viewport.open(reader.physicalPage)
                playing = scrolling
                work = .detect
            case .save:
                guard let snapshot, canEdit else {
                    work = .idle
                    return
                }
                let saved = try await app.store.saveReflow(zones: draft, replacing: snapshot)
                guard active(job) else { return }
                self.snapshot = saved
                if let rescanned { automatic = rescanned }
                rescanned = nil
                refreshLayout()
                if let nextPage {
                    draft = saved.zones
                    editPage = nextPage
                    self.nextPage = nil
                } else {
                    seek(editPage)
                    cancel()
                }
                work = .detect
            case .rescan:
                let index = editPage
                let boxes = try await ReflowDetector.detect(renderer: renderer, page: index)
                guard active(job), editPage == index else { return }
                // Stage only this page until Save or a page turn commits it.
                rescanned = automatic.merging([index: boxes]) { _, replacement in replacement }
                draft[index] = nil
                work = .idle
            case .detect:
                await scan(job)
            }
        } catch {
            guard active(job) else { return }
            problem = error.localizedDescription
            work = .idle
        }
    }

    private func scan(_ job: Work) async {
        guard let snapshot else { return }
        let range = pages
        let start = viewport.page - range.lowerBound
        guard range.contains(viewport.page) else { return }
        var firstFailure: String?
        for step in 0..<range.count {
            guard active(job) else { return }
            let index = range.lowerBound + (start + step) % range.count
            // A saved empty list is an intentional removal, distinct from a missing page.
            if snapshot.zones[index] != nil || automatic[index] != nil { continue }
            do {
                let boxes = try await ReflowDetector.detect(renderer: renderer, page: index)
                guard active(job) else { return }
                automatic[index] = boxes
                if !boxes.isEmpty { refreshLayout() }
            } catch {
                guard active(job) else { return }
                if firstFailure == nil { firstFailure = error.localizedDescription }
            }
        }
        if let firstFailure { problem = firstFailure }
        work = .idle
    }
}
