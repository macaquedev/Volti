import Foundation
import GRDB

/// Reading is restricted to the library entry. Crop explicitly edits the
/// whole document, including when opened from a bookmark.
enum ReaderPageScope: Sendable {
    case entry, document

    func range(entry: Range<Int>, physicalCount: Int) -> Range<Int> {
        self == .entry ? entry : 0..<physicalCount
    }
}

struct ReaderStorage: Sendable {
    let dbQueue: DatabaseQueue

    func flaggedPages(scoreID: Int64) async throws -> Set<Int> {
        try await dbQueue.read { db in
            Set(try Int.fetchAll(db, sql: "SELECT page FROM pageFlag WHERE scoreID = ?", arguments: [scoreID]))
        }
    }

    func setFlag(_ isFlagged: Bool, page: Int, document: AnnotationDocument, documentRange: Range<Int>) async throws {
        try await dbQueue.write { db in
            let scoreID = document.scoreID
            let pages = try Self.pages(in: db, scoreID: scoreID, sha256: document.sha256,
                                       addedAt: document.addedAt, documentRange: documentRange)
            guard pages.contains(page) else { throw Conflict.score }
            if isFlagged {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO pageFlag (scoreID, page, createdAt) VALUES (?, ?, ?)",
                    arguments: [scoreID, page, Date()])
            } else {
                try db.execute(sql: "DELETE FROM pageFlag WHERE scoreID = ? AND page = ?", arguments: [scoreID, page])
            }
        }
    }

    struct Pages: Sendable {
        let adjustments: PageAdjustments
        // Unlike the entry's saved reading position, these keys use absolute PDF pages.
        let halfTurnGuides: [LastPosition: CGFloat]
        let links: [PageLink]
        let buttons: [PageButton]

        init(_ db: Database, scoreID: Int64) throws {
            let belongs = Column("scoreID") == scoreID
            adjustments = try PageAdjustments(rows: PageCrop.filter(belongs).fetchAll(db))
            links = try PageLink.filter(belongs).order(Column("id")).fetchAll(db)
            buttons = try PageButton.filter(belongs).order(Column("id")).fetchAll(db)
            let rows = try Row.fetchCursor(db, sql: """
                SELECT g.page, g.half, g.fraction FROM halfTurnGuide g
                JOIN score s ON s.id = g.scoreID AND s.sha256 = g.sha256
                WHERE g.scoreID = ?
                """, arguments: [scoreID])
            var guides: [LastPosition: CGFloat] = [:]
            while let row = try rows.next() {
                guides[LastPosition(page: row[0], half: row[1])] = CGFloat(row[2] as Double)
            }
            halfTurnGuides = guides
        }
    }

    enum Change: Sendable {
        case crop(from: PageAdjustments, to: PageAdjustments, scope: ReaderPageScope = .entry)
        case halfTurnGuide(LastPosition, adjustments: PageAdjustments, from: CGFloat?, to: CGFloat?)
        case addLink(PageLink), removeLink(PageLink)
        case addButton(PageButton), removeButton(PageButton)
        case updateButton(from: PageButton, to: PageButton)
    }

    /// Every edit keeps the original row for optimistic validation, including
    /// after several drags or an erasure at the new position.
    enum Marker: Codable, Hashable, Sendable {
        case button(PageButton), link(PageLink)

        enum Edit: Codable, Equatable, Sendable {
            case erase, move(CGPoint)
        }

        func applying(_ edit: Edit?) -> Self? {
            guard let edit else { return self }
            guard case .move(let point) = edit else { return nil }
            switch self {
            case .button(var button):
                button.x = point.x
                button.y = point.y
                return .button(button)
            case .link(var link):
                link.fromX = point.x
                link.fromY = point.y
                return .link(link)
            }
        }

        var sourcePage: Int {
            switch self {
            case .button(let button): button.page
            case .link(let link): link.fromPage
            }
        }

        func requireCurrent(in db: Database, owner: Int64, pages: Range<Int>) throws {
            switch self {
            case .button(let button):
                try button.requireCurrent(in: db, owner: owner, pages: pages)
            case .link(let link):
                guard link.scoreID == owner, let id = link.id,
                      pages.contains(link.fromPage), pages.contains(link.toPage),
                      try PageLink.fetchOne(db, key: id) == link else { throw Conflict.marker }
            }
        }

        func apply(_ edit: Edit, in db: Database, owner: Int64, pages: Range<Int>) throws {
            try requireCurrent(in: db, owner: owner, pages: pages)
            switch (self, applying(edit)) {
            case let (.button(original), .button(moved)): try moved.updateChanges(db, from: original)
            case let (.link(original), .link(moved)): try moved.updateChanges(db, from: original)
            case let (.button(button), nil): try button.delete(db)
            case let (.link(link), nil): try link.delete(db)
            default: throw Conflict.marker
            }
            guard db.changesCount == 1 else { throw Conflict.marker }
        }
    }

    struct MarkerDraft: Equatable, Sendable {
        private(set) var changes: [Marker: Marker.Edit] = [:]
        var isEmpty: Bool { changes.isEmpty }

        func displayed(_ original: Marker) -> Marker? { original.applying(changes[original]) }

        mutating func stage(_ edit: Marker.Edit, on shown: Marker, isCurrent: (Marker) -> Bool) -> Bool {
            if case .move(let point) = edit {
                guard (0...1).contains(point.x), (0...1).contains(point.y) else { return false }
            }
            let original = changes.keys.first { displayed($0) == shown } ?? shown
            guard isCurrent(original), displayed(original) == shown, changes[original] != edit else { return false }
            changes[original] = original.applying(edit) == original ? nil : edit
            return true
        }

        mutating func retainCurrent(_ isCurrent: (Marker) -> Bool) {
            changes = changes.filter { isCurrent($0.key) }
        }
    }

    enum Conflict: LocalizedError {
        case score, crop, marker, guide

        var errorDescription: String? {
            switch self {
            case .score: "This score has changed or is no longer available."
            case .crop: "A crop on this page changed. Close Crop and reopen it to see the saved version."
            case .guide: "The page or divider has changed. Reopen the score and try again."
            case .marker: "This link or button has changed."
            }
        }
    }

    func loadPages(scoreID: Int64) async throws -> Pages {
        try await dbQueue.read { db in try Pages(db, scoreID: scoreID) }
    }

    /// Read on the transaction that is about to edit the document.
    static func pages(in db: Database, scoreID: Int64, sha256: String, addedAt: Date? = nil,
                      documentRange: Range<Int>? = nil, scope: ReaderPageScope = .entry) throws -> Range<Int> {
        let sql = """
            SELECT pageCount, addedAt FROM score WHERE id = ? AND sha256 = ?
                AND deletedAt IS NULL AND missingFilename IS NULL
            """
        guard let row = try Row.fetchOne(db, sql: sql, arguments: [scoreID, sha256]),
              let count: Int = try row.decode(forColumn: "pageCount"), count > 0 else { throw Conflict.score }
        if let addedAt, try row.decode(Date.self, forColumn: "addedAt") != addedAt { throw Conflict.score }
        guard let documentRange else { return 0..<count }
        guard !documentRange.isEmpty, documentRange.lowerBound >= 0,
              documentRange.upperBound <= count else { throw Conflict.score }
        return scope.range(entry: documentRange, physicalCount: count)
    }

    /// Complete the edit before navigating or publishing it to other readers.
    /// The returned snapshot includes changes saved elsewhere since editing began.
    func commit(_ change: Change, scoreID: Int64, sha256: String,
                addedAt: Date? = nil, documentRange: Range<Int>? = nil) throws -> Pages {
        try dbQueue.write { db in
            let scope: ReaderPageScope = if case let .crop(_, _, scope) = change { scope } else { .entry }
            let pages = try Self.pages(in: db, scoreID: scoreID, sha256: sha256, addedAt: addedAt,
                                       documentRange: documentRange, scope: scope)
            var before: PageAdjustments?
            switch change {
            case let .crop(original, edited, _):
                let current = try PageAdjustments(rows: PageCrop.filter(Column("scoreID") == scoreID).fetchAll(db))
                before = current
                try current.applyChanges(from: original, to: edited, scoreID: scoreID, pages: pages, in: db)
            case let .halfTurnGuide(key, adjustments, original, fraction):
                guard pages.contains(key.page) else { throw Conflict.score }
                let current = try PageAdjustments(rows: PageCrop.filter(Column("scoreID") == scoreID && Column("page") == key.page).fetchAll(db))
                // Margin zoom never removes a split. A manual crop can hide one half.
                guard current.viewport(key.page) == adjustments.viewport(key.page),
                      current.splits[key.page] == adjustments.splits[key.page],
                      current.regions(key.page, marginZoom: 1).indices.contains(key.half) else { throw Conflict.guide }
                if let fraction, !fraction.isFinite || fraction <= 0 || fraction > 1 { throw Conflict.guide }
                let args: StatementArguments = [scoreID, sha256, key.page, key.half]
                let predicate = "scoreID = ? AND sha256 = ? AND page = ? AND half = ?"
                let stored = try Double.fetchOne(db, sql: "SELECT fraction FROM halfTurnGuide WHERE " + predicate, arguments: args)
                guard stored == original.map({ Double($0) }) else { throw Conflict.guide }
                if fraction != original {
                    if let fraction {
                        try db.execute(sql: """
                            INSERT INTO halfTurnGuide (scoreID, sha256, page, half, fraction) VALUES (?, ?, ?, ?, ?)
                            ON CONFLICT DO UPDATE SET fraction = excluded.fraction
                            """, arguments: args + [Double(fraction)])
                    } else {
                        try db.execute(sql: "DELETE FROM halfTurnGuide WHERE " + predicate, arguments: args)
                    }
                    guard db.changesCount == 1 else { throw Conflict.guide }
                }
            case .addLink(var link):
                guard link.scoreID == scoreID, link.id == nil,
                      pages.contains(link.fromPage), pages.contains(link.toPage) else { throw Conflict.marker }
                try link.insert(db)
            case .addButton(var button):
                guard button.scoreID == scoreID, button.id == nil, pages.contains(button.page) else { throw Conflict.marker }
                try button.insert(db)
                guard db.changesCount == 1 else { throw Conflict.marker }
            case .removeLink(let link):
                try Marker.link(link).apply(.erase, in: db, owner: scoreID, pages: pages)
            case let .updateButton(original, edited):
                try original.requireCurrent(in: db, owner: scoreID, pages: pages)
                // The settings card cannot move a button or target a different row.
                guard edited.id == original.id, edited.scoreID == original.scoreID, edited.page == original.page,
                      edited.x == original.x, edited.y == original.y else { throw Conflict.marker }
                if edited != original {
                    try edited.update(db)
                    guard db.changesCount == 1 else { throw Conflict.marker }
                }
            case .removeButton(let button):
                try Marker.button(button).apply(.erase, in: db, owner: scoreID, pages: pages)
            }
            let saved = try Pages(db, scoreID: scoreID)
            if let before {
                try CropBackup.save(before: before, after: saved.adjustments, scoreID: scoreID, sha256: sha256, in: db)
            }
            return saved
        }
    }
}

private extension PageButton {
    func requireCurrent(in db: Database, owner: Int64, pages: Range<Int>) throws {
        guard scoreID == owner, let id, pages.contains(page),
              try Self.fetchOne(db, key: id) == self else { throw ReaderStorage.Conflict.marker }
    }
}

extension PageAdjustments {
    private var editedPages: Set<Int> { Set(crops.keys).union(angles.keys).union(splits.keys) }

    /// Crop and angle describe one viewport. Legacy splits are independent.
    /// Mutate only pages the draft actually changed, including explicit removals.
    func applyChanges(from original: Self, to edited: Self, scoreID: Int64, pages: Range<Int>, in db: Database) throws {
        for page in original.editedPages.union(edited.editedPages) {
            let before = original.viewport(page)
            let after = edited.viewport(page)
            let changesCrop = before != after
            let changesSplit = original.splits[page] != edited.splits[page]
            guard changesCrop || changesSplit else { continue }
            let current = viewport(page)
            guard pages.contains(page),
                  !changesCrop || current == before || current == after,
                  !changesSplit || splits[page] == original.splits[page] || splits[page] == edited.splits[page]
            else { throw ReaderStorage.Conflict.crop }

            let (rect, angle) = changesCrop ? after : current
            let split = changesSplit ? edited.splits[page] : splits[page]
            let row = PageCrop(scoreID: scoreID, page: page, x: rect.minX, y: rect.minY,
                               width: rect.width, height: rect.height, angle: angle, split: split)
            if rect == PageCrop.full && angle == 0 && split == nil {
                try row.delete(db)
            } else {
                try row.save(db)
            }
        }
    }

    fileprivate func viewport(_ page: Int) -> (CGRect, Double) {
        let rect = crops[page] ?? PageCrop.full
        let angle = angles[page] ?? 0
        return (PageCrop.isFull(rect) ? PageCrop.full : rect, abs(angle) > 0.001 ? angle : 0)
    }
}
