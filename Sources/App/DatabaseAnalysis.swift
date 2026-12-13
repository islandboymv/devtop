import Engine
import Foundation

/// What is worth knowing about your database servers, from what is running and what each project's .env expects.
/// Pure, so it is easy to test.
enum DatabaseAnalysis {
    typealias Note = ProjectAnalysis.Note

    /// A project's database setting belongs to a server when the engine matches (MariaDB answers for MySQL) and the
    /// port is the same.
    static func uses(_ u: ProjectDB, _ s: DBServer) -> Bool {
        (u.engine == s.engine || (u.engine == "mysql" && s.engine == "mariadb")) && u.port == s.port
    }

    /// Databases every server has for itself, never named in a project.
    static let system: Set<String> = ["mysql", "information_schema", "performance_schema", "sys", "postgres", "template0", "template1"]

    /// The databases on a server that no project's .env names (Redis's numbered databases are left out).
    static func unused(_ s: DBServer, _ info: DBInfo?, _ usage: [ProjectDB]) -> [DBInfo.Database] {
        guard let info, s.engine != "redis" else { return [] }
        let named = Set(usage.filter { uses($0, s) }.compactMap(\.database))
        return info.databases.filter { !system.contains($0.name) && !named.contains($0.name) }
    }

    static func notes(servers: [DBServer], info: [String: DBInfo], usage: [ProjectDB], services: [BrewService] = []) -> [Note] {
        var out: [Note] = []

        // A background service that failed: it keeps trying, or quietly isn't there.
        for b in services where b.failed {
            out.append(Note(tone: .critical, icon: "xmark.octagon", text: "\(b.name) failed to start\(b.exitCode.map { " (exit \($0))" } ?? ""); its log says why"))
        }

        // A project needs a server that is stopped: it will fail to connect until it is started. One note per port,
        // even when more than one tool has a server there (DBngin and Homebrew), and none if any of them is running.
        let stopped = Dictionary(grouping: servers.filter { !$0.running }, by: { "\($0.engine):\($0.port)" })
        for key in stopped.keys.sorted() {
            guard let group = stopped[key], let s = group.first, !servers.contains(where: { $0.running && $0.engine == s.engine && $0.port == s.port }) else { continue }
            let who = Set(usage.filter { uses($0, s) }.map(\.project)).sorted()
            guard !who.isEmpty else { continue }
            let tools = Set(group.map(\.source.rawValue)).sorted()
            out.append(Note(tone: .warning, icon: "exclamationmark.triangle",
                            text: "\(who.count > 3 ? "\(who.count) projects" : list(who)) \(who.count == 1 ? "uses" : "use") \(s.type) on :\(s.port), which is stopped\(tools.count > 1 ? " (\(list(tools)) each have one)" : "")",
                            detail: who.count > 3 ? list(who) : nil))
        }

        // A project points at a port where no server of that kind is set up.
        let missing = usage.filter { u in u.engine != "redis" || u.port != nil }.filter { u in !servers.contains { uses(u, $0) } }
        for (key, group) in Dictionary(grouping: missing, by: { "\($0.engine):\($0.port.map(String.init) ?? "")" }).sorted(by: { $0.key < $1.key }) {
            guard let u = group.first, let port = u.port else { continue }
            let who = Set(group.map(\.project)).sorted()
            out.append(Note(tone: .warning, icon: "questionmark.circle",
                            text: "\(list(who)) \(who.count == 1 ? "expects" : "expect") \(engineName(u.engine)) on :\(port), but none is set up there"))
            _ = key
        }

        // Lots of open connections: often a leak in a worker or a test run that never closed them.
        for s in servers where s.running {
            if let c = info[s.id]?.connections, c >= 100 {
                out.append(Note(tone: .warning, icon: "link", text: "\(s.type) has \(c) open connections"))
            }
        }

        // Databases nobody names: old test copies and leftovers, worth tidying when space matters.
        for s in servers where s.running {
            let left = unused(s, info[s.id], usage)
            if left.count >= 3 {
                let size = left.compactMap(\.bytes).reduce(0, +)
                out.append(Note(tone: .info, icon: "tray.full",
                                text: "\(left.count) databases on \(s.type) aren't named in any project's .env\(size > 0 ? " (\(Format.memory(size)))" : "")"))
            }
        }

        if out.isEmpty { out.append(Note(tone: .good, icon: "checkmark.circle", text: "Every project's database is running, and no service has failed")) }
        let rank: (Tone) -> Int = { [.critical: 0, .warning: 1][$0] ?? 2 }
        return out.enumerated().sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }.map(\.element)
    }

    static func engineName(_ e: String) -> String {
        ["postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "redis": "Redis", "mongodb": "MongoDB"][e] ?? e
    }
    /// "a", "a and b", "a, b and c".
    static func list(_ n: [String]) -> String {
        n.count <= 1 ? n.joined() : n.dropLast().joined(separator: ", ") + " and " + n.last!
    }
}
