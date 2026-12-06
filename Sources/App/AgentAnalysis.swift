import Engine
import Foundation

/// Plain-language notes about one running coding agent, most important first. Pure, so it is easy to test.
enum AgentAnalysis {
    typealias Note = ProjectAnalysis.Note

    /// - Parameter record: this session's log (its working spans), when there is one. How long it worked is on the card
    ///   itself, so it isn't repeated here.
    static func notes(session: AgentSession, record: AgentRecord?, git: GitInfo?, now: Date = Date()) -> [Note] {
        var out: [Note] = []
        let memory = session.memory

        // Idle for a long while but still holding memory: the most common thing worth acting on.
        if !session.working, let last = record?.spans.last(where: \.working)?.to ?? record?.began {
            let idle = now.timeIntervalSince(last)
            if idle >= 1800 {
                let heavy = memory >= 300 * 1_048_576
                out.append(Note(tone: heavy ? .warning : .neutral, icon: "moon.zzz",
                                text: "Idle for \(span(idle))\(heavy ? ", still holding \(Format.memory(memory))" : "")"))
            }
        }

        // Servers it started that are listening now.
        let ports = session.ports
        if !ports.isEmpty {
            out.append(Note(tone: .info, icon: "network", text: "Started \(ports.count == 1 ? "a server" : "servers") on \(ports.map { ":\($0)" }.joined(separator: " "))"))
        }

        // Many processes: builds and tests in a loop, or something it keeps restarting.
        if session.children.count >= 50 {
            out.append(Note(tone: .info, icon: "square.stack.3d.up", text: "Running \(session.children.count) processes it started"))
        }

        // Its project's uncommitted work: what the agent has changed and nobody has committed yet.
        if let g = git {
            let changed = g.changed + g.untracked
            if changed > 0 { out.append(Note(tone: .info, icon: "pencil", text: "\(changed) uncommitted \(changed == 1 ? "change" : "changes") on \(g.branch)")) }
            if g.ahead > 0 { out.append(Note(tone: .info, icon: "arrow.up.circle", text: "\(g.ahead) \(g.ahead == 1 ? "commit" : "commits") not pushed")) }
        }

        // A session open for days.
        let days = Int(now.timeIntervalSince1970 - Double(session.proc.key.start) / 1_000_000) / 86400
        if days >= 2 { out.append(Note(tone: .neutral, icon: "clock", text: "Open for \(days) days")) }

        if out.isEmpty { out.append(Note(tone: .good, icon: "checkmark.circle", text: "Nothing unusual")) }
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        return out.enumerated().sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }.map(\.element)
    }

    /// "45s", "12m", "2h 5m", "3d 4h".
    static func span(_ s: Double) -> String {
        let s = max(0, Int(s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86400)d \(s % 86400 / 3600)h"
    }
}
