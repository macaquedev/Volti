import Foundation
import GRDB

func checkLayers() throws {
    let db = try DatabaseQueue()
    try db.write { db in
        try db.execute(sql: """
            CREATE TABLE annotationDrawing(layerID INTEGER, page INTEGER, data BLOB, PRIMARY KEY(layerID, page));
            CREATE TABLE annotationImage(layerID INTEGER, page INTEGER, data BLOB, PRIMARY KEY(layerID, page));
            CREATE TABLE annotationMark(id INTEGER PRIMARY KEY AUTOINCREMENT, layerID INTEGER, page INTEGER, kind TEXT,
                content TEXT, x REAL, y REAL, size REAL, colour TEXT, fontFamily TEXT, fontStyle TEXT, tinted INTEGER);
            """)
    }
    let store = AnnotationStore(dbQueue: db)
    let source = DrawingKey(layerID: 7, page: 3)
    let target = DrawingKey(layerID: 8, page: 1)
    let sibling = DrawingKey(layerID: 8, page: 2)
    let text = AnnotationMark(layerID: 7, page: 3, kind: .text, content: "Pause", x: 12, y: 20, size: 28, colour: "#FF0000")
    let ink = Data([1, 2]), image = Data([3, 4])
    let original = try store.writeLayerPage(source, drawing: ink, image: image, marks: [text])
    let other = try store.writeLayerPage(sibling, drawing: ink, image: image, marks: [text])
    let copy = try store.writeLayerPage(target, drawing: ink, image: image, marks: [text])
    precondition(copy.count == 1 && copy[0].page == 1 && copy[0].layerID == 8 && copy[0].id != original[0].id)
    do {
        // Force a constraint error after writing both binary records.
        _ = try store.writeLayerPage(target, drawing: nil, image: nil, marks: original)
        preconditionFailure("Expected an identity collision")
    } catch is DatabaseError {}
    try db.read { db in
        let drawings = try AnnotationDrawingRecord.fetchAll(db)
        let images = try AnnotationImageRecord.fetchAll(db)
        let marks = try AnnotationMark.fetchAll(db)
        precondition(drawings.count == 3 && images.count == 3 && Set(marks) == Set(original + other + copy))
    }
    _ = try store.writeLayerPage(target, drawing: nil, image: nil, marks: [])
    try db.read { db in
        let marks = try AnnotationMark.fetchAll(db)
        precondition(Set(marks) == Set(original + other))
    }
    let restored = try store.writeLayerPage(target, drawing: ink, image: image, marks: copy)
    precondition(restored == copy)
    print("PASS: layer copy, isolated page replacement, rollback and undo identities")
}
