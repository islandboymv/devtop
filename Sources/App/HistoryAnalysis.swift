import Engine
import Foundation

/// What is worth knowing about a stretch of history: builds that got slower, the busiest project, the peaks. Pure, so
/// it is easy to test.
enum HistoryAnalysis {
    typealias Note = ProjectAnalysis.Note

    /// A build or test slower than usual: its last run against the median of the runs before it.
    struct Slower: Equatable { let project: String, command: String, last: Double, usual: Double; var at = Date.distantPast }
    static func slower(_ runs: [BuildRun]) -> [Slower] {
        Dictionary(grouping: runs) { $0.project + "|" + $0.command }.values.compactMap { list in
            let sorted = list.sorted { $0.started < $1.started }
            guard sorted.count >= 3, let last = sorted.last else { return nil }
            let before = sorted.dropLast().map(\.seconds).sorted(), usual = before[before.count / 2]
            guard last.seconds >= 10, last.seconds >= usual * 1.5 else { return nil }
            return Slower(project: last.project, command: last.command, last: last.seconds, usual: usual, at: last.started)
        }.sorted { $0.last / $0.usual > $1.last / $1.usual }
    }

    /// `since`: only slow runs inside the period shown, so the notes agree with the figures above them. The earlier
    /// runs that say what is usual may be older.
    static func notes(points: [HistoryPoint], totals: [History.Total], builds: [BuildRun], scope: String, since: Date = .distantPast) -> [Note] {
        var out: [Note] = []
        for s in slower(builds).filter({ $0.at >= since }).prefix(3) {
            out.append(Note(tone: .warning, icon: "tortoise", text: "\(ProjectName.short(s.project)) · \(s.command) took \(span(s.last)), usually \(span(s.usual))", action: .project(s.project)))
        }
        // Pinned CPU for a good part of the period: something kept the Mac busy.
        if points.count >= 10 {
            let high = Double(points.filter { $0.cpu >= 80 }.count) / Double(points.count)
            if high >= 0.25 { out.append(Note(tone: .warning, icon: "flame", text: "CPU was above 80% for \(Int((high * 100).rounded()))% of this period", action: .processes)) }
        }
        // The busiest project and the memory peak are the figures above the notes; repeating them here is noise.
        if out.isEmpty { out.append(Note(tone: .good, icon: "checkmark.circle", text: "Nothing unusual in this period")) }
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        return out.enumerated().sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }.map(\.element)
    }

    static func span(_ s: Double) -> String { AgentAnalysis.span(s) }
    /// "at 14:20" today, "on 5 Dec at 14:20" before.
    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? "at \(d.formatted(date: .omitted, time: .shortened))" : "on \(d.formatted(.dateTime.day().month().hour().minute()))"
    }
}
