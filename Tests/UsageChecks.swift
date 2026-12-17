import Foundation

func checkUsageRows() {
    checkReportWindow()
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

private func checkReportWindow() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let longName = String(repeating: "Sonata\n", count: 100)
    for (month, day) in [(3, 10), (11, 3)] {
        let now = calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: 12))!
        // A calendar day spanning either clock change differs from the labeled 24 hours.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        precondition(now.timeIntervalSince(yesterday) != 86_400)
        for days in [1, 7, 30, 90] {
            let start = days == 1 ? now.addingTimeInterval(-86_400)
                : calendar.date(byAdding: .day, value: -days, to: now)!
            let entries: [(session: UsageSession, title: String, setlists: [String])] = [
                (.init(scoreID: 1, startedAt: start.addingTimeInterval(-1), seconds: 80, pagesTurned: 1), "Old", []),
                (.init(scoreID: 2, startedAt: start, seconds: 30, pagesTurned: 2), longName, []),
                (.init(scoreID: 3, startedAt: now, seconds: 20, pagesTurned: 3), longName, []),
                (.init(scoreID: 4, startedAt: now.addingTimeInterval(60), seconds: 10, pagesTurned: 4), "Future", [])
            ]
            let report = UsageReport(days: days, entries: entries, now: now, calendar: calendar)
            precondition(report.title == (days == 1 ? "Last 24 Hours" : "Last \(days) Days"))
            precondition(report.totalViews == 2 && report.totalSeconds == 50)
            let later = UsageReport(days: days, entries: entries, now: now.addingTimeInterval(1), calendar: calendar)
            precondition(later.totalViews == 1 && later.totalSeconds == 20)
            let rows = report.rows
            precondition(rows.count == 1 && rows[0].name == longName && rows[0].pages == 5)
            precondition(rows[0].views == report.totalViews && rows[0].seconds == report.totalSeconds)
        }
    }
    print("PASS: frozen usage report totals and rows, future exclusion and rolling cutoffs across clock changes")
}
