import Foundation

func checkUsageRows() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let midnight = Date(timeIntervalSince1970: 86_400)
    let entries: [(session: UsageSession, title: String, setlists: [String])] = [
        (.init(scoreID: 1, startedAt: midnight.addingTimeInterval(-1), seconds: 45, pagesTurned: 3), "Suite", []),
        (.init(scoreID: 2, startedAt: midnight, seconds: 0, pagesTurned: 1), "Suite", ["A", "B"]),
        (.init(scoreID: 3, startedAt: midnight, seconds: 20, pagesTurned: 2), "Coda", ["B"])
    ]

    // The report supplies its own window. Equal displayed titles share a row across days and IDs.
    let report = UsageAggregate.rows(entries, grouping: .items)
    precondition(report.map(\.name) == ["Suite", "Coda"])
    precondition(report.map(\.seconds) == [45, 20] && report.map(\.views) == [2, 1])
    precondition(report.map(\.pages) == [4, 2])
    precondition(UsageAggregate.rows([], grouping: .items).isEmpty)

    let day = UsageAggregate.rows(entries, on: midnight, grouping: .items, calendar: calendar)
    precondition(day.map(\.name) == ["Coda", "Suite"] && day.map(\.seconds) == [20, 0])
    precondition(day.map(\.views) == [1, 1] && day.map(\.pages) == [2, 1])
    let lists = UsageAggregate.rows(entries, on: midnight, grouping: .setlists, calendar: calendar)
    precondition(lists.map(\.name) == ["B", "A"] && lists.map(\.seconds) == [20, 0])
    precondition(lists.map(\.views) == [2, 1] && lists.map(\.pages) == [3, 1])
    print("PASS: usage report grouping, daily chart boundaries and setlist membership")
}
