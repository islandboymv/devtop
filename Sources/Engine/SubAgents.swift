import Foundation

/// Agents a Claude Code session started (subagents). They run inside the session's own process, so the process list
/// can't show them; Claude Code keeps a small description of each beside the session's transcript. Only those
/// descriptions and file times are read, never the conversations.
public struct SubAgent: Identifiable, Sendable, Equatable {
    public let id: String
    public let task: String       // the short description it was given: "Build Tests tab"
    public let kind: String       // "general-purpose", "Explore", a custom agent's name
    public let model: String?
    public let started: Date
    public let lastActive: Date
    public let worktree: String?  // its own copy of the repo, when it has one
    public let branch: String?
    public var changed: Int?      // uncommitted files in its worktree
    public var commits: Int?      // commits on its branch not in the session's branch

    /// Still writing within the last minute and a half.
    public func working(now: Date = Date()) -> Bool { now.timeIntervalSince(lastActive) < 90 }

    public init(id: String, task: String, kind: String, model: String?, started: Date, lastActive: Date, worktree: String?, branch: String?, changed: Int? = nil, commits: Int? = nil) {
        self.id = id; self.task = task; self.kind = kind; self.model = model; self.started = started; self.lastActive = lastActive
        self.worktree = worktree; self.branch = branch; self.changed = changed; self.commits = commits
    }
}

public enum SubAgents {
    /// Where Claude Code keeps a folder's sessions: the path with everything but letters and digits made "-".
    public static func projectFolder(_ cwd: String, home: String = NSHomeDirectory()) -> String {
        home + "/.claude/projects/" + String(cwd.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : "-" })
    }

    /// The agents started by the Claude Code session running in `cwd` since `since` (the session's start), newest first.
    /// When two sessions share a folder, each is shown the agents started while it ran.
    public static func of(cwd: String, since: Date, home: String = NSHomeDirectory(), withGit: Bool = true) -> [SubAgent] {
        let fm = FileManager.default, base = projectFolder(cwd, home: home)
        guard let sessions = try? fm.contentsOfDirectory(atPath: base) else { return [] }
        var found: [SubAgent] = []
        for s in sessions {
            let dir = base + "/" + s + "/subagents"
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for f in files where f.hasSuffix(".meta.json") {
                let id = String(f.dropLast(".meta.json".count))
                let meta = dir + "/" + f, log = dir + "/" + id + ".jsonl"
                guard let started = modified(meta), started >= since.addingTimeInterval(-5),
                      let data = fm.contents(atPath: meta), let a = parse(data, id: id, started: started, lastActive: modified(log) ?? started) else { continue }
                found.append(a)
            }
        }
        found.sort { $0.started > $1.started }
        guard withGit else { return found }
        let base_ = Git.branch(cwd)
        return found.map { a in
            var a = a
            guard let w = a.worktree, fm.fileExists(atPath: w) else { return a }
            // git runs only while the agent works; a finished one keeps the figures it ended with.
            let key = a.id + "|" + w
            if !a.working(), let c = cached(key) { a.changed = c.changed; a.commits = c.commits; return a }
            a.changed = Git.info(w).map { $0.changed + $0.untracked }
            if let b = a.branch, let main = base_ { a.commits = Git.count(cwd, "\(main)..\(b)") }
            let figures = (a.changed, a.commits)
            cacheLock.lock(); gitCache[key] = figures; cacheLock.unlock()
            return a
        }
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var gitCache: [String: (changed: Int?, commits: Int?)] = [:]
    private static func cached(_ key: String) -> (changed: Int?, commits: Int?)? { cacheLock.lock(); defer { cacheLock.unlock() }; return gitCache[key] }

    static func parse(_ data: Data, id: String, started: Date, lastActive: Date) -> SubAgent? {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let task = (j["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return SubAgent(id: id.hasPrefix("agent-") ? String(id.dropFirst(6)) : id,
                        task: task?.isEmpty == false ? task! : "Agent",
                        kind: j["agentType"] as? String ?? "agent",
                        model: (j["model"] as? String).map(modelName),
                        started: started, lastActive: max(started, lastActive),
                        worktree: j["worktreePath"] as? String, branch: j["worktreeBranch"] as? String)
    }

    /// "claude-opus-5-5" → "Opus 5.5".
    public static func modelName(_ id: String) -> String {
        let p = id.split(separator: "-").map(String.init)
        guard p.count >= 3, p[0] == "claude" else { return id }
        let nums = p.dropFirst(2).prefix { Int($0) != nil && $0.count <= 2 }
        return p[1].capitalized + (nums.isEmpty ? "" : " " + nums.joined(separator: "."))
    }

    static func modified(_ path: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }
}

extension Git {
    /// How many commits `range` ("a..b") has; nil when git can't tell.
    public static func count(_ root: String, _ range: String) -> Int? {
        run(["-C", root, "rev-list", "--count", range]).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
