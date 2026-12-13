import AppKit
import Engine
import SwiftUI

/// Hours per project per day, this week or last, from what Devtop saw running: for timesheets and invoices.
struct WeekTime: View {
    let history: History?
    @State private var lastWeek = false
    @State private var busyOnly = false
    @State private var rows: [(String, [History.Day])] = []
    @State private var start = Date()
    @Environment(\.windowSize) private var windowSize

    var body: some View {
        let dayWidth: CGFloat = windowSize.width > 0 && windowSize.width < 1100 ? 40 : 56
        SectionCard("Time per project", detail: "hours") {
            HStack(spacing: 8) {
                MenuPicker(options: [false, true], selection: $lastWeek) { $0 ? "Last week" : "This week" }
                MenuPicker(options: [false, true], selection: $busyOnly) { $0 ? "Busy" : "Running" }
                    .help("Running: while any of its processes ran. Busy: minutes it used CPU, as when building, reloading or answering requests.")
                SquareIconButton("doc.on.doc", "Copy as CSV") { Format.copy(csv) }.disabled(rows.isEmpty)
            }.controlSize(.small)
        } content: {
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text("Nothing recorded for this week yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(Metrics.cardPadding)
                } else {
                    // Fixed day columns that narrow with the window; the project name takes what's left.
                    ColumnHeader(columns: [ColumnSpec(title: "Project")] + (0..<7).map { ColumnSpec(title: day($0), width: dayWidth, alignment: .trailing) }
                                 + [ColumnSpec(title: "Total", width: dayWidth + 12, alignment: .trailing)])
                    // Under a few minutes rounds to "0.0" hours: not worth a row.
                    let shown = rows.filter { $0.1.map(value).reduce(0, +) >= 3 }
                    ForEach(shown, id: \.0) { p, days in
                        HoverRow(last: p == shown.last?.0) {
                            Text(ProjectName.short(p)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(p)
                            ForEach(0..<7, id: \.self) { d in Text(hours(value(days[d]))).foregroundStyle(value(days[d]) == 0 ? .tertiary : .primary).frame(width: dayWidth, alignment: .trailing) }
                            Text(hours(days.map(value).reduce(0, +))).fontWeight(.semibold).frame(width: dayWidth + 12, alignment: .trailing)
                        }.monospacedDigit()
                    }
                }
            }
        }
        .task(id: lastWeek) { await load() }
    }

    private func value(_ d: History.Day) -> Int { busyOnly ? d.busy : d.running }
    private func hours(_ minutes: Int) -> String { minutes == 0 ? "–" : String(format: "%.1f", Double(minutes) / 60) }
    private func day(_ i: Int) -> String { Calendar.current.date(byAdding: .day, value: i, to: start)!.formatted(.dateTime.weekday(.abbreviated)) }

    private func load() async {
        let cal = Calendar.current
        var s = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? cal.startOfDay(for: Date())
        if lastWeek { s = cal.date(byAdding: .day, value: -7, to: s)! }
        start = s
        if Demo.on {
            rows = [("/dev/shop-web", [300, 420, 380, 0, 260, 0, 0]), ("/dev/shop-api", [180, 240, 300, 120, 200, 0, 0]), ("/dev/blog", [0, 45, 0, 90, 0, 30, 0])]
                .map { ($0.0, $0.1.map { History.Day(running: $0, busy: $0 / 3) }) }
            return
        }
        guard let history else { rows = []; return }
        let found = await Task.detached { history.days(since: s, days: 7) }.value
        rows = found.map { ($0.key, $0.value) }.sorted { $0.1.map(\.running).reduce(0, +) > $1.1.map(\.running).reduce(0, +) }
    }

    private var csv: String {
        let head = "Project," + (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: start)!.formatted(.iso8601.year().month().day()) }.joined(separator: ",") + ",Total hours"
        return ([head] + rows.map { p, d in
            "\"\((p as NSString).lastPathComponent)\"," + d.map { String(format: "%.2f", Double(value($0)) / 60) }.joined(separator: ",") + "," + String(format: "%.2f", Double(d.map(value).reduce(0, +)) / 60)
        }).joined(separator: "\n")
    }
}
