import Engine
import Foundation

/// What is worth knowing about a stretch of history: builds that got slower, the busiest project, the peaks. Pure, so
/// it is easy to test.
enum HistoryAnalysis {
    typealias Note = ProjectAnalysis.Note

    /// A build or test slower than usual: its last run against the median of the runs before it.
    struct Slower: Equatable { let project: String, command: String, last: Double, usual: Double }
    static func slower(_ runs: [BuildRun]) -> [Slower] {
        Dictionary(grouping: runs) { $0.project + "|" + $0.command }.values.compactMap { list in
            let sorted = list.sorted { $0.started < $1.started }
            guard sorted.count >= 3, let last = sorted.last else { return nil }
            let before = sorted.dropLast().map(\.seconds).sorted(), usual = before[before.count / 2]
            guard last.seconds >= 10, last.seconds >= usual * 1.5 else { return nil }
            return Slower(project: last.project, command: last.command, last: last.seconds, usual: usual)
        }.sorted { $0.last / $0.usual > $1.last / $1.usual }
    }

    static func notes(points: [HistoryPoint], totals: [History.Total], builds: [BuildRun], scope: String) -> [Note] {
        var out: [Note] = []
        for s in slower(builds).prefix(3) {
            out.append(Note(tone: .warning, icon: "tortoise", text: "\((s.project as NSString).lastPathComponent) · \(s.command) took \(span(s.last)), usually \(span(s.usual))"))
        }
        // Pinned CPU for a good part of the period: something kept the Mac busy.
        if points.count >= 10 {
            let high = Double(points.filter { $0.cpu >= 80 }.count) / Double(points.count)
            if high >= 0.25 { out.append(Note(tone: .warning, icon: "flame", text: "CPU was above 80% for \(Int((high * 100).rounded()))% of this period")) }
        }
        if scope == History.system, let top = totals.max(by: { $0.averageCPU * Double($0.minutes) < $1.averageCPU * Double($1.minutes) }), top.minutes > 0 {
            out.append(Note(tone: .info, icon: "folder", text: "\((top.project as NSString).lastPathComponent) used the most CPU time: \(span(top.averageCPU / 100 * Double(top.minutes) * 60))"))
        }
        if let peak = points.max(by: { $0.memory < $1.memory }), points.count >= 10 {
            out.append(Note(tone: .neutral, icon: "memorychip", text: "Memory peaked at \(Format.memory(UInt64(peak.memory))) \(when(peak.time))"))
        }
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
