import Foundation

/// Which coding agents worked on a project and when each last did, kept after the session timelines are gone.
public enum AgentUse {
    public struct Last: Sendable, Equatable { public let tool: String, at: Date; public init(tool: String, at: Date) { self.tool = tool; self.at = at } }
    /// Beside agents.json: project folder (or just its name, for a session started elsewhere) → agent → last active.
    public static let path = Paths.support + "/agents-used.json"
    public typealias Log = [String: [String: Date]]

    public static func read(_ file: String = path) -> Log {
        FileManager.default.contents(atPath: file).flatMap { try? JSONDecoder().decode(Log.self, from: $0) } ?? [:]
    }
    static func note(_ tool: String, in project: String, at: Date, _ log: inout Log) {
        if (log[project]?[tool] ?? .distantPast) < at { log[project, default: [:]][tool] = at }
    }
    /// What the timelines of earlier versions know.
    static func note(_ r: AgentRecord, _ log: inout Log) {
        guard let p = r.project else { return }
        let at = r.spans.last(where: \.working)?.to ?? r.spans.last?.to ?? r.ended ?? r.began
        note(r.tool, in: (r.folder as NSString).lastPathComponent == p ? r.folder : p, at: at, &log)
    }

    /// The agents used on a project, most recent first. Claude Code also keeps a folder of sessions per project: the
    /// dates of those files fill in for work from before Devtop watched. Only names and dates are looked at, never what
    /// the files say.
    public static func last(_ root: String, log: Log = read(), claude: String = NSHomeDirectory() + "/.claude/projects") -> [Last] {
        var found = log[root] ?? [:]
        for (tool, at) in log[(root as NSString).lastPathComponent] ?? [:] where (found[tool] ?? .distantPast) < at { found[tool] = at }
        let dir = claude + "/" + String(root.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let dates = ((try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "jsonl" }.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        if let d = dates.max(), (found["Claude Code"] ?? .distantPast) < d { found["Claude Code"] = d }
        return found.map { Last(tool: $0.key, at: $0.value) }.sorted { ($0.at, $1.tool) > ($1.at, $0.tool) }
    }
}
