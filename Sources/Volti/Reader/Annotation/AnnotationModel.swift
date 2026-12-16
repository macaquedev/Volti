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

    @ObservationIgnored private var sessionDrawings: [DrawingKey: PKDrawing] = [:]
    @ObservationIgnored private var sessionMarks: [AnnotationMark] = []
    @ObservationIgnored private var sessionTouchedDrawings: Set<DrawingKey> = []
    @ObservationIgnored private var sessionImageData: [DrawingKey: Data] = [:]
    @ObservationIgnored private var sessionTouchedImages: Set<DrawingKey> = []
    @ObservationIgnored private var sessionTouchedMarkPages: Set<Int> = []
    @ObservationIgnored private var autoCreatedLayerIDs: Set<Int64> = []
    @ObservationIgnored nonisolated(unsafe) private var backgroundObserver: NSObjectProtocol?

    @ObservationIgnored var onContentChange: () -> Void = {}
    @ObservationIgnored var onSessionChange: () -> Void = {}
    @ObservationIgnored var onToolChange: () -> Void = {}
    @ObservationIgnored var onEditingChange: (Bool) -> Void = { _ in }
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var clearCanvas: () -> Void = {}
    @ObservationIgnored var reloadLiveDrawing: () -> Void = {}
    @ObservationIgnored var commitLiveEdits: () -> Void = {}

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
        imageData = snapshot.images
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

    func content(of layer: AnnotationLayer, page: Int, includingLive: Bool = true) -> LayerContent {
        guard let id = layer.id else { return LayerContent(image: nil, drawing: nil, marks: []) }
        return LayerContent(
            image: includingLive ? image(layerID: id, page: page) : nil,
            drawing: includingLive ? drawings[DrawingKey(layerID: id, page: page)] : nil,
            marks: marks(layerID: id, page: page))
    }

    func overlayImage(frame: PageFrame, size: CGSize, scale: CGFloat, ink: InkLayer = .everything, editorShown: Bool = true) -> UIImage? {
        overlayImage(page: frame.physical, size: size, scale: scale, crop: frame.region, angle: frame.angle, ink: ink, editorShown: editorShown)
    }

    func overlayImage(
        page: Int, size: CGSize, scale: CGFloat, crop: CGRect = PageCrop.full, angle: Double = 0, ink: InkLayer = .everything,
        editorShown: Bool = true
    ) -> UIImage? {
        let ordered = scoreLayers + pageLayers(page)
        let contents = ordered.filter(\.isVisible).map { layer in
            let isLive = editorShown && isEditing && page == editingPage && layer.id == activeLayerID
            return content(of: layer, page: page, includingLive: !isLive)
        }
        return AnnotationRenderer.image(of: contents, size: size, scale: scale, background: ink == .highlighterOnly || !hidesPDF ? nil : Theme.page.paperUIColor, crop: crop, angle: angle, ink: ink)
    }

    func hasAnnotations(on page: Int) -> Bool {
        (scoreLayers + pageLayers(page)).contains { layer in
            guard let id = layer.id else { return false }
            return hasImage(layerID: id, page: page) || !drawing(layerID: id, page: page).strokes.isEmpty
                || !marks(layerID: id, page: page).isEmpty
        }
    }

    // MARK: Session

    func beginEditing(page: Int) {
        guard !isEditing else { return }
        presets = PresetLibrary.load()
        tool = .onEntry(presets: presets.map { ($0.id, $0.kind.rawValue) })
        pencilOnly = UserDefaults.standard.bool(forKey: SettingsKeys.preventFingerDrawing)
        sessionDrawings = drawings
        sessionMarks = marks
        sessionTouchedDrawings = []
        sessionImageData = imageData
        sessionTouchedImages = []
        sessionTouchedMarkPages = []
        isEditing = true
        onEditingChange(true)
        prepare(page: page)
        onSessionChange()
    }

    /// forScore's arrows save the page they leave, so a later cancel only discards what came after.
    private func saveSessionBaseline() {
        sessionDrawings = drawings
        sessionMarks = marks
        sessionImageData = imageData
        sessionTouchedDrawings = []
        sessionTouchedImages = []
        sessionTouchedMarkPages = []
        undoManager?.removeAllActions()
    }

    func moveEditing(to page: Int) {
        guard isEditing, page != editingPage else { return }
        persistDrawings()
        saveSessionBaseline()
        discardEmptyAutoLayers()
        prepare(page: page)
        onSessionChange()
        onContentChange()
    }

    /// True only when the content now differs from how it was on entry, so undoing every edit counts as clean.
    var hasSessionEdits: Bool {
        sessionTouchedDrawings.contains { Self.inkData(drawings[$0]) != Self.inkData(sessionDrawings[$0]) }
            || sessionTouchedImages.contains { imageData[$0] != sessionImageData[$0] }
            || sessionTouchedMarkPages.contains { Self.markShapes(marks, page: $0) != Self.markShapes(sessionMarks, page: $0) }
    }

    private static func inkData(_ drawing: PKDrawing?) -> Data? {
        guard let drawing, !drawing.strokes.isEmpty else { return nil }
        return drawing.dataRepresentation()
    }

    private static func markShapes(_ marks: [AnnotationMark], page: Int) -> Set<AnnotationMark> {
        Set(marks.filter { $0.page == page }.map { mark in
            var shape = mark
            shape.id = nil
            return shape
        })
    }

    func finishEditing(saving: Bool) {
        guard isEditing else { return }
        tool.remember()
        if saving { persistDrawings() } else { revertSession() }
        discardEmptyAutoLayers()
        isEditing = false
        onEditingChange(false)
        showsLayers = false
        showsStampPanel = false
        isRulerActive = false
        undoManager?.removeAllActions()
        onSessionChange()
        onContentChange()
        contentRevision += 1
    }

    func persistDrawings() {
        commitLiveEdits()
        persistImages()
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
        commitLiveEdits()
        for key in sessionTouchedImages where liveIDs.contains(key.layerID) {
            invalidateImage(key)
            unsavedImages.remove(key)
            imageData[key] = sessionImageData[key]
            do { try store.saveImage(sessionImageData[key], key: key) } catch { report(error) }
        }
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
                && !hasImage(layerID: id, page: page)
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
        sessionTouchedImages.insert(key)
        autoCreatedLayerIDs.remove(key.layerID)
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

    /// Fully transparent images are deleted rather than stored.
    private func persistImages() {
        for key in unsavedImages {
            guard let image = decodedImages[key], !RasterImage.isTransparent(image) else {
                invalidateImage(key)
                imageData[key] = nil
                do { try store.saveImage(nil, key: key) } catch { report(error) }
                continue
            }
            guard let data = RasterImage.encodePNG(image) else {
                DebugLog.write("annotation error: could not encode image for layer \(key.layerID) page \(key.page)")
                continue
            }
            imageData[key] = data
            do { try store.saveImage(data, key: key) } catch { report(error) }
        }
        unsavedImages.removeAll()
    }

    // MARK: Marks

    func addMark(kind: AnnotationMark.Kind, content: String, at point: CGPoint, size: Double, colour: RGBA, tinted: Bool? = nil) {
        guard let layerID = activeLayerID else { return }
        let mark = AnnotationMark(
            id: nil, layerID: layerID, page: editingPage, kind: kind, content: content,
            x: point.x, y: point.y, size: size, colour: colour.hex,
            fontFamily: kind == .text ? TextStyleDefaults.family : TextFont.defaultFamily,
            fontStyle: kind == .text ? TextStyleDefaults.style : TextFont.defaultStyle,
            tinted: tinted)
        do {
            let inserted = try store.insert(mark)
            marks.append(inserted)
            autoCreatedLayerIDs.remove(layerID)
            sessionTouchedMarkPages.insert(editingPage)
            registerUndo { $0.deleteMark(inserted) }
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
        do { try store.update(marks[index]) } catch { report(error) }
        sessionTouchedMarkPages.insert(mark.page)
        registerUndo { $0.moveMark(mark, from: point, to: origin) }
        marksChanged()
    }

    func restyleMark(_ mark: AnnotationMark, size: Double, colour: RGBA, family: String, style: String) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        let previous = marks[index]
        marks[index].size = size
        marks[index].colour = colour.hex
        marks[index].fontFamily = family
        marks[index].fontStyle = style
        do { try store.update(marks[index]) } catch { report(error) }
        sessionTouchedMarkPages.insert(mark.page)
        registerUndo {
            $0.restyleMark(previous, size: previous.size, colour: RGBA(hex: previous.colour), family: previous.fontFamily, style: previous.fontStyle)
        }
        marksChanged()
    }

    func assign(_ mark: AnnotationMark, to layerID: Int64) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }),
              layers.contains(where: { $0.id == layerID && ($0.isScoreLayer || $0.page == mark.page) }) else { return }
        let previous = marks[index].layerID
        guard previous != layerID else { return }
        var updated = marks[index]
        updated.layerID = layerID
        do { try store.update(updated) } catch { report(error); return }
        marks[index] = updated
        sessionTouchedMarkPages.insert(mark.page)
        registerUndo { $0.assign(mark, to: previous) }
        marksChanged()
    }

    func deleteMark(_ mark: AnnotationMark) {
        guard let id = mark.id else { return }
        do { try store.deleteMark(id: id) } catch { report(error) }
        marks.removeAll { $0.id == id }
        sessionTouchedMarkPages.insert(mark.page)
        registerUndo { $0.restoreMark(mark) }
        marksChanged()
    }

    private func restoreMark(_ mark: AnnotationMark) {
        do {
            let inserted = try store.insert(AnnotationMark(
                id: nil, layerID: mark.layerID, page: mark.page, kind: mark.kind, content: mark.content,
                x: mark.x, y: mark.y, size: mark.size, colour: mark.colour,
                fontFamily: mark.fontFamily, fontStyle: mark.fontStyle, tinted: mark.tinted))
            marks.append(inserted)
            registerUndo { $0.deleteMark(inserted) }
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
        commitLiveEdits()
        Self.layerClipboard.content = currentContents(DrawingKey(layerID: id, page: editingPage))
    }

    func pasteLayer(_ layer: AnnotationLayer, replacing: Bool) {
        guard let id = layer.id, var pasted = Self.layerClipboard.content else { return }
        let key = DrawingKey(layerID: id, page: editingPage)
        commitLiveEdits()
        for index in pasted.marks.indices { pasted.marks[index].id = nil }
        if !replacing {
            guard let existing = currentContents(key) else { return }
            pasted.marks = existing.marks + pasted.marks
            pasted.drawing = PKDrawing(strokes: (existing.drawing?.strokes ?? []) + (pasted.drawing?.strokes ?? []))
            if let base = existing.image, let overlay = pasted.image {
                guard let merged = RasterImage.edited(base, { context in
                    context.drawUpright(overlay, in: AnnotationRenderer.imageRect(overlay, width: CGFloat(base.width)))
                }) else { return }
                pasted.image = merged
            } else if pasted.image == nil {
                pasted.image = existing.image
            }
        }
        replaceContent(pasted, at: key)
    }

    func clearLayer(_ layer: AnnotationLayer) {
        guard let id = layer.id else { return }
        commitLiveEdits()
        replaceContent(LayerContent(image: nil, drawing: nil, marks: []),
                       at: DrawingKey(layerID: id, page: editingPage))
    }

    private func replaceContent(_ contents: LayerContent, at key: DrawingKey) {
        guard layers.contains(where: { $0.id == key.layerID }), let previous = currentContents(key) else { return }
        let png = contents.image.flatMap(RasterImage.encodePNG)
        guard contents.image == nil || png != nil else { return }
        do {
            let inserted = try store.writeLayerPage(key, drawing: Self.inkData(contents.drawing),
                                                    image: png, marks: contents.marks)
            marks.removeAll { $0.layerID == key.layerID && $0.page == key.page }
            marks.append(contentsOf: inserted)
        } catch { report(error); return }
        sessionTouchedMarkPages.insert(key.page)
        sessionTouchedDrawings.insert(key)
        sessionTouchedImages.insert(key)
        unsavedImages.remove(key)
        unsavedDrawings.remove(key)
        drawings[key] = contents.drawing
        invalidateImage(key)
        imageData[key] = png
        if let image = contents.image { cache(image, key: key) }
        if activeLayerID == key.layerID && editingPage == key.page { reloadLiveDrawing() }
        registerUndo { $0.replaceContent(previous, at: key) }
        marksChanged()
    }

    func duplicate(_ layer: AnnotationLayer) {
        guard let sourceID = layer.id else { return }
        persistDrawings()
        guard let copy = insertLayer(page: layer.page, name: "\(layer.name) Copy"), let copyID = copy.id else { return }
        var pages: Set<Int> = layer.page.map { [$0] } ?? []
        if layer.isScoreLayer {
            pages.formUnion(drawings.keys.filter { $0.layerID == sourceID }.map(\.page))
            pages.formUnion(imageData.keys.filter { $0.layerID == sourceID }.map(\.page))
            pages.formUnion(marks.filter { $0.layerID == sourceID }.map(\.page))
        }
        for page in pages {
            if let data = imageData[DrawingKey(layerID: sourceID, page: page)] {
                let key = DrawingKey(layerID: copyID, page: page)
                imageData[key] = data
                do { try store.saveImage(data, key: key) } catch { report(error) }
            }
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
            if let data = imageData.removeValue(forKey: source) {
                let decoded = decodedImages[source]
                invalidateImage(source)
                imageData[target] = data
                if let decoded { cache(decoded, key: target) }
                do { try store.moveImage(from: source, to: target) } catch { report(error) }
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
        for key in Set(imageData.keys).union(decodedImages.keys) where key.layerID == id {
            invalidateImage(key)
            imageData.removeValue(forKey: key)
            unsavedImages.remove(key)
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
        for key in Set(imageData.keys).union(decodedImages.keys) { invalidateImage(key) }
        imageData = [:]
        unsavedImages = []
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
        guard let layer = insertLayer(page: page, name: nextName(page: page)), let id = layer.id else { return nil }
        let key = DrawingKey(layerID: id, page: page)
        imageData[key] = png
        sessionImageData[key] = png
        do { try store.saveImage(png, key: key) } catch { report(error) }
        onSessionChange()
        marksChanged()
        return layer
    }
}
#endif
