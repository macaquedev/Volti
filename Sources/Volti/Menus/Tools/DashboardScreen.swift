import Charts
import SwiftUI
import UniformTypeIdentifiers

private enum DashboardTab: String, CaseIterable, Identifiable {
    case analytics = "Analytics", goals = "Goals", reports = "Reports"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .analytics: "timer"
        case .goals: "checkmark.circle"
        case .reports: "doc.text"
        }
    }
}

/// Full-screen Dashboard over the local usage log: Analytics, Goals and Reports behind a consent prompt.
struct DashboardScreen: View {
    @Environment(UsageTracker.self) private var usage
    @Environment(ShellModel.self) private var shell
    @AppStorage("dashboard.tab") private var tabName = DashboardTab.analytics.rawValue
    @State private var data = DashboardData()
    @State private var isEditingGoals = false
    @State private var isCreatingGoal = false

    private var tab: DashboardTab { DashboardTab(rawValue: tabName) ?? .analytics }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                VStack(spacing: 0) {
                    topBar
                    detail
                }
                .background(Theme.panel.card)
            }
            if !usage.hasConsent { consentPrompt }
        }
        .background(Theme.panel.card.ignoresSafeArea())
        .onChange(of: data.goals.isEmpty) { _, isEmpty in if isEmpty { isEditingGoals = false } }
        .task(id: usage.revision) { await data.reload(store: usage.store) }
        .task(id: usage.hasConsent) { await data.reload(store: usage.store) }
        .sheet(isPresented: $isCreatingGoal) {
            GoalEditor { goal in
                Task { try? await usage.store.add(goal); await data.reload(store: usage.store) }
            }
            .panelSurface()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Dashboard").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.secondaryText)
                .padding(.leading, 14).padding(.top, 16).padding(.bottom, 14)
            ForEach(DashboardTab.allCases) { item in
                Button { tabName = item.rawValue } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.system(size: 17))
                        .foregroundStyle(item == tab ? Theme.panel.primaryText : Theme.panel.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).frame(height: 48)
                        .background(item == tab ? Theme.panel.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dashboard.tab.\(item.rawValue)")
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(width: 280)
        .background(Theme.panel.sidebar)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Stop Collecting Data", systemImage: "pause.circle") { usage.setConsent(false) }
                Button("Delete Usage Data", systemImage: "trash", role: .destructive) { usage.deleteAll() }
            } label: {
                Image(systemName: "gearshape").font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.panel.primaryText)
                    .frame(width: 44, height: 44).background(Theme.panel.control, in: Circle())
            }
            .accessibilityIdentifier("dashboard.options")
            Spacer()
            if tab == .goals {
                CircleIconButton(symbol: "plus", label: "New Goal") { isCreatingGoal = true }
                PillTextButton(title: isEditingGoals ? "Done" : "Edit") { isEditingGoals.toggle() }
                    .disabled(data.goals.isEmpty)
            }
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.tool.close")
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
    }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tab.rawValue).font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.panel.primaryText)
                .padding(.horizontal, 28).padding(.bottom, 10)
            switch tab {
            case .analytics: AnalyticsTab(data: data)
            case .goals: GoalsTab(data: data, isEditing: isEditingGoals)
            case .reports: ReportsTab(data: data)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var consentPrompt: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 40)).foregroundStyle(Theme.panel.primaryText)
                Text("Dashboard").font(.system(size: 17, weight: .semibold))
                Text("This feature records usage data to provide you with additional features. This information is stored on your device only and is never shared. Would you like to allow Volti to collect this information?")
                    .font(.system(size: 15)).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    Button("Cancel", action: shell.dismissPanel)
                        .buttonStyle(ConsentButton(prominent: false))
                        .accessibilityIdentifier("dashboard.consent.cancel")
                    Button("Continue") { usage.setConsent(true) }
                        .buttonStyle(ConsentButton(prominent: true))
                        .accessibilityIdentifier("dashboard.consent.continue")
                }
                .padding(.top, 6)
            }
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 360)
        }
    }
}

private struct ConsentButton: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(prominent ? Color.black : Theme.panel.primaryText)
            .frame(width: 100, height: 44)
            .background(prominent ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white, lineWidth: prominent ? 0 : 2))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

@MainActor
@Observable
private final class DashboardData {
    static let days = 90
    var entries: [(session: UsageSession, title: String, setlists: [String])] = []
    var goals: [UsageGoal] = []
    var lifetime: (seconds: Double, views: Int) = (0, 0)

    func reload(store: UsageStore) async {
        let start = Calendar.current.date(byAdding: .day, value: -Self.days, to: Calendar.current.startOfDay(for: .now)) ?? .now
        entries = (try? await store.sessions(since: start)) ?? []
        goals = (try? await store.goals()) ?? []
        lifetime = (try? await store.lifetimeTotals()) ?? (0, 0)
    }
}

private struct SegmentPill<Value: Hashable & RawRepresentable & CaseIterable>: View where Value.RawValue == String, Value.AllCases: RandomAccessCollection {
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Value.allCases), id: \.self) { item in
                Button { selection = item } label: {
                    Text(item.rawValue).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item == selection ? Theme.panel.primaryText : Theme.panel.secondaryText)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(item == selection ? Theme.panel.accent.opacity(0.35) : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2).background(Theme.panel.control, in: Capsule())
    }
}

private struct AnalyticsTab: View {
    let data: DashboardData
    @State private var metric = UsageMetric.time
    @State private var grouping = UsageGrouping.items
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)

    private var calendar: Calendar { .current }
    private var days: [Date] {
        let today = calendar.startOfDay(for: .now)
        return (0..<DashboardData.days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    var body: some View {
        let totals = UsageAggregate.perDay(data.entries.map(\.session), metric: metric)
        let ceiling = max(totals.values.max() ?? 0, metric == .time ? 60 : 1)
        let rows = UsageAggregate.rows(data.entries, on: selectedDay, grouping: grouping)
        VStack(spacing: 14) {
            SegmentPill(selection: $metric)
            Chart(days, id: \.self) { day in
                BarMark(x: .value("Day", day, unit: .day), y: .value("Track", ceiling), width: .fixed(30), stacking: .unstacked)
                    .foregroundStyle(Theme.panel.recessed)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .annotation(position: .top, spacing: 4) {
                        Text(UsageAggregate.formatted(totals[day] ?? 0, metric: metric))
                            .font(.system(size: 11, weight: .medium)).monospacedDigit()
                            .foregroundStyle(day == selectedDay ? Theme.panel.primaryText : Theme.panel.secondaryText)
                    }
                BarMark(x: .value("Day", day, unit: .day), y: .value(metric.rawValue, totals[day] ?? 0), width: .fixed(30), stacking: .unstacked)
                    .foregroundStyle(day == selectedDay ? Theme.panel.primaryText : Theme.panel.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .chartYScale(domain: 0...ceiling)
            .chartPlotStyle { $0.padding(.top, 26) }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { value in
                    AxisValueLabel(centered: true) {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(.dateTime.day()))
                                .font(.system(size: 11, weight: date == selectedDay ? .bold : .regular))
                                .foregroundStyle(date == selectedDay ? Theme.panel.primaryText : Theme.panel.secondaryText)
                        }
                    }
                }
            }
            .chartScrollableAxes(.horizontal)
            .chartXVisibleDomain(length: 12 * 86_400)
            .chartScrollPosition(initialX: calendar.date(byAdding: .day, value: -11, to: days.last ?? .now) ?? .now)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plot = proxy.plotFrame,
                                  let date: Date = proxy.value(atX: location.x - geometry[plot].origin.x) else { return }
                            selectedDay = calendar.startOfDay(for: date)
                        }
                }
            }
            .frame(height: 300)
            .padding(.horizontal, 20)
            Text(selectedDay.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
            SegmentPill(selection: $grouping)
            List {
                if rows.isEmpty {
                    Text("No activity").foregroundStyle(Theme.panel.secondaryText).panelListRow(insetLeading: 28)
                }
                ForEach(rows) { row in
                    HStack {
                        Text(row.name).lineLimit(1)
                        Spacer()
                        Text(UsageAggregate.formatted(row.value(metric), metric: metric)).monospacedDigit()
                            .foregroundStyle(Theme.panel.secondaryText)
                    }
                    .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    .frame(minHeight: 44).panelListRow(insetLeading: 28)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
        }
    }
}

private struct GoalsTab: View {
    let data: DashboardData
    let isEditing: Bool
    @Environment(UsageTracker.self) private var usage

    var body: some View {
        if data.goals.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "checkmark.circle").font(.system(size: 44)).foregroundStyle(Theme.panel.quietIcon)
                Text("No Goals").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                Text("Tap + to set a target for practice time or score views.")
                    .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText).multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity).padding(.horizontal, 60)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                    ForEach(data.goals) { goal in card(goal) }
                }
                .padding(.horizontal, 28).padding(.bottom, 30)
            }
        }
    }

    private func card(_ goal: UsageGoal) -> some View {
        let value = progress(goal)
        let metric: UsageMetric = goal.metric == .time ? .time : .views
        return VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Theme.panel.recessed, lineWidth: 12)
                Circle().trim(from: 0, to: min(1, value / goal.target))
                    .stroke(value >= goal.target ? Color.green : Theme.panel.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(min(value / goal.target, 9.99) * 100))%").font(.system(size: 22, weight: .semibold)).monospacedDigit()
            }
            .frame(width: 110, height: 110)
            if goal.period != .allTime {
                let previous = progress(goal, previous: true)
                HStack {
                    ProgressView(value: min(1, previous / goal.target)).progressViewStyle(.circular)
                    Text("Previous period  \(UsageAggregate.formatted(previous, metric: metric))")
                }
                .font(.caption).foregroundStyle(Theme.panel.secondaryText)
            }
            Text(goal.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Text("\(UsageAggregate.formatted(value, metric: metric)) of \(UsageAggregate.formatted(goal.target, metric: metric)) \(goal.period.label)")
                .font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
        }
        .foregroundStyle(Theme.panel.primaryText)
        .frame(maxWidth: .infinity).padding(16)
        .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .topLeading) {
            if isEditing, let id = goal.id {
                Button { Task { try? await usage.store.deleteGoal(id: id); usage.refresh() } } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 26)).foregroundStyle(.red, .white)
                }
                .accessibilityLabel("Delete \(goal.title)")
                .padding(10)
            }
        }
    }

    private func progress(_ goal: UsageGoal, previous: Bool = false) -> Double {
        guard let range = goal.period.interval(previous: previous) else {
            return goal.metric == .time ? data.lifetime.seconds : Double(data.lifetime.views)
        }
        let sessions = data.entries.map(\.session).filter { $0.startedAt >= range.start && $0.startedAt < range.end }
        return sessions.reduce(0) { $0 + (goal.metric == .time ? $1.seconds : 1) }
    }
}

private struct GoalEditor: View {
    let save: (UsageGoal) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var metric = UsageGoal.Metric.time
    @State private var period = UsageGoal.Period.day
    @State private var amount = 30

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $title)
                Picker("Measure", selection: $metric) {
                    Text("Time").tag(UsageGoal.Metric.time)
                    Text("Views").tag(UsageGoal.Metric.views)
                }
                Picker("Period", selection: $period) {
                    Text("Daily").tag(UsageGoal.Period.day)
                    Text("Weekly").tag(UsageGoal.Period.week)
                    Text("Monthly").tag(UsageGoal.Period.month)
                    Text("All Time").tag(UsageGoal.Period.allTime)
                }
                Stepper(metric == .time ? "\(amount) minutes" : "\(amount) views", value: $amount, in: 1...1000, step: metric == .time ? 5 : 1)
            }
            .navigationTitle("New Goal").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let name = title.trimmingCharacters(in: .whitespaces)
                        save(UsageGoal(id: nil, title: name.isEmpty ? "Goal" : name, metric: metric, period: period,
                                       target: metric == .time ? Double(amount * 60) : Double(amount), createdAt: .now))
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct ReportsTab: View {
    let data: DashboardData

    var body: some View {
        List {
            ForEach([1, 7, 30, 90], id: \.self) { days in
                let report = UsageReport(days: days, entries: data.entries)
                ShareLink(item: report, preview: SharePreview(report.title)) {
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(Theme.panel.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                            Text("\(UsageAggregate.formatted(report.totalSeconds, metric: .time)) over \(report.totalViews) views")
                                .font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.panel.secondaryText)
                    }
                    .frame(minHeight: 56)
                }
                .panelListRow(insetLeading: 28)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }
}

private struct UsageReport: Transferable {
    let days: Int
    let entries: [(session: UsageSession, title: String, setlists: [String])]

    var title: String { days == 1 ? "Last 24 Hours" : "Last \(days) Days" }
    private var recent: [(session: UsageSession, title: String, setlists: [String])] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
        return entries.filter { $0.session.startedAt >= start }
    }
    var totalSeconds: Double { recent.reduce(0) { $0 + $1.session.seconds } }
    var totalViews: Int { recent.count }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.pdf() }
    }

    private func pdf() -> Data {
        var perScore: [String: (seconds: Double, views: Int, pages: Int)] = [:]
        for entry in recent {
            var total = perScore[entry.title, default: (0, 0, 0)]
            total.seconds += entry.session.seconds
            total.views += 1
            total.pages += entry.session.pagesTurned
            perScore[entry.title] = total
        }
        let lines = ["Volti usage report: \(title)",
                     "Total time \(UsageAggregate.formatted(totalSeconds, metric: .time)), \(totalViews) views", ""]
            + perScore.sorted { $0.value.seconds > $1.value.seconds }.map {
                "\($0.key)  \(UsageAggregate.formatted($0.value.seconds, metric: .time))  \($0.value.views) views  \($0.value.pages) pages turned"
            }
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            var y = CGFloat.infinity
            for line in lines {
                if y > page.height - 72 { context.beginPage(); y = 72 }
                (line as NSString).draw(at: CGPoint(x: 54, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 13)])
                y += 20
            }
        }
    }
}
