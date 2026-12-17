import Foundation
import GRDB

struct UsageSession: Codable, FetchableRecord, MutablePersistableRecord, Sendable {
    static let databaseTableName = "usageSession"
    var id: Int64?
    var scoreID: Int64
    var startedAt: Date
    var seconds: Double
    var pagesTurned: Int

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct UsageGoal: Codable, FetchableRecord, MutablePersistableRecord, Identifiable, Sendable {
    enum Metric: String, Codable, CaseIterable, Sendable { case time, views }
    enum Period: String, Codable, CaseIterable, Sendable {
        case day, week, month, allTime

        var label: String {
            switch self {
            case .day: "today"
            case .week: "this week"
            case .month: "this month"
            case .allTime: "all time"
            }
        }

        func interval(previous: Bool, now: Date = .now, calendar: Calendar = .current) -> DateInterval? {
            let unit: Calendar.Component
            switch self {
            case .day: unit = .day
            case .week: unit = .weekOfYear
            case .month: unit = .month
            case .allTime: return nil
            }
            guard let current = calendar.dateInterval(of: unit, for: now) else { return nil }
            return previous ? calendar.dateInterval(of: unit, for: current.start.addingTimeInterval(-1)) : current
        }
    }

    static let databaseTableName = "usageGoal"
    var id: Int64?
    var title: String
    var metric: Metric
    var period: Period
    var target: Double
    var createdAt: Date

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

enum UsageMetric: String, CaseIterable, Sendable { case time = "Time", views = "Views" }
enum UsageGrouping: String, CaseIterable, Sendable { case items = "Items", setlists = "Setlists" }

struct UsageRow: Identifiable, Sendable {
    let name: String
    let seconds: Double
    let views: Int
    let pages: Int
    var id: String { name }
    func value(_ metric: UsageMetric) -> Double { metric == .time ? seconds : Double(views) }
}

enum UsageMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("usage-log") { db in
            try db.create(table: "usageSession") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("startedAt", .datetime).notNull().indexed()
                t.column("seconds", .double).notNull().defaults(to: 0)
                t.column("pagesTurned", .integer).notNull().defaults(to: 0)
            }
            try db.create(table: "usageGoal") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
                t.column("metric", .text).notNull()
                t.column("period", .text).notNull()
                t.column("target", .double).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }
    }
}

struct UsageStore: Sendable {
    let dbQueue: DatabaseQueue

    func begin(scoreID: Int64, at date: Date) async throws -> Int64? {
        try await dbQueue.write { db in
            var session = UsageSession(id: nil, scoreID: scoreID, startedAt: date, seconds: 0, pagesTurned: 0)
            try session.insert(db)
            return session.id
        }
    }

    func update(sessionID: Int64, seconds: Double, pagesTurned: Int) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "UPDATE usageSession SET seconds = ?, pagesTurned = ? WHERE id = ?",
                           arguments: [seconds, pagesTurned, sessionID])
        }
    }

    func deleteAll() async throws {
        try await dbQueue.write { db in _ = try UsageSession.deleteAll(db) }
    }

    func sessions(since start: Date) async throws -> [(session: UsageSession, title: String, setlists: [String])] {
        try await dbQueue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT u.*, s.title AS title FROM usageSession u JOIN score s ON s.id = u.scoreID
                WHERE u.startedAt >= ? ORDER BY u.startedAt
                """, arguments: [start])
            let membership = try Row.fetchAll(db, sql: """
                SELECT DISTINCT i.scoreID AS scoreID, l.title AS title FROM setlistItem i JOIN setlist l ON l.id = i.setlistID
                WHERE i.scoreID IS NOT NULL
                """)
            var lists: [Int64: [String]] = [:]
            for row in membership { lists[row["scoreID"], default: []].append(row["title"]) }
            return try rows.map { row in
                let session = try UsageSession(row: row)
                return (session, row["title"], lists[session.scoreID] ?? [])
            }
        }
    }

    func lifetimeTotals() async throws -> (seconds: Double, views: Int) {
        try await dbQueue.read { db in
            let seconds = try Double.fetchOne(db, sql: "SELECT SUM(seconds) FROM usageSession") ?? 0
            return (seconds, try UsageSession.fetchCount(db))
        }
    }

    func goals() async throws -> [UsageGoal] {
        try await dbQueue.read { db in try UsageGoal.order(Column("id")).fetchAll(db) }
    }

    func add(_ goal: UsageGoal) async throws {
        try await dbQueue.write { db in var goal = goal; try goal.insert(db) }
    }

    func deleteGoal(id: Int64) async throws {
        _ = try await dbQueue.write { db in try UsageGoal.deleteOne(db, key: id) }
    }
}

enum UsageAggregate {
    static func perDay(_ sessions: [UsageSession], metric: UsageMetric, calendar: Calendar = .current) -> [Date: Double] {
        var totals: [Date: Double] = [:]
        for session in sessions {
            let day = calendar.startOfDay(for: session.startedAt)
            totals[day, default: 0] += metric == .time ? session.seconds : 1
        }
        return totals
    }

    static func rows(_ entries: [(session: UsageSession, title: String, setlists: [String])], on day: Date? = nil,
                     grouping: UsageGrouping, calendar: Calendar = .current) -> [UsageRow] {
        var grouped: [String: (seconds: Double, views: Int, pages: Int)] = [:]
        for entry in entries {
            if let day, !calendar.isDate(entry.session.startedAt, inSameDayAs: day) { continue }
            let names = grouping == .items ? [entry.title] : entry.setlists
            for name in names {
                var total = grouped[name, default: (0, 0, 0)]
                total.seconds += entry.session.seconds
                total.views += 1
                total.pages += entry.session.pagesTurned
                grouped[name] = total
            }
        }
        return grouped.map { UsageRow(name: $0.key, seconds: $0.value.seconds, views: $0.value.views, pages: $0.value.pages) }
            .sorted { $0.seconds > $1.seconds }
    }

    static func formatted(_ value: Double, metric: UsageMetric) -> String {
        guard metric == .time else { return String(Int(value)) }
        let total = Int(value.rounded())
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The preview and its eventual PDF share a single cutoff and immutable session list.
struct UsageReport: Sendable {
    private let entries: [(session: UsageSession, title: String, setlists: [String])]
    let title: String
    let totalSeconds: Double
    var totalViews: Int { entries.count }
    var rows: [UsageRow] { UsageAggregate.rows(entries, grouping: .items) }

    init(days: Int, entries: [(session: UsageSession, title: String, setlists: [String])],
         now: Date = .now, calendar: Calendar = .current) {
        title = days == 1 ? "Last 24 Hours" : "Last \(days) Days"
        let start = days == 1 ? now.addingTimeInterval(-86_400)
            : calendar.date(byAdding: .day, value: -days, to: now) ?? now
        self.entries = entries.filter { start <= $0.session.startedAt && $0.session.startedAt <= now }
        totalSeconds = self.entries.reduce(0) { $0 + $1.session.seconds }
    }
}
