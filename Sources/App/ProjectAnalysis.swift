import Engine
import Foundation

/// Plain-language notes about one running project, most important first: problems Devtop already detects, then
/// how today compares with the project's own normal, then what each part is doing. Pure, so it is easy to test.
enum ProjectAnalysis {
    struct Note: Identifiable, Equatable {
        let tone: Tone, icon: String, text: String
        /// The one thing to do about it, shown as a button beside the note.
        var action: NoteAction? = nil
        /// More than the line has room for, such as the full list of projects it is about.
        var detail: String? = nil
        var id: String { text }
    }

    /// - Parameters:
    ///   - day: the last 24 hours of the project's history, one point a minute (or bucketed), oldest first.
    ///   - week: the last 7 days, for what is normal for this project.
    static func notes(procs: [Proc], day: [HistoryPoint], week: [HistoryPoint], insights: [Insight], git: GitInfo?,
                      now: Date = Date()) -> [Note] {
        var out: [Note] = []
        let keys = Set(procs.map(\.key))
        let memory = Double(procs.reduce(0) { $0 + ($1.memory ?? 0) })

        // What Devtop already flags for one of its processes: a port conflict, a leak, an orphan…
        for i in insights where keys.contains(i.key) {
            let serious: Set<Insight.Kind> = [.conflict, .runaway, .leak, .tunnel] // as Overview: open-to-network is a warning
            out.append(Note(tone: serious.contains(i.kind) ? .critical : .warning, icon: "exclamationmark.triangle", text: "\(i.title). \(i.text)"))
        }

        // Memory against this project's own normal (needs a few days of history to mean anything).
        if week.count >= 60, memory > 0 {
            let usual = week.map(\.memory).reduce(0, +) / Double(week.count)
            if usual > 0 {
                let ratio = memory / usual
                if ratio >= 1.5 && memory - usual > 300 * 1_048_576 {
                    out.append(Note(tone: .warning, icon: "arrow.up.right", text: String(format: "Using %.1f× its usual memory (usually %@)", ratio, Format.memory(UInt64(usual)))))
                } else if ratio <= 0.6 {
                    out.append(Note(tone: .info, icon: "arrow.down.right", text: "Using less memory than usual (usually \(Format.memory(UInt64(usual))))"))
                } else {
                    out.append(Note(tone: .good, icon: "checkmark.circle", text: "Memory is about usual for this project (\(Format.memory(UInt64(usual))) over 7 days)"))
                }
            }
        }

        // Climbing over the last hour.
        if let hourAgo = day.last(where: { $0.time <= now.addingTimeInterval(-3600) }), let latest = day.last, latest.time > hourAgo.time {
            let grew = latest.memory - hourAgo.memory
            if grew > 300 * 1_048_576 && grew > hourAgo.memory * 0.2 {
                out.append(Note(tone: .warning, icon: "chart.line.uptrend.xyaxis", text: "Memory up \(Format.memory(UInt64(grew))) in the last hour"))
            }
        }

        // The busiest process right now, when it is doing real work.
        if let busy = procs.max(by: { ($0.cpu ?? 0) < ($1.cpu ?? 0) }), let c = busy.cpu, c >= 20 {
            let steady = (busy.cpuAverage ?? 0) >= 50
            out.append(Note(tone: steady ? .warning : .info, icon: "flame",
                            text: "\(busy.label) is \(steady ? "busy" : "working") at \(Format.cpu(c)) CPU\(steady ? " for the last minute" : "")"))
        }

        // Heavy disk writing (a watcher rebuilding in a loop, a log filling up).
        let writes = procs.compactMap { p in p.diskWrite.map { (p, $0) } }.filter { $0.1 > 5 * 1_048_576 }.sorted { $0.1 > $1.1 }
        if let (p, w) = writes.first { out.append(Note(tone: .info, icon: "internaldrive", text: "\(p.label) is writing \(Format.rate(w)) to disk")) }

        // Git: work that isn't saved anywhere else yet.
        if let g = git {
            let changed = g.changed + g.untracked
            if changed > 0 { out.append(Note(tone: .info, icon: "pencil", text: "\(changed) uncommitted \(changed == 1 ? "change" : "changes") on \(g.branch)")) }
            if g.ahead > 0 { out.append(Note(tone: .info, icon: "arrow.up.circle", text: "\(g.ahead) \(g.ahead == 1 ? "commit" : "commits") not pushed")) }
            if g.behind > 0 { out.append(Note(tone: .info, icon: "arrow.down.circle", text: "\(g.behind) \(g.behind == 1 ? "commit" : "commits") behind the remote")) }
        }

        // A long-running server: often the reason it has grown. (Shells and agents run for days on purpose.)
        if let oldest = procs.filter({ !$0.listeners.isEmpty }).map(\.key.start).min() {
            let days = Int(now.timeIntervalSince1970 - Double(oldest) / 1_000_000) / 86400
            if days >= 3 { out.append(Note(tone: .neutral, icon: "clock", text: "Its server has run for \(days) days; restarting it often frees memory")) }
        }

        if out.isEmpty { out.append(Note(tone: .good, icon: "checkmark.circle", text: "Nothing unusual")) }
        // Problems first, then the rest in the order above.
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        return out.enumerated().sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }.map(\.element)
    }
}
