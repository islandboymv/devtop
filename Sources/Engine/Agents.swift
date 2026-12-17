import Foundation

/// A running coding agent and everything it has started. Only process data is used; conversations are never read.
public struct AgentSession: Identifiable, Sendable {
    public let proc: Proc, tool: String
    public let children: [Proc] // everything below it, not including itself
    public init(proc: Proc, tool: String, children: [Proc]) { self.proc = proc; self.tool = tool; self.children = children }
    public var id: ProcKey { proc.key }
    public var cpu: Double { children.reduce(proc.cpu ?? 0) { $0 + ($1.cpu ?? 0) } }
    public var memory: UInt64 { children.reduce(proc.memory ?? 0) { $0 + ($1.memory ?? 0) } }
    public var ports: [UInt16] { Set(children.flatMap(\.listeners).map(\.port)).filter(Self.served).sorted() }
    /// A port someone opens: not one of the temporary ports macOS hands out (49152 and up), which language servers,
    /// debuggers and test runners take for themselves.
    public static func served(_ port: UInt16) -> Bool { port < 49152 }
    public var working: Bool { cpu > 3 }
    /// The agent's own project; when it runs outside one (started from the home folder, say), the project most of its processes run in;
    /// failing that, the folder it was started in, as a terminal names its tab.
    public var projectRoot: String? { proc.projectRoot ?? Self.mostCommon(children.compactMap(\.projectRoot)) ?? Self.workFolder(proc.cwd) }
    /// A folder worth naming a session after: not the home folder or the disk's root, and not a hidden, system or temporary folder.
    public static func workFolder(_ cwd: String) -> String? {
        let home = NSHomeDirectory(), c = cwd.hasSuffix("/") && cwd.count > 1 ? String(cwd.dropLast()) : cwd
        guard c.hasPrefix("/"), c != "/", c != home, !c.contains("/."),
              !["/private/", "/tmp/", "/var/", "/System/", "/Library/", "/Applications/", "/opt/", "/usr/", home + "/Library/"].contains(where: { (c + "/").hasPrefix($0) }) else { return nil }
        return c
    }
    public var project: String? { projectRoot.map { ($0 as NSString).lastPathComponent } }
    private static func mostCommon(_ roots: [String]) -> String? {
        let counts = Dictionary(roots.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    private static let tools: [String: String] = ["claude": "Claude Code", "codex": "Codex", "gemini": "Gemini CLI", "aider": "Aider", "opencode": "OpenCode",
                                                  "cursor-agent": "Cursor Agent", "goose": "Goose", "amp": "Amp", "copilot": "Copilot CLI", "droid": "Droid"]
    private static let names: Set<String> = Set(tools.keys)
    static func tool(_ p: Proc) -> String? {
        // Nearly every process is ruled out here without touching its command line.
        let versionNamed = p.name.utf8.first.map { $0 >= 48 && $0 <= 57 } ?? false, runtime = RuntimeLabel.isRuntime(p.name)
        guard versionNamed || runtime || names.contains(p.name) || names.contains(p.label) else { return nil }
        // Desktop apps and their helpers aren't sessions. A command-line agent can come as an .app too, kept in a hidden
        // folder (~/.local/share/claude/versions/…/claude.app): that one is.
        guard !p.path.contains(".app/Contents/") || p.path.contains("/.") else { return nil }
        let arg0 = p.command.split(separator: " ", maxSplits: 1).first.map { ($0 as Substring).split(separator: "/").last.map(String.init) ?? "" } ?? ""
        // The same programs run as helpers too (a browser extension's native host, an MCP server); those aren't sessions.
        let args = p.command.split(separator: " ").dropFirst()
        if args.contains(where: { $0.hasSuffix("native-host") }) || args.first(where: { !$0.hasPrefix("-") }) == "mcp" { return nil }
        if let t = tools[p.name.lowercased()] ?? tools[p.label.lowercased()] ?? tools[arg0.lowercased()] { return t }
        // Installed as a script: "node /path/bin/codex"
        guard runtime, let s = p.command.split(separator: " ").dropFirst().first(where: { !$0.hasPrefix("-") }),
              let f = s.split(separator: "/").last else { return nil }
        return tools[(String(f) as NSString).deletingPathExtension.lowercased()]
    }

    public static func all(_ procs: [Proc]) -> [AgentSession] {
        let found = procs.compactMap { p in tool(p).map { (p, $0) } }
        guard !found.isEmpty else { return [] }
        let byPid = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), ids = Set(found.map { $0.0.pid })
        return found.filter { p, _ in // an agent's own helpers are not separate sessions
            var up = p.ppid, n = 0
            while let x = byPid[up], n < 64 { if ids.contains(x.pid) { return false }; up = x.ppid; n += 1 }
            return true
        }.map { p, t in AgentSession(proc: p, tool: t, children: ProcTree.subtree(of: p.key, in: procs).filter { $0.key != p.key }) }
            .sorted { ($0.project ?? "~", $0.proc.pid) < ($1.project ?? "~", $1.proc.pid) }
    }
}
