import Foundation

/// What a coding agent did while this app watched: when it worked, which ports it opened and what it started.
public struct AgentRecord: Codable, Identifiable, Sendable, Equatable {
    public struct Span: Codable, Sendable, Equatable { public var from: Date, to: Date, working: Bool }
    public struct Child: Codable, Sendable, Equatable, Hashable { public let pid: Int32, start: UInt64, label: String; public var ports: [UInt16] }
    public let pid: Int32, start: UInt64
    public let tool: String, project: String?, folder: String
    public var ended: Date?
    public var spans: [Span] = []
    public var ports: [UInt16] = []
    public var children: [Child] = []   // everything it started, most recent last (capped)
    public var id: String { "\(pid):\(start)" }
    public var began: Date { Date(timeIntervalSince1970: Double(start) / 1e6) }
    public var workingSeconds: Double { spans.filter(\.working).reduce(0) { $0 + $1.to.timeIntervalSince($1.from) } }
}

/// A process still running after the agent that started it ended, or one living in an agent's scratch folder.
public struct Leftover: Identifiable, Sendable, Equatable {
    public let proc: Proc, reason: String
    public var id: ProcKey { proc.key }
    /// Ports and rough memory count too, so a leftover whose port is found later is republished.
    public static func == (a: Leftover, b: Leftover) -> Bool {
        a.proc.key == b.proc.key && a.reason == b.reason && a.proc.listeners == b.proc.listeners && (a.proc.memory ?? 0) >> 23 == (b.proc.memory ?? 0) >> 23
    }
}

public final class AgentTracker: @unchecked Sendable {
    public private(set) var records: [AgentRecord] = []
    private let file: String?
    private var owner: [ProcKey: String] = [:]   // child → record id
    public init(file: String? = nil) {
        self.file = file
        if let file, let d = FileManager.default.contents(atPath: file), let r = try? JSONDecoder().decode([AgentRecord].self, from: d) {
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            records = r.filter { ($0.ended ?? Date()) > cutoff }
            for rec in records { for c in rec.children { owner[ProcKey(pid: c.pid, start: c.start)] = rec.id } }
        }
    }

    /// Feed every full sample. Returns true when something visible changed.
    @discardableResult
    public func update(_ sessions: [AgentSession], now: Date = Date()) -> Bool {
        var changed = false
        let live = Dictionary(sessions.map { ("\($0.proc.pid):\($0.proc.key.start)", $0) }, uniquingKeysWith: { a, _ in a })
        for s in sessions {
            let id = "\(s.proc.pid):\(s.proc.key.start)"
            var i = records.firstIndex { $0.id == id }
            if i == nil {
                records.append(AgentRecord(pid: s.proc.pid, start: s.proc.key.start, tool: s.tool, project: s.proc.project, folder: s.proc.cwd))
                i = records.count - 1; changed = true
            }
            var r = records[i!]
            if let last = r.spans.last, last.working == s.working, now.timeIntervalSince(last.to) < 120 { r.spans[r.spans.count - 1].to = now }
            else { r.spans.append(.init(from: r.spans.last?.to ?? now, to: now, working: s.working)); changed = true }
            if r.spans.count > 400 { r.spans.removeFirst(r.spans.count - 400) }
            for c in s.children {
                owner[c.key] = id
                let ports = Set(c.listeners.map(\.port)).sorted()
                if let j = r.children.firstIndex(where: { $0.pid == c.pid && $0.start == c.key.start }) {
                    if r.children[j].ports != ports, !ports.isEmpty { r.children[j].ports = ports; changed = true }
                } else if !Stop.isInteractive(c) || !ports.isEmpty {
                    r.children.append(.init(pid: c.pid, start: c.key.start, label: c.label, ports: ports)); changed = true
                }
            }
            if r.children.count > 200 { r.children.removeFirst(r.children.count - 200) }
            let ports = Set(r.ports).union(s.ports).sorted()
            if ports != r.ports { r.ports = ports; changed = true }
            records[i!] = r
        }
        for i in records.indices where records[i].ended == nil && live[records[i].id] == nil {
            records[i].ended = now; changed = true
        }
        if records.count > 300 { records.removeFirst(records.count - 300) }
        return changed
    }

    /// Processes that outlived the agent that started them, plus anything running from an agent's temporary folder.
    public func leftovers(_ procs: [Proc]) -> [Leftover] {
        let ended = Dictionary(records.filter { $0.ended != nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let liveAgents = Set(records.filter { $0.ended == nil }.map(\.id))
        var out: [Leftover] = [], alive = Set<ProcKey>()
        for p in procs where p.pid > 1 && !p.zombie {
            alive.insert(p.key)
            // Cheap checks first: almost every process fails both of these.
            let owned = owner[p.key]
            guard owned != nil || (p.ppid == 1 && Self.scratch(p.cwd)) else { continue }
            guard !Stop.isInteractive(p) else { continue }
            if let id = owned, !liveAgents.contains(id), let r = ended[id] {
                out.append(.init(proc: p, reason: "Started by \(r.tool)\(r.project.map { " in \($0)" } ?? ""), which ended \(Self.ago(r.ended!))"))
            } else if p.ppid == 1, Self.scratch(p.cwd) {
                out.append(.init(proc: p, reason: "Running from a coding agent's temporary folder with no parent"))
            }
        }
        if owner.count > alive.count { owner = owner.filter { alive.contains($0.key) } }
        return out.sorted { ($0.proc.listeners.isEmpty ? 1 : 0, $0.proc.key.start) < ($1.proc.listeners.isEmpty ? 1 : 0, $1.proc.key.start) }
    }

    /// Terminal coding agents keep per-session scratch folders under the temporary directory.
    public static func scratch(_ cwd: String) -> Bool {
        guard cwd.hasPrefix("/private/") || cwd.hasPrefix("/tmp/") else { return false }
        let c = cwd.lowercased()
        return (c.hasPrefix("/private/tmp/") || c.hasPrefix("/tmp/") || c.hasPrefix("/private/var/folders/"))
            && ["claude-", "codex", "/scratchpad", "gemini-", "aider"].contains(where: c.contains)
    }

    public func save() {
        guard let file, let d = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600])
    }

    static func ago(_ d: Date) -> String {
        let s = Int(-d.timeIntervalSinceNow)
        return s < 120 ? "just now" : s < 7200 ? "\(s / 60) minutes ago" : s < 172800 ? "\(s / 3600) hours ago" : "\(s / 86400) days ago"
    }
}
