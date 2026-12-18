// check-annotation appends the production layer operations. Linux has no
// UndoManager. Keep event-owned and manually opened groups distinct so a
// caller cannot close the run loop's group to force another undo step.
import Foundation

@MainActor
final class History {
    private typealias Group = [@MainActor () -> Void]
    private enum Mode { case editing, undoing, redoing }
    private var mode = Mode.editing
    private var undoStack: [Group] = [], redoStack: [Group] = []
    private var groups: [Group] = []
    private var eventOpen = false
    var groupingLevel: Int { groups.count }
    var undoCount: Int { undoStack.count }
    var redoCount: Int { redoStack.count }
    var groupsByEvent = true {
        willSet { precondition(groups.isEmpty, "Changed grouping inside a caller-owned group") }
    }

    private func prepareEvent() {
        if groups.isEmpty && groupsByEvent {
            eventOpen = true
            groups.append([])
        }
    }

    func registerUndo<T>(withTarget target: T, handler: @escaping (T) -> Void) {
        prepareEvent()
        precondition(!groups.isEmpty, "Missing explicit group with groupsByEvent off")
        groups[groups.count - 1].append { handler(target) }
    }

    func beginUndoGrouping() {
        prepareEvent()
        groups.append([])
    }

    func endUndoGrouping() {
        precondition(groupingLevel > (eventOpen ? 1 : 0), "Closed an automatic event group")
        let group = groups.removeLast()
        guard !group.isEmpty else { return }
        if !groups.isEmpty {
            groups[groups.count - 1] += group
        } else if mode == .undoing {
            redoStack.append(group)
        } else {
            undoStack.append(group)
            if mode == .editing { redoStack.removeAll() }
        }
    }

    func finishEvent() {
        if eventOpen {
            precondition(groupingLevel == 1)
            eventOpen = false
            endUndoGrouping()
        }
        precondition(groups.isEmpty, "Unbalanced manual group")
    }

    func undo() { replay(undoStack.removeLast(), as: .undoing) }
    func redo() { replay(redoStack.removeLast(), as: .redoing) }

    private func replay(_ group: Group, as direction: Mode) {
        precondition(groups.isEmpty && mode == .editing)
        mode = direction
        groups.append([]) // The manager gathers inverse registrations in one group.
        for action in group.reversed() { action() }
        precondition(groupingLevel == 1)
        endUndoGrouping()
        mode = .editing
    }
}

struct AnnotationLayer {
    let id: Int64?, page: Int?, position: Int
    var isVisible = true, isPDFLayer = false
}
struct AnnotationMark: Equatable {
    enum Kind { case text, stamp }
    var id: Int64?
    var layerID: Int64, page: Int, kind: Kind
    var content = "stock"
    var x = 0.0, y = 0.0, colour = "black"
}
struct PKDrawing: Equatable { var strokes: [Int] = [] }
typealias CGImage = UInt8
enum RasterImage { static func decode(_ data: Data) -> CGImage? { data.first } }

@MainActor
final class AnnotationModel {
    let activeLayerID: Int64? = 2, editingPage = 0
    var layers = [
        AnnotationLayer(id: 2, page: 0, position: 2),
        // A score layer precedes page layers even when its position is higher.
        AnnotationLayer(id: 1, page: nil, position: 9, isVisible: false),
        AnnotationLayer(id: 3, page: 0, position: 3),
        AnnotationLayer(id: 4, page: 1, position: 1)
    ]
    var undoManager: History? = History()
    var isEditing = true, hasErased = false
    var marks = [
        AnnotationMark(id: 1, layerID: 2, page: 0, kind: .text),
        AnnotationMark(id: 2, layerID: 1, page: 0, kind: .stamp),
        AnnotationMark(id: 3, layerID: 2, page: 0, kind: .stamp),
        AnnotationMark(id: 4, layerID: 1, page: 1, kind: .text)
    ]
    var drawings: [DrawingKey: PKDrawing] = [:], unsavedDrawings: Set<DrawingKey> = []
    var imageData: [DrawingKey: Data] = [:], decodedImages: [DrawingKey: CGImage] = [:]
    var imageGenerations: [DrawingKey: Int] = [:], decodeOrder: [DrawingKey] = []
    var decoding: Set<DrawingKey> = [], unsavedImages: Set<DrawingKey> = []
    static let decodedImageLimit = 1
    var contentRevision = 0, reloads = 0, errors = 0
    var nextDraftID: Int64 = -1
    var liveEditsAreSettled = { true }
    var commitLiveEdits = { true }
    func onContentChange() {}
    func onError(_ message: String) { errors += 1 }
    func reloadLiveDrawing() { reloads += 1 }
}

@main
enum AnnotationClearChecks {
    @MainActor static func checkStamps() {
        let model = AnnotationModel()
        let history = model.undoManager!
        let original = model.marks
        var green = original[2]
        green.colour = "green"
        model.placeStamps([green, original[0]], delta: CGPoint(x: 9, y: 11), copying: false, layerID: 2, page: 0)
        history.finishEvent()
        let moved = model.marks
        precondition(moved[2].x == 9 && moved[2].y == 11 && moved[2].colour == "green")
        precondition(moved[0] == original[0] && moved[2].id == original[2].id)
        history.undo()
        precondition(model.marks == original)
        history.redo()
        precondition(model.marks == moved)
        model.placeStamps([moved[2]], delta: CGPoint(x: 2, y: 3), copying: true, layerID: 4, page: 1)
        history.finishEvent()
        let copy = model.marks.last!
        precondition(copy.id != moved[2].id && copy.page == 1 && copy.layerID == 4)
        precondition(copy.x == 11 && copy.y == 14 && copy.colour == "green")
        history.undo()
        precondition(model.marks == moved)
        history.redo()
        precondition(model.marks == moved + [copy])
    }

    @MainActor static func main() {
        checkStamps()
        ReaderOverlayChecks.run()
        let blank = AnnotationModel()
        blank.marks = []
        blank.clearActiveLayer()
        blank.undoManager!.finishEvent()
        precondition(blank.hasErased && blank.undoManager!.undoCount == 0 && blank.reloads == 0)

        let erase = AnnotationModel()
        erase.didErase(on: 1, layerID: 2)
        erase.didErase(on: 0, layerID: 1)
        precondition(!erase.hasErased)
        erase.isEditing = false
        erase.didErase(on: 0, layerID: 2)
        precondition(!erase.hasErased)
        erase.isEditing = true
        erase.didErase(on: 0, layerID: 2)
        precondition(erase.hasErased)
        let scope = AnnotationModel()
        scope.layers[0].isPDFLayer = true
        scope.layers.remove(at: 1)
        scope.marks = []
        precondition(!scope.hasMultipleClearLayers)
        scope.liveEditsAreSettled = { false }
        precondition(scope.hasMultipleClearLayers)
        scope.liveEditsAreSettled = { true }
        let overlay = DrawingKey(layerID: 2, page: 0)
        scope.drawings[overlay] = PKDrawing(strokes: [5])
        precondition(scope.hasMultipleClearLayers)
        scope.clearActiveLayer()
        precondition(!scope.hasMultipleClearLayers)
        let regular = DrawingKey(layerID: 3, page: 0)
        scope.drawings[regular] = PKDrawing(strokes: [7])
        precondition(!scope.hasMultipleClearLayers)
        scope.clearAllLayers()
        precondition(scope.drawings[regular] == nil)
        scope.imageData[overlay] = Data([87])
        precondition(scope.hasMultipleClearLayers)

        let detached = AnnotationModel()
        detached.undoManager = nil
        detached.clearAllLayers()
        precondition(detached.marks.map(\.id) == [4])

        for automatic in [true, false] {
            checkClear(all: true, automatic: automatic)
            checkClear(all: false, automatic: automatic)
            checkNested(automatic: automatic)
        }
        print("PASS: Clear preserves history, grouping, layer order, hidden layers, page scope and image safety")
    }

    @MainActor private static func checkNested(automatic: Bool) {
        let model = AnnotationModel(), history = model.undoManager!
        history.groupsByEvent = automatic
        let original = model.marks
        if automatic {
            model.deleteMark(original[2]) // Prior live edit in this event.
        } else {
            history.beginUndoGrouping()
            history.beginUndoGrouping()
        }
        let level = automatic ? 1 : 2
        precondition(history.groupingLevel == level)
        model.clearAllLayers()
        precondition(history.groupingLevel == level && history.groupsByEvent == automatic)
        if !automatic { history.endUndoGrouping() }
        model.deleteMark(original[3])
        if !automatic { history.endUndoGrouping() }
        history.finishEvent()
        precondition(history.undoCount == 1 && model.marks.isEmpty)
        history.undo()
        precondition(model.marks == original)
        history.redo()
        precondition(model.marks.isEmpty)
    }

    @MainActor private static func checkClear(all: Bool, automatic: Bool) {
        let model = AnnotationModel(), history = model.undoManager!
        history.groupsByEvent = automatic
        let stamp = AnnotationMark(id: 5, layerID: 2, page: 0, kind: .stamp)
        model.marks.append(stamp)
        if !automatic { history.beginUndoGrouping() }
        model.deleteMark(stamp)
        if !automatic { history.endUndoGrouping() }
        history.finishEvent()
        precondition(history.undoCount == 1 && history.redoCount == 0)
        let active = DrawingKey(layerID: 2, page: 0), lower = DrawingKey(layerID: 1, page: 0)
        let other = DrawingKey(layerID: 1, page: 1)
        let drawings = [active: PKDrawing(strokes: [42]), lower: PKDrawing(strokes: [7]),
                        other: PKDrawing(strokes: [33])]
        let marks = model.marks, images = [active: Data([17, 255]), lower: Data([18, 255])]
        model.drawings = drawings
        model.unsavedDrawings.insert(active)
        model.imageData = images

        func check(activeCleared: Bool, lowerCleared: Bool) {
            let cleared: Set<DrawingKey> = Set([activeCleared ? active : nil, lowerCleared ? lower : nil].compactMap { $0 })
            precondition(model.marks == marks.filter { !cleared.contains(DrawingKey(layerID: $0.layerID, page: $0.page)) })
            precondition(model.drawings == drawings.filter { !cleared.contains($0.key) })
            precondition(model.imageData == images.filter { !cleared.contains($0.key) })
            precondition(model.unsavedDrawings == cleared.union([active]))
            precondition(model.unsavedImages == cleared)
            precondition(model.activeLayerID == active.layerID && history.groupsByEvent == automatic)
        }

        func clear() {
            if all { model.clearAllLayers() } else { model.clearActiveLayer() }
        }
        model.commitLiveEdits = { false }
        clear()
        model.commitLiveEdits = { true }
        precondition(!model.hasErased)
        check(activeCleared: false, lowerCleared: false)
        model.imageData[active] = Data() // Last populated target must abort the entire operation.
        clear()
        precondition(model.errors == 1 && model.imageData[active] == Data())
        precondition(history.undoCount == 1 && history.groupingLevel == 0 && model.reloads == 0)
        model.imageData = images
        precondition(!model.hasErased)
        check(activeCleared: false, lowerCleared: false)
        clear()
        precondition(model.hasErased)
        history.finishEvent()
        let total = all ? 3 : 2 // Previous stamp edit and one group per populated layer.
        precondition(history.undoCount == total && model.reloads == 1)
        check(activeCleared: true, lowerCleared: all)
        clear()
        history.finishEvent()
        precondition(history.undoCount == total)

        for _ in 0..<2 {
            history.undo()
            check(activeCleared: false, lowerCleared: all)
            if all { history.undo() }
            check(activeCleared: false, lowerCleared: false)
            history.undo()
            precondition(model.marks == marks + [stamp] && history.redoCount == total)
            history.redo()
            check(activeCleared: false, lowerCleared: false)
            if all {
                history.redo()
                check(activeCleared: false, lowerCleared: true)
            }
            history.redo()
            check(activeCleared: true, lowerCleared: all)
            precondition(history.redoCount == 0 && history.undoCount == total)
        }
    }
}
