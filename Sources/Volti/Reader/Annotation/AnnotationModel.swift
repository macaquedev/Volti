import Foundation
import Observation
import PencilKit
import UIKit

@MainActor
@Observable
final class AnnotationModel {
    let scoreID: Int64
    @ObservationIgnored private let store: AnnotationStore

    private(set) var layers: [AnnotationLayer] = []
    private(set) var marks: [AnnotationMark] = []
    private(set) var contentRevision = 0
    @ObservationIgnored private var drawings: [DrawingKey: PKDrawing] = [:]
    @ObservationIgnored private var unsavedDrawings: Set<DrawingKey> = []

    var hidesPDF: Bool {
        didSet {
            UserDefaults.standard.set(hidesPDF, forKey: "annotation.hidesPDF.\(scoreID)")
            onContentChange()
        }
    }

    // MARK: Editing session

    private(set) var isEditing = false
    private(set) var editingPage = 0
    private(set) var activeLayerID: Int64?
    var presets: [AnnotationPreset] { didSet { PresetLibrary.save(presets) } }
    var tool: AnnotationTool { didSet { onToolChange() } }
    var isRulerActive = false { didSet { onToolChange() } }
    var showsLayers = false
    var barAtBottom: Bool {
        didSet {
            UserDefaults.standard.set(barAtBottom, forKey: "annotation.barAtBottom")
            onSessionChange()
        }
    }
    var canUndo = false
    var canRedo = false

    @ObservationIgnored private var sessionDrawings: [DrawingKey: PKDrawing] = [:]
    @ObservationIgnored private var sessionMarks: [AnnotationMark] = []
    @ObservationIgnored private var sessionTouchedDrawings: Set<DrawingKey> = []
    @ObservationIgnored private var sessionTouchedMarkPages: Set<Int> = []
    @ObservationIgnored private var autoCreatedLayerIDs: Set<Int64> = []
    @ObservationIgnored nonisolated(unsafe) private var backgroundObserver: NSObjectProtocol?

    @ObservationIgnored var onContentChange: () -> Void = {}
    @ObservationIgnored var onSessionChange: () -> Void = {}
    @ObservationIgnored var onToolChange: () -> Void = {}
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var clearCanvas: () -> Void = {}

    init(scoreID: Int64, store: AnnotationStore) {
        self.scoreID = scoreID
        self.store = store
        hidesPDF = UserDefaults.standard.bool(forKey: "annotation.hidesPDF.\(scoreID)")
        barAtBottom = UserDefaults.standard.bool(forKey: "annotation.barAtBottom")
        let presets = PresetLibrary.load()
        self.presets = presets
        tool = presets.first(where: { $0.kind == .pen }).map { .preset($0.id) } ?? .eraser
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.persistDrawings() }
        }
        Task { await load() }
    }

    deinit {
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
    }

    private func load() async {
        guard let snapshot = try? await store.load(scoreID: scoreID) else { return }
        layers = snapshot.layers
        marks = snapshot.marks
        drawings = snapshot.drawings.compactMapValues { try? PKDrawing(data: $0) }
        contentRevision += 1
        onContentChange()
    }

    private func report(_ error: Error) {
        DebugLog.write("annotation error: \(error.localizedDescription)")
    }

    // MARK: Queries

    var scoreLayers: [AnnotationLayer] { layers.filter(\.isScoreLayer).sorted { $0.position < $1.position } }

    func pageLayers(_ page: Int) -> [AnnotationLayer] {
        layers.filter { $0.page == page }.sorted { $0.position < $1.position }
    }

    var activeLayer: AnnotationLayer? { layers.first { $0.id == activeLayerID } }

    var selectedPreset: AnnotationPreset? {
        guard case .preset(let id) = tool else { return nil }
        return presets.first { $0.id == id }
    }

    func drawing(layerID: Int64, page: Int) -> PKDrawing {
        drawings[DrawingKey(layerID: layerID, page: page)] ?? PKDrawing()
    }

    func marks(layerID: Int64, page: Int) -> [AnnotationMark] {
        marks.filter { $0.layerID == layerID && $0.page == page }
    }

    func content(of layer: AnnotationLayer, page: Int, includingDrawing: Bool = true) -> LayerContent {
        guard let id = layer.id else { return LayerContent(drawing: nil, marks: []) }
        return LayerContent(drawing: includingDrawing ? drawings[DrawingKey(layerID: id, page: page)] : nil, marks: marks(layerID: id, page: page))
    }

    func overlayImage(page: Int, size: CGSize, scale: CGFloat) -> UIImage? {
        let ordered = scoreLayers + pageLayers(page)
        let contents = ordered.filter(\.isVisible).map { layer in
            let isLive = isEditing && page == editingPage && layer.id == activeLayerID
            return content(of: layer, page: page, includingDrawing: !isLive)
        }
        return AnnotationRenderer.image(of: contents, size: size, scale: scale, background: hidesPDF ? Theme.page.paperUIColor : nil)
    }

    func hasAnnotations(on page: Int) -> Bool {
        (scoreLayers + pageLayers(page)).contains { layer in
            let content = content(of: layer, page: page)
            return !(content.drawing?.strokes.isEmpty ?? true) || !content.marks.isEmpty
        }
    }

    // MARK: Session

    func beginEditing(page: Int) {
        guard !isEditing else { return }
        sessionDrawings = drawings
        sessionMarks = marks
        sessionTouchedDrawings = []
        sessionTouchedMarkPages = []
        isEditing = true
        prepare(page: page)
        onSessionChange()
    }

    func moveEditing(to page: Int) {
        guard isEditing, page != editingPage else { return }
        persistDrawings()
        discardEmptyAutoLayers()
        prepare(page: page)
        onSessionChange()
        onContentChange()
    }

    func finishEditing(saving: Bool) {
        guard isEditing else { return }
        if saving { persistDrawings() } else { revertSession() }
        discardEmptyAutoLayers()
        isEditing = false
        showsLayers = false
        isRulerActive = false
        undoManager?.removeAllActions()
        onSessionChange()
        onContentChange()
        contentRevision += 1
    }

    func persistDrawings() {
        for key in unsavedDrawings {
            let drawing = drawings[key]
            let data = drawing.flatMap { $0.strokes.isEmpty ? nil : $0.dataRepresentation() }
            do { try store.saveDrawing(data, key: key) } catch { report(error) }
        }
        unsavedDrawings.removeAll()
    }

    private func prepare(page: Int) {
        editingPage = page
        if let active = activeLayer, active.isScoreLayer || active.page == page { return }
        if let first = pageLayers(page).first {
            activeLayerID = first.id
        } else if let layer = insertLayer(page: page, name: "Layer 1") {
            autoCreatedLayerIDs.insert(layer.id ?? -1)
            activeLayerID = layer.id
        }
    }

    private func revertSession() {
        let liveIDs = Set(layers.compactMap(\.id))
        for key in sessionTouchedDrawings where liveIDs.contains(key.layerID) {
            drawings[key] = sessionDrawings[key]
            unsavedDrawings.insert(key)
        }
        persistDrawings()
        for page in sessionTouchedMarkPages {
            let original = sessionMarks.filter { $0.page == page && liveIDs.contains($0.layerID) }
            do {
                let restored = try store.replaceMarks(on: page, layerIDs: Array(liveIDs), with: original)
                marks.removeAll { $0.page == page && liveIDs.contains($0.layerID) }
                marks.append(contentsOf: restored)
            } catch { report(error) }
        }
    }

    private func discardEmptyAutoLayers() {
        for id in autoCreatedLayerIDs {
            guard let layer = layers.first(where: { $0.id == id }), let page = layer.page else { continue }
            let empty = drawing(layerID: id, page: page).strokes.isEmpty && marks(layerID: id, page: page).isEmpty
            if empty && layer.name == "Layer 1" && pageLayers(page).count == 1 {
                removeLayer(id: id)
            }
        }
        autoCreatedLayerIDs.removeAll()
    }

    // MARK: Drawing updates from the editor

    func setDrawing(_ drawing: PKDrawing, layerID: Int64, page: Int) {
        let key = DrawingKey(layerID: layerID, page: page)
        drawings[key] = drawing
        unsavedDrawings.insert(key)
        sessionTouchedDrawings.insert(key)
        autoCreatedLayerIDs.remove(layerID)
        contentRevision += 1
    }

    func clearActiveLayer() {
        guard let layerID = activeLayerID else { return }
        clearCanvas()
        for mark in marks(layerID: layerID, page: editingPage) { deleteMark(mark) }
    }

    // MARK: Marks

    func addMark(kind: AnnotationMark.Kind, content: String, at point: CGPoint, size: Double, colour: RGBA) {
        guard let layerID = activeLayerID else { return }
        let mark = AnnotationMark(
            id: nil, layerID: layerID, page: editingPage, kind: kind, content: content,
            x: point.x, y: point.y, size: size, colour: colour.hex)
        do {
            let inserted = try store.insert(mark)
            marks.append(inserted)
            autoCreatedLayerIDs.remove(layerID)
            sessionTouchedMarkPages.insert(editingPage)
            registerUndo { $0.deleteMark(inserted, registeringUndo: false) }
            marksChanged()
        } catch { report(error) }
    }

    func updateMark(_ mark: AnnotationMark, content: String) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        let previous = marks[index]
        marks[index].content = content
        do { try store.update(marks[index]) } catch { report(error) }
        sessionTouchedMarkPages.insert(mark.page)
        registerUndo { $0.updateMark(previous, content: previous.content) }
        marksChanged()
    }

    func deleteMark(_ mark: AnnotationMark, registeringUndo: Bool = true) {
        guard let id = mark.id else { return }
        do { try store.deleteMark(id: id) } catch { report(error) }
        marks.removeAll { $0.id == id }
        sessionTouchedMarkPages.insert(mark.page)
        if registeringUndo {
            registerUndo { $0.restoreMark(mark) }
        }
        marksChanged()
    }

    private func restoreMark(_ mark: AnnotationMark) {
        do {
            let inserted = try store.insert(AnnotationMark(
                id: nil, layerID: mark.layerID, page: mark.page, kind: mark.kind, content: mark.content,
                x: mark.x, y: mark.y, size: mark.size, colour: mark.colour))
            marks.append(inserted)
            registerUndo { $0.deleteMark(inserted, registeringUndo: false) }
            marksChanged()
        } catch { report(error) }
    }

    func mark(at point: CGPoint) -> AnnotationMark? {
        guard let layerID = activeLayerID else { return nil }
        return marks(layerID: layerID, page: editingPage).last { AnnotationRenderer.markBounds($0).contains(point) }
    }

    private func registerUndo(_ action: @escaping @MainActor (AnnotationModel) -> Void) {
        undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { action(target) }
        }
    }

    private func marksChanged() {
        contentRevision += 1
        onContentChange()
    }

    // MARK: Layers

    @discardableResult
    private func insertLayer(page: Int?, name: String) -> AnnotationLayer? {
        let siblings = page == nil ? scoreLayers : pageLayers(page ?? 0)
        let layer = AnnotationLayer(
            id: nil, scoreID: scoreID, page: page, name: name,
            position: (siblings.map(\.position).max() ?? -1) + 1, isVisible: true, createdAt: Date())
        do {
            let inserted = try store.insert(layer)
            layers.append(inserted)
            return inserted
        } catch {
            report(error)
            return nil
        }
    }

    private func nextName(page: Int?) -> String {
        let siblings = page == nil ? scoreLayers : pageLayers(page ?? 0)
        var number = siblings.count + 1
        while siblings.contains(where: { $0.name == "Layer \(number)" }) { number += 1 }
        return "Layer \(number)"
    }

    func addLayer(scoreWide: Bool) {
        let page = scoreWide ? nil : editingPage
        guard let layer = insertLayer(page: page, name: nextName(page: page)) else { return }
        select(layer)
    }

    func select(_ layer: AnnotationLayer) {
        guard layer.id != activeLayerID else { return }
        persistDrawings()
        activeLayerID = layer.id
        onSessionChange()
        onContentChange()
    }

    func rename(_ layer: AnnotationLayer, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].name = trimmed
        if let id = layer.id { autoCreatedLayerIDs.remove(id) }
        save([layers[index]])
    }

    func toggleVisibility(_ layer: AnnotationLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].isVisible.toggle()
        save([layers[index]])
        onContentChange()
    }

    func duplicate(_ layer: AnnotationLayer) {
        guard let sourceID = layer.id else { return }
        persistDrawings()
        guard let copy = insertLayer(page: layer.page, name: "\(layer.name) Copy"), let copyID = copy.id else { return }
        let pages = layer.page.map { [$0] } ?? Array(Set(drawings.keys.filter { $0.layerID == sourceID }.map(\.page) + marks.filter { $0.layerID == sourceID }.map(\.page)))
        for page in pages {
            if let drawing = drawings[DrawingKey(layerID: sourceID, page: page)] {
                let key = DrawingKey(layerID: copyID, page: page)
                drawings[key] = drawing
                unsavedDrawings.insert(key)
            }
            for mark in marks(layerID: sourceID, page: page) {
                var duplicate = mark
                duplicate.id = nil
                duplicate.layerID = copyID
                if let inserted = try? store.insert(duplicate) { marks.append(inserted) }
            }
        }
        persistDrawings()
        select(copy)
        marksChanged()
    }

    /// Page layers become score layers (keeping this page's content); a score layer's content on this
    /// page moves into a new page layer.
    func toggleScope(_ layer: AnnotationLayer) {
        guard let id = layer.id, let index = layers.firstIndex(where: { $0.id == id }) else { return }
        persistDrawings()
        if layer.isScoreLayer {
            guard let pageLayer = insertLayer(page: editingPage, name: layer.name), let newID = pageLayer.id else { return }
            let source = DrawingKey(layerID: id, page: editingPage)
            let target = DrawingKey(layerID: newID, page: editingPage)
            if let drawing = drawings.removeValue(forKey: source) {
                drawings[target] = drawing
                do { try store.moveDrawing(from: source, to: target) } catch { report(error) }
            }
            for mark in marks(layerID: id, page: editingPage) {
                guard let markIndex = marks.firstIndex(of: mark) else { continue }
                marks[markIndex].layerID = newID
                do { try store.update(marks[markIndex]) } catch { report(error) }
            }
            activeLayerID = newID
        } else {
            layers[index].page = nil
            layers[index].position = (scoreLayers.map(\.position).max() ?? -1) + 1
            save([layers[index]])
        }
        onSessionChange()
        marksChanged()
    }

    func delete(_ layer: AnnotationLayer) {
        guard let id = layer.id else { return }
        removeLayer(id: id)
        if activeLayerID == id {
            activeLayerID = nil
            prepare(page: editingPage)
        }
        onSessionChange()
        marksChanged()
    }

    func reorder(scoreWide: Bool, from source: IndexSet, to destination: Int) {
        var ordered = scoreWide ? scoreLayers : pageLayers(editingPage)
        ordered.move(fromOffsets: source, toOffset: destination)
        var changed: [AnnotationLayer] = []
        for (position, layer) in ordered.enumerated() {
            guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { continue }
            layers[index].position = position
            changed.append(layers[index])
        }
        save(changed)
        onContentChange()
    }

    private func removeLayer(id: Int64) {
        do { try store.deleteLayer(id: id) } catch { report(error) }
        layers.removeAll { $0.id == id }
        marks.removeAll { $0.layerID == id }
        for key in drawings.keys where key.layerID == id {
            drawings.removeValue(forKey: key)
            unsavedDrawings.remove(key)
        }
    }

    private func save(_ changed: [AnnotationLayer]) {
        do { try store.update(changed) } catch { report(error) }
        contentRevision += 1
    }

    func deleteAll() {
        if isEditing { finishEditing(saving: false) }
        do { try store.deleteAll(scoreID: scoreID) } catch { report(error) }
        layers = []
        marks = []
        drawings = [:]
        unsavedDrawings = []
        activeLayerID = nil
        contentRevision += 1
        onContentChange()
    }

    // MARK: Presets

    func addPreset() {
        let base = selectedPreset ?? AnnotationPreset(kind: .pen, colour: .black, width: 1.5)
        var preset = base
        preset.id = UUID()
        presets.append(preset)
        tool = .preset(preset.id)
    }

    func update(_ preset: AnnotationPreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[index] = preset
        onToolChange()
    }

    func remove(_ preset: AnnotationPreset) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == preset.id }
        if case .preset(let id) = tool, id == preset.id, let first = presets.first { tool = .preset(first.id) }
    }
}
