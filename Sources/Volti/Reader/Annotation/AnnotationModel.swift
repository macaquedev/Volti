import Foundation
import Observation
import PencilKit
import UIKit

enum LassoShape: String, CaseIterable, Identifiable {
    case freeform, rectangle

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String { self == .freeform ? "circle.dashed" : "rectangle.dashed" }
}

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
    @ObservationIgnored private var imageData: [DrawingKey: Data] = [:]
    @ObservationIgnored private var decodedImages: [DrawingKey: CGImage] = [:]
    @ObservationIgnored private var decodeOrder: [DrawingKey] = []
    @ObservationIgnored private var decoding: Set<DrawingKey> = []
    @ObservationIgnored private var imageGenerations: [DrawingKey: Int] = [:]
    @ObservationIgnored private var unsavedImages: Set<DrawingKey> = []
    private static let decodedImageLimit = 6

    // MARK: Editing session

    private(set) var isEditing = false
    private(set) var editingPage = 0
    private(set) var activeLayerID: Int64?
    var presets: [AnnotationPreset] { didSet { PresetLibrary.save(presets) } }
    var tool: AnnotationTool { didSet { onToolChange() } }
    /// What the lasso last copied or cut, for pasting on any page.
    private static var clipboard: LiftedSelection?
    var lassoClipboard: LiftedSelection? {
        get { Self.clipboard }
        set { Self.clipboard = newValue }
    }
    var pencilOnly = false { didSet { onToolChange() } }
    var isRulerActive = false { didSet { onToolChange() } }
    var lassoShape = LassoShape(rawValue: UserDefaults.standard.string(forKey: "annotation.lassoShape") ?? "") ?? .freeform {
        didSet {
            UserDefaults.standard.set(lassoShape.rawValue, forKey: "annotation.lassoShape")
            onToolChange()
        }
    }
    var showsLayers = false
    var showsStampPanel = false
    var showsDiscardPrompt = false
    var hiddenLayerWarning = false
    var eraserWidth: CGFloat = {
        let stored = UserDefaults.standard.double(forKey: "annotation.eraserWidth")
        return stored > 0 ? stored : 20
    }() {
        didSet {
            UserDefaults.standard.set(Double(eraserWidth), forKey: "annotation.eraserWidth")
            onToolChange()
        }
    }
    var barAtBottom: Bool {
        didSet {
            UserDefaults.standard.set(barAtBottom, forKey: "annotation.barAtBottom")
            onSessionChange()
        }
    }
    var canUndo = false
    var canRedo = false

    @ObservationIgnored private var baseline: AnnotationSnapshot?
    @ObservationIgnored private var automaticLayerID: Int64?
    @ObservationIgnored private var nextDraftID: Int64 = -1
    @ObservationIgnored private var lastLayer: [Int: Int64] = [:]

    @ObservationIgnored var onError: (String) -> Void = { DebugLog.write($0) }
    @ObservationIgnored var onCommit: (AnnotationSnapshot) -> Void = { _ in }
    @ObservationIgnored var onContentChange: () -> Void = {}
    @ObservationIgnored var onSessionChange: () -> Void = {}
    @ObservationIgnored var onToolChange: () -> Void = {}
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var clearCanvas: () -> Void = {}
    @ObservationIgnored var reloadLiveDrawing: () -> Void = {}
    @ObservationIgnored var commitLiveEdits: () -> Bool = { true }

    init(scoreID: Int64, store: AnnotationStore) {
        self.scoreID = scoreID
        self.store = store
        barAtBottom = UserDefaults.standard.bool(forKey: "annotation.barAtBottom")
        let presets = PresetLibrary.load()
        self.presets = presets
        tool = presets.first(where: { $0.kind == .pen }).map { .preset($0.id) } ?? .eraser
        Task { [weak self] in
            do {
                let snapshot = try await store.load(scoreID: scoreID)
                guard let self, baseline == nil else { return }
                refresh(snapshot)
            } catch {
                guard let self, baseline == nil else { return }
                report(error)
            }
        }
    }

    /// A second tab may still be loading or showing the previous save.
    func refresh(_ snapshot: AnnotationSnapshot) {
        guard !isEditing, snapshot != baseline else { return }
        do {
            try restore(snapshot)
            marksChanged()
        } catch { report(error) }
    }

    private func restore(_ snapshot: AnnotationSnapshot) throws {
        let decoded = try snapshot.drawings.mapValues { try PKDrawing(data: $0) }
        accept(snapshot, drawings: decoded)
    }

    private func accept(_ snapshot: AnnotationSnapshot, drawings: [DrawingKey: PKDrawing]) {
        for key in Set(imageData.keys).union(decodedImages.keys)
            where unsavedImages.contains(key) || imageData[key] != snapshot.images[key] {
            invalidateImage(key)
        }
        baseline = snapshot
        self.drawings = drawings
        layers = snapshot.layers
        imageData = snapshot.images
        marks = snapshot.marks
        unsavedImages.removeAll()
        unsavedDrawings.removeAll()
        automaticLayerID = nil
        if !layers.contains(where: { $0.id == activeLayerID }) { activeLayerID = nil }
    }

    private func report(_ error: Error) {
        DebugLog.write("annotation error: \(error.localizedDescription)")
        onError(error.localizedDescription)
    }

    // MARK: Queries

    var scoreLayers: [AnnotationLayer] { layers.filter(\.isScoreLayer).sorted(by: AnnotationLayer.renderOrder) }

    func pageLayers(_ page: Int) -> [AnnotationLayer] {
        layers.filter { $0.page == page && !$0.isPDFLayer }.sorted(by: AnnotationLayer.renderOrder)
    }

    var pdfLayer: AnnotationLayer? { layers.first { $0.isPDFLayer && $0.page == editingPage } }
    var isEditingPDFLayer: Bool { activeLayer?.isPDFLayer == true }

    private func visibleLayers(on page: Int) -> [AnnotationLayer] {
        layers.filter { $0.isScoreLayer || $0.page == page }.sorted(by: AnnotationLayer.renderOrder)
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

    func content(of layer: AnnotationLayer, page: Int, includingLive: Bool = true) -> LayerContent {
        guard let id = layer.id else { return LayerContent(image: nil, drawing: nil, marks: []) }
        return LayerContent(
            image: includingLive ? image(layerID: id, page: page) : nil,
            drawing: includingLive ? drawings[DrawingKey(layerID: id, page: page)] : nil,
            // The editor owns active text, including its live box and handles.
            marks: marks(layerID: id, page: page).filter { includingLive || $0.kind != .text })
    }

    func overlayImage(frame: PageFrame, size: CGSize, scale: CGFloat, ink: InkLayer = .everything, editorShown: Bool = true) -> UIImage? {
        overlayImage(page: frame.physical, size: size, scale: scale, crop: frame.region, angle: frame.angle, ink: ink, editorShown: editorShown)
    }

    func overlayImage(
        page: Int, size: CGSize, scale: CGFloat, crop: CGRect = PageCrop.full, angle: Double = 0, ink: InkLayer = .everything,
        editorShown: Bool = true
    ) -> UIImage? {
        let ordered = visibleLayers(on: page)
        let contents = ordered.filter(\.isVisible).map { layer in
            let isLive = editorShown && isEditing && page == editingPage && layer.id == activeLayerID
            return content(of: layer, page: page, includingLive: !isLive)
        }
        return AnnotationRenderer.image(of: contents, size: size, scale: scale, crop: crop, angle: angle, ink: ink)
    }

    func hasAnnotations(on page: Int) -> Bool {
        visibleLayers(on: page).contains { layer in
            guard let id = layer.id else { return false }
            return hasImage(layerID: id, page: page) || !drawing(layerID: id, page: page).strokes.isEmpty
                || !marks(layerID: id, page: page).isEmpty
        }
    }

    // MARK: Session

    func beginEditing(page: Int) {
        guard !isEditing else { return }
        do {
            let latest = try store.loadCurrent(scoreID: scoreID)
            if latest != baseline { try restore(latest) }
        } catch { report(error); return }
        presets = PresetLibrary.load()
        tool = .onEntry(presets: presets.map { ($0.id, $0.kind.rawValue) })
        pencilOnly = UserDefaults.standard.bool(forKey: SettingsKeys.preventFingerDrawing)
        isEditing = true
        prepare(page: page)
        onSessionChange()
    }

    /// Finish the old page before a turn replaces its canvas. A failed save must
    /// leave the page, the live drawing and its undo stack available for retry.
    func moveEditing(to page: Int) -> Bool {
        guard isEditing, page != editingPage else { return true }
        guard save() else { return false }
        prepare(page: page)
        return true
    }

    func needsDiscardConfirmation() -> Bool {
        guard commitLiveEdits() else { return true }
        do {
            return try draft() != baseline
        } catch {
            return true
        }
    }

    @discardableResult
    func finishEditing(saving: Bool) -> Bool {
        guard isEditing else { return true }
        if saving {
            guard save() else { return false }
        } else {
            _ = commitLiveEdits()
            do {
                if let baseline { try restore(baseline) }
            } catch { report(error); return false }
        }
        tool.remember()
        isEditing = false
        showsLayers = false
        showsStampPanel = false
        showsDiscardPrompt = false
        hiddenLayerWarning = false
        isRulerActive = false
        undoManager?.removeAllActions()
        onSessionChange()
        marksChanged()
        return true
    }

    private func save() -> Bool {
        guard commitLiveEdits() else { return false }
        guard let baseline else { return false }
        do {
            let edited = try draft()
            let result = try store.commit(scoreID: scoreID, replacing: baseline, with: edited)
            var savedDrawings = [DrawingKey: PKDrawing]()
            for (key, drawing) in drawings where edited.drawings[key] != nil {
                let id = result.layerIDs[key.layerID] ?? key.layerID
                savedDrawings[DrawingKey(layerID: id, page: key.page)] = drawing
            }
            if let id = activeLayerID { activeLayerID = result.layerIDs[id] ?? id }
            accept(result.snapshot, drawings: savedDrawings)
            lastLayer[editingPage] = activeLayerID
            undoManager?.removeAllActions()
            onCommit(result.snapshot)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Stage changes without mutating the checkpoint. Nothing reaches the database
    /// until the drawing, raster and text changes can all be written together.
    private func draft() throws -> AnnotationSnapshot {
        guard let baseline else { throw AnnotationStore.CommitError.invalid }
        var ink = baseline.drawings.filter { drawings[$0.key] != nil }
        for key in unsavedDrawings {
            if let drawing = drawings[key], !drawing.strokes.isEmpty {
                ink[key] = drawing.dataRepresentation()
            } else {
                ink[key] = nil
            }
        }
        var images = imageData
        for key in unsavedImages {
            guard let image = decodedImages[key], !RasterImage.isTransparent(image) else {
                images[key] = nil
                continue
            }
            guard let data = RasterImage.encodePNG(image) else { throw CocoaError(.fileWriteUnknown) }
            images[key] = data
        }
        let included = layers.filter { layer in
            guard let id = layer.id, id == automaticLayerID || (layer.isPDFLayer && id < 0 && layer.isVisible) else { return true }
            let key = DrawingKey(layerID: id, page: editingPage)
            return ink[key] != nil || images[key] != nil || marks.contains(where: { $0.layerID == id })
        }
        return AnnotationSnapshot(layers: included, drawings: ink, images: images, marks: marks)
    }

    private func prepare(page: Int) {
        editingPage = page
        let pageLayer: AnnotationLayer
        if let first = pageLayers(page).first {
            pageLayer = first
        } else {
            pageLayer = insertLayer(page: page, name: "Layer 1")
            automaticLayerID = pageLayer.id
        }
        if let active = activeLayer, active.isScoreLayer || active.page == page { return }
        if let id = lastLayer[page], layers.contains(where: { $0.id == id && ($0.page == page || $0.isScoreLayer) }) {
            activeLayerID = id
        } else {
            activeLayerID = pageLayer.id
        }
    }

    /// Local IDs stay unique across undo and redo until SQLite assigns permanent ones.
    private func draftID() -> Int64 {
        defer { nextDraftID -= 1 }
        return nextDraftID
    }

    // MARK: Drawing updates from the editor

    func setDrawing(_ drawing: PKDrawing, layerID: Int64, page: Int) {
        let key = DrawingKey(layerID: layerID, page: page)
        drawings[key] = drawing
        unsavedDrawings.insert(key)
        contentRevision += 1
    }

    func clearActiveLayer() {
        guard let layerID = activeLayerID else { return }
        clearCanvas()
        for mark in marks(layerID: layerID, page: editingPage) { deleteMark(mark) }
        let key = DrawingKey(layerID: layerID, page: editingPage)
        if hasImage(key) { replaceImage(nil, key: key) }
    }

    // MARK: Raster images

    func hasImage(layerID: Int64, page: Int) -> Bool { hasImage(DrawingKey(layerID: layerID, page: page)) }

    private func hasImage(_ key: DrawingKey) -> Bool { imageData[key] != nil || decodedImages[key] != nil }

    /// The decoded image when it is cached; otherwise decoding starts off the main thread and
    /// `onContentChange` fires once it is ready.
    func image(layerID: Int64, page: Int) -> CGImage? {
        let key = DrawingKey(layerID: layerID, page: page)
        if let image = decodedImages[key] {
            touch(key)
            return image
        }
        if let data = imageData[key], !decoding.contains(key) { startDecoding(data, key: key) }
        return nil
    }

    /// Decodes on the calling thread if needed, for edits that cannot wait.
    func decodedImage(layerID: Int64, page: Int) -> CGImage? {
        decodedImage(DrawingKey(layerID: layerID, page: page))
    }

    private func decodedImage(_ key: DrawingKey) -> CGImage? {
        if let image = decodedImages[key] {
            touch(key)
            return image
        }
        guard let data = imageData[key], let image = RasterImage.decode(data) else { return nil }
        cache(image, key: key)
        return image
    }

    private func startDecoding(_ data: Data, key: DrawingKey) {
        decoding.insert(key)
        let generation = imageGenerations[key, default: 0]
        Task { [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { RasterImage.decode(data) }.value
            guard let self else { return }
            decoding.remove(key)
            guard let decoded, imageGenerations[key, default: 0] == generation, decodedImages[key] == nil else { return }
            cache(decoded, key: key)
            contentRevision += 1
            onContentChange()
        }
    }

    private func touch(_ key: DrawingKey) {
        decodeOrder.removeAll { $0 == key }
        decodeOrder.append(key)
    }

    /// Keeps only the most recently used decoded images, except edits that are not yet saved.
    private func cache(_ image: CGImage, key: DrawingKey) {
        decodedImages[key] = image
        touch(key)
        let evictable = decodeOrder.filter { !unsavedImages.contains($0) }
        for stale in evictable.dropLast(Self.decodedImageLimit) {
            decodedImages.removeValue(forKey: stale)
            decodeOrder.removeAll { $0 == stale }
        }
    }

    private func invalidateImage(_ key: DrawingKey) {
        imageGenerations[key, default: 0] += 1
        decodedImages.removeValue(forKey: key)
        decodeOrder.removeAll { $0 == key }
    }

    private func storeImage(_ image: CGImage?, key: DrawingKey) {
        if let image {
            imageGenerations[key, default: 0] += 1
            decodedImages[key] = image
            touch(key)
        } else {
            invalidateImage(key)
            imageData[key] = nil
        }
        unsavedImages.insert(key)
        contentRevision += 1
    }

    /// Applies `edit` to the layer's image in its pixel space. Only pixels inside `region` change,
    /// and undo restores exactly that region. Returns the edited image.
    @discardableResult
    func editImage(layerID: Int64, page: Int, region: CGRect, creatingIfMissing size: CGSize? = nil,
                   edit: (CGContext) -> Void) -> CGImage? {
        let key = DrawingKey(layerID: layerID, page: page)
        var original = decodedImage(key)
        if original == nil, !hasImage(key), let size {
            original = RasterImage.context(width: Int(size.width.rounded()), height: Int(size.height.rounded()))?.makeImage()
        }
        guard let base = original, let region = RasterImage.pixelRect(region, in: base),
              let before = RasterImage.patch(of: base, in: region),
              let edited = RasterImage.edited(base, { context in
                  context.clip(to: region)
                  edit(context)
              })
        else { return nil }
        storeImage(edited, key: key)
        let size = CGSize(width: base.width, height: base.height)
        registerUndo { $0.restorePatch(before, at: region, size: size, key: key) }
        return edited
    }

    private func restorePatch(_ patch: CGImage, at region: CGRect, size: CGSize, key: DrawingKey) {
        guard let base = decodedImage(key) ?? RasterImage.context(width: Int(size.width), height: Int(size.height))?.makeImage(),
              let current = RasterImage.patch(of: base, in: region),
              let restored = RasterImage.pasting(patch, into: base, at: region)
        else { return }
        storeImage(restored, key: key)
        registerUndo { $0.restorePatch(current, at: region, size: size, key: key) }
        onContentChange()
    }

    private func replaceImage(_ image: CGImage?, key: DrawingKey) {
        let previous = decodedImage(key)
        storeImage(image, key: key)
        registerUndo { $0.replaceImage(previous, key: key) }
        onContentChange()
    }

    // MARK: Marks

    @discardableResult
    func addMark(kind: AnnotationMark.Kind, content: String, at point: CGPoint, size: Double,
                 colour: RGBA, tinted: Bool? = nil) -> AnnotationMark? {
        guard let layerID = activeLayerID, activeLayer?.isVisible == true else { return nil }
        let text = kind == .text
        let mark = AnnotationMark(
            id: draftID(), layerID: layerID, page: editingPage, kind: kind, content: content,
            x: point.x, y: text ? point.y - AnnotationTextLayout.handleY : point.y, size: size, colour: colour.hex,
            fontFamily: text ? TextStyleDefaults.family : TextFont.defaultFamily,
            fontStyle: text ? TextStyleDefaults.style : TextFont.defaultStyle,
            tinted: tinted, textWidth: text ? AnnotationTextLayout.defaultWidth : nil)
        restoreMark(mark)
        return mark
    }

    /// A drag, keystroke or format change may arrive after an undo or a layer
    /// switch. Only replace the exact version that produced the edit.
    @discardableResult
    func editText(_ mark: AnnotationMark, replacingWith updated: AnnotationMark) -> Bool {
        guard mark.kind == .text, updated.kind == .text, updated.id == mark.id,
              updated.layerID == mark.layerID, updated.page == mark.page,
              let index = marks.firstIndex(of: mark) else { return false }
        guard mark != updated else { return true }
        marks[index] = updated
        registerUndo { $0.editText(updated, replacingWith: mark) }
        marksChanged()
        return true
    }

    /// Moves a mark without persisting, for a drag in progress.
    func previewMove(_ mark: AnnotationMark, to point: CGPoint) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        marks[index].x = point.x
        marks[index].y = point.y
        marksChanged()
    }

    func moveMark(_ mark: AnnotationMark, from origin: CGPoint, to point: CGPoint) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        marks[index].x = point.x
        marks[index].y = point.y
        registerUndo { $0.moveMark(mark, from: point, to: origin) }
        marksChanged()
    }

    func restyleMark(_ mark: AnnotationMark, size: Double, colour: RGBA, family: String, style: String) {
        var updated = mark
        updated.size = size
        updated.colour = colour.hex
        updated.fontFamily = family
        updated.fontStyle = style
        editText(mark, replacingWith: updated)
    }

    func assignText(_ mark: AnnotationMark, to layer: AnnotationLayer?) {
        guard mark.kind == .text, mark.page == editingPage, mark.layerID == activeLayerID,
              marks.contains(mark), let id = (layer ?? ensurePDFLayer()).id else { return }
        assign(mark, to: id)
    }

    private func assign(_ mark: AnnotationMark, to layerID: Int64) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }),
              layers.contains(where: { $0.id == layerID && ($0.isScoreLayer || $0.page == mark.page) }) else { return }
        let previous = marks[index].layerID
        guard previous != layerID else { return }
        marks[index].layerID = layerID
        registerUndo { $0.assign(mark, to: previous) }
        marksChanged()
    }

    func deleteMark(_ mark: AnnotationMark) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        let removed = marks.remove(at: index)
        registerUndo { $0.restoreMark(removed, at: index) }
        marksChanged()
    }

    private func restoreMark(_ mark: AnnotationMark, at index: Int? = nil) {
        guard layers.contains(where: { $0.id == mark.layerID }) else { return }
        marks.insert(mark, at: min(index ?? marks.count, marks.count))
        registerUndo { $0.deleteMark(mark) }
        marksChanged()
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

    private func insertLayer(page: Int?, name: String, isPDFLayer: Bool = false) -> AnnotationLayer {
        let siblings = page.map(pageLayers) ?? scoreLayers
        let layer = AnnotationLayer(
            id: draftID(), scoreID: scoreID, page: page, name: name,
            position: isPDFLayer ? 0 : (siblings.map(\.position).max() ?? -1) + 1, isVisible: true,
            createdAt: Date(), isPDFLayer: isPDFLayer)
        layers.append(layer)
        return layer
    }

    private func nextName(page: Int?) -> String {
        let siblings = page.map(pageLayers) ?? scoreLayers
        let prefix = page == nil ? "Score Layer" : "Layer"
        var number = siblings.count + 1
        while siblings.contains(where: { $0.name == "\(prefix) \(number)" }) { number += 1 }
        return "\(prefix) \(number)"
    }

    func addLayer(scoreWide: Bool) {
        let page = scoreWide ? nil : editingPage
        if !scoreWide { automaticLayerID = nil }
        select(insertLayer(page: page, name: nextName(page: page)))
    }

    /// The PDF row owns edits to this page. The music itself remains visible.
    func selectPDFLayer() { select(ensurePDFLayer()) }
    func togglePDFVisibility() { toggleVisibility(ensurePDFLayer()) }

    private func ensurePDFLayer() -> AnnotationLayer {
        pdfLayer ?? insertLayer(page: editingPage, name: "PDF", isPDFLayer: true)
    }

    func select(_ layer: AnnotationLayer) {
        guard layer.id != activeLayerID, commitLiveEdits() else { return }
        activeLayerID = layer.id
        onSessionChange()
        onContentChange()
    }

    func rename(_ layer: AnnotationLayer, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != layer.name, let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        layers[index].name = trimmed
        if automaticLayerID == layer.id { automaticLayerID = nil }
        contentRevision += 1
    }

    func toggleVisibility(_ layer: AnnotationLayer) {
        guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { return }
        guard commitLiveEdits() else { return }
        layers[index].isVisible.toggle()
        if automaticLayerID == layer.id { automaticLayerID = nil }
        marksChanged()
    }

    @Observable
    fileprivate final class LayerClipboard {
        var content: LayerContent?
    }
    private static let layerClipboard = LayerClipboard()
    var canPasteLayer: Bool { Self.layerClipboard.content != nil }

    private func currentContents(_ key: DrawingKey) -> LayerContent? {
        let image = decodedImage(key)
        guard image != nil || !hasImage(key) else { return nil }
        return LayerContent(image: image, drawing: drawings[key], marks: marks(layerID: key.layerID, page: key.page))
    }

    func copyLayer(_ layer: AnnotationLayer) {
        guard let id = layer.id else { return }
        guard commitLiveEdits() else { return }
        Self.layerClipboard.content = currentContents(DrawingKey(layerID: id, page: editingPage))
    }

    func pasteLayer(_ layer: AnnotationLayer, replacing: Bool) {
        guard let id = layer.id, let pasted = Self.layerClipboard.content else { return }
        guard commitLiveEdits() else { return }
        let key = DrawingKey(layerID: id, page: editingPage)
        guard let existing = currentContents(key) else { return }
        let addition = copied(pasted, to: key)
        guard let result = replacing ? addition : overlaid(addition, on: existing) else { return }
        replaceContent(result, at: key)
    }

    private func copied(_ contents: LayerContent, to key: DrawingKey) -> LayerContent {
        var copy = contents
        for index in copy.marks.indices {
            copy.marks[index].id = draftID()
            copy.marks[index].layerID = key.layerID
            copy.marks[index].page = key.page
        }
        return copy
    }

    private func overlaid(_ contents: LayerContent, on base: LayerContent) -> LayerContent? {
        var result = contents
        result.marks = base.marks + contents.marks
        result.drawing = PKDrawing(strokes: (base.drawing?.strokes ?? []) + (contents.drawing?.strokes ?? []))
        if let image = base.image, let overlay = contents.image {
            guard let merged = RasterImage.edited(image, { context in
                context.drawUpright(overlay, in: AnnotationRenderer.imageRect(overlay, width: CGFloat(image.width)))
            }) else { return nil }
            result.image = merged
        } else if contents.image == nil {
            result.image = base.image
        }
        return result
    }

    func clearLayer(_ layer: AnnotationLayer) {
        guard let id = layer.id else { return }
        guard commitLiveEdits() else { return }
        replaceContent(LayerContent(image: nil, drawing: nil, marks: []),
                       at: DrawingKey(layerID: id, page: editingPage))
    }

    private func replaceContent(_ contents: LayerContent, at key: DrawingKey, undoable: Bool = true) {
        guard layers.contains(where: { $0.id == key.layerID }) else { return }
        if undoable {
            guard let previous = currentContents(key) else { return }
            registerUndo { $0.replaceContent(previous, at: key) }
        }
        marks.removeAll { $0.layerID == key.layerID && $0.page == key.page }
        marks.append(contentsOf: contents.marks)
        drawings[key] = contents.drawing
        unsavedDrawings.insert(key)
        storeImage(contents.image, key: key)
        if activeLayerID == key.layerID && editingPage == key.page { reloadLiveDrawing() }
        marksChanged()
    }

    func duplicate(_ layer: AnnotationLayer) {
        guard let sourceID = layer.id, let page = layer.page else { return }
        guard commitLiveEdits() else { return }
        guard let content = currentContents(DrawingKey(layerID: sourceID, page: page)) else { return }
        automaticLayerID = nil
        let copy = insertLayer(page: page, name: nextName(page: page))
        guard let copyID = copy.id else { return }
        let target = DrawingKey(layerID: copyID, page: page)
        replaceContent(copied(content, to: target), at: target, undoable: false)
        select(copy)
    }

    func merge(_ layer: AnnotationLayer) {
        guard let id = layer.id, let page = layer.page else { return }
        let ordered = pageLayers(page)
        guard let index = ordered.firstIndex(where: { $0.id == id }), index > 0,
              let previous = ordered[index - 1].id else { return }
        guard commitLiveEdits() else { return }
        let key = DrawingKey(layerID: previous, page: page)
        guard let base = currentContents(key), var top = currentContents(DrawingKey(layerID: id, page: page)) else { return }
        for index in top.marks.indices { top.marks[index].layerID = previous }
        guard let merged = overlaid(top, on: base) else { return }
        removeLayer(id: id)
        activeLayerID = previous
        replaceContent(merged, at: key, undoable: false)
        onSessionChange()
    }

    func delete(_ layer: AnnotationLayer) {
        guard let id = layer.id else { return }
        guard commitLiveEdits() else { return }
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
        for (position, layer) in ordered.enumerated() {
            guard let index = layers.firstIndex(where: { $0.id == layer.id }) else { continue }
            layers[index].position = position
        }
        marksChanged()
    }

    private func removeLayer(id: Int64) {
        undoManager?.removeAllActions()
        layers.removeAll { $0.id == id }
        marks.removeAll { $0.layerID == id }
        for key in drawings.keys where key.layerID == id {
            drawings.removeValue(forKey: key)
        }
        for key in Set(imageData.keys).union(decodedImages.keys) where key.layerID == id {
            invalidateImage(key)
            imageData.removeValue(forKey: key)
        }
        unsavedDrawings = unsavedDrawings.filter { $0.layerID != id }
        unsavedImages = unsavedImages.filter { $0.layerID != id }
    }

    // MARK: Presets

    func addPreset() {
        let base = selectedPreset ?? AnnotationPreset(kind: .pen, colour: .black, width: 1.5)
        var preset = base
        preset.id = UUID()
        presets.append(preset)
        tool = .preset(preset.id)
    }

    func duplicate(_ preset: AnnotationPreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        var copy = preset
        copy.id = UUID()
        presets.insert(copy, at: index + 1)
        tool = .preset(copy.id)
    }

    func update(_ preset: AnnotationPreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[index] = preset
        onToolChange()
    }

    /// Long-press drag in the preset row drops the dragged preset into the target's slot.
    func movePreset(_ id: UUID, onto target: UUID) {
        guard id != target, let from = presets.firstIndex(where: { $0.id == id }),
              let to = presets.firstIndex(where: { $0.id == target }) else { return }
        presets.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    func remove(_ preset: AnnotationPreset) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == preset.id }
        if case .preset(let id) = tool, id == preset.id, let first = presets.first { tool = .preset(first.id) }
    }
}

#if VOLTI_REMOTE
extension AnnotationModel {
    func addImageLayer(page: Int, png: Data) -> AnnotationLayer? {
        guard baseline != nil else { return nil }
        let layer = insertLayer(page: page, name: nextName(page: page))
        guard let id = layer.id else { return nil }
        imageData[DrawingKey(layerID: id, page: page)] = png
        if !isEditing {
            guard save() else { return nil }
            return pageLayers(page).last
        }
        onSessionChange()
        marksChanged()
        return layer
    }
}
#endif
