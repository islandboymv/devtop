import Foundation

/// A coding agent Devtop can hand a problem to: how to find it and how to run it without a window.
public enum AgentCLI: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude, codex, gemini, opencode
    public var id: String { rawValue }
    public var name: String {
        switch self { case .claude: "Claude Code"; case .codex: "Codex"; case .gemini: "Gemini CLI"; case .opencode: "OpenCode" }
    }
    var places: [String] {
        let h = NSHomeDirectory()
        return [h + "/.local/bin/\(rawValue)", h + "/.claude/local/\(rawValue)", "/opt/homebrew/bin/\(rawValue)", "/usr/local/bin/\(rawValue)",
                h + "/.npm-global/bin/\(rawValue)", h + "/.bun/bin/\(rawValue)", h + "/.opencode/bin/\(rawValue)", h + "/.volta/bin/\(rawValue)"]
    }
    /// Where it is installed, if it is.
    public func binary(searchPath: String? = AgentCLI.loginPath) -> String? {
        let fm = FileManager.default
        if let p = places.first(where: { fm.isExecutableFile(atPath: $0) }) { return p }
        for dir in (searchPath ?? "").split(separator: ":") where fm.isExecutableFile(atPath: "\(dir)/\(rawValue)") { return "\(dir)/\(rawValue)" }
        return nil
    }
    public static var installed: [(AgentCLI, String)] { allCases.compactMap { a in a.binary().map { (a, $0) } } }

    /// The PATH a login shell has, so agents find node, php and the rest as they do in Terminal.
    public static let loginPath: String? = {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", "printf %s \"$PATH\""]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        let s = String(decoding: d, as: UTF8.self)
        return s.isEmpty ? nil : s
    }()

    /// The command that works on `prompt` in the current folder and may edit files and run the project's own tools.
    /// `devtop` is offered to it as an MCP server, so it can restart the project and read its logs.
    public func arguments(prompt: String, devtop: String?) -> [String] {
        switch self {
        case .claude:
            var a = ["-p", prompt, "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits",
                     "--allowedTools", (AgentFix.allowedCommands.map { "Bash(\($0):*)" } + ["Read", "Edit", "Write", "Glob", "Grep", "mcp__devtop"]).joined(separator: ",")]
            if let devtop {
                let cfg = #"{"mcpServers":{"devtop":{"command":"\#(devtop)","args":["mcp"]}}}"#
                a += ["--mcp-config", cfg]
            }
            return a
        case .codex:
            var a = ["exec", "--full-auto", "--skip-git-repo-check"]
            if let devtop { a += ["-c", "mcp_servers.devtop.command=\"\(devtop)\"", "-c", "mcp_servers.devtop.args=[\"mcp\"]"] }
            return a + [prompt]
        case .gemini: return ["-p", prompt, "--approval-mode", "auto_edit"]
        case .opencode: return ["run", prompt]
        }
    }
}

/// Handing a broken project to a coding agent, safely: Devtop snapshots the work first (the .env files git ignores
/// included), lets the agent fix it, then shows what changed and can put everything back.
public enum AgentFix {
    /// Commands the agent may run without asking: the project's package managers and frameworks, and reading git.
    static let allowedCommands = ["composer", "npm", "npx", "pnpm", "yarn", "bun", "php artisan", "php", "python -m pip", "pip", "uv",
                                  "bundle", "rails", "cargo", "go", "git status", "git diff", "git log", "ls", "cat", "head", "tail", "grep"]

    public struct Context: Sendable {
        public var project: String, root: String, part: String?, folder: String
        public var command: String?, port: UInt16?
        public var finding: String?          // Devtop's own diagnosis, when it has one
        public var output: [String]          // the last lines the part wrote
        public var problem: String?          // the person's own words
        public init(project: String, root: String, part: String?, folder: String, command: String?, port: UInt16?, finding: String?, output: [String], problem: String?) {
            self.project = project; self.root = root; self.part = part; self.folder = folder; self.command = command; self.port = port
            self.finding = finding; self.output = output; self.problem = problem
        }
    }

    public static func prompt(_ c: Context) -> String {
        var s = ""
        if let part = c.part, let command = c.command {
            s += "In the project \(c.project) (\(c.root)), the part \"\(part)\" runs `\(command)` in \(c.folder)"
            s += c.port.map { " and should listen on port \($0)" } ?? ""
            s += ". "
        } else {
            s += "This is the project \(c.project) (\(c.root)). "
        }
        if let p = c.problem, !p.isEmpty { s += "The developer says: \(p)\n" }
        else if c.part != nil { s += "It stopped or failed to start.\n" }
        if let f = c.finding { s += "Devtop's diagnosis: \(f)\n" }
        if !c.output.isEmpty { s += "\nIts last output:\n```\n" + c.output.suffix(40).joined(separator: "\n") + "\n```\n" }
        s += "\nFind the cause and fix it in the project. Keep the port and the start command unless they are the cause. "
        s += "Don't commit, push, or delete data. "
        if let part = c.part {
            s += "When you are done, use Devtop's start_project tool (project \(c.project), part \(part)) and read_logs to check that it runs. "
        }
        s += "End with two or three plain sentences: what was wrong, and what you changed."
        return s
    }

    // MARK: - Snapshots

    public struct Snapshot: Codable, Sendable, Equatable {
        public var commit: String?            // nil when the project isn't a git repository
        public var envFiles: [String: String] // path → contents, for .env files git doesn't track
    }

    /// The project as it is now. Uses a git commit Devtop keeps (refs/devtop/fixes/…) so nothing in the work changes.
    public static func snapshot(_ root: String, id: String) -> Snapshot {
        Snapshot(commit: Checkpoint.snapshot(root, ref: "refs/devtop/fixes/\(id)"), envFiles: envFiles(root))
    }

    /// .env files in the project and its apps, one folder deep (where monorepo apps keep theirs).
    static func envFiles(_ root: String) -> [String: String] {
        let fm = FileManager.default
        var dirs = [root]
        for d in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where !d.hasPrefix(".") && !["node_modules", "vendor"].contains(d) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root + "/" + d, isDirectory: &isDir), isDir.boolValue { dirs.append(root + "/" + d) }
        }
        var out: [String: String] = [:]
        for d in dirs {
            for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f == ".env" || f.hasPrefix(".env.") && !f.hasSuffix(".example") {
                if let s = try? String(contentsOfFile: d + "/" + f, encoding: .utf8) { out[d + "/" + f] = s }
            }
        }
        return out
    }

    public struct Change: Codable, Sendable, Hashable, Identifiable {
        public enum Kind: String, Codable, Sendable { case added, modified, deleted }
        public var path: String               // relative to the project
        public var kind: Kind
        public var added: Int, removed: Int
        public var id: String { path }
        public init(path: String, kind: Kind, added: Int, removed: Int) { self.path = path; self.kind = kind; self.added = added; self.removed = removed }
    }

    /// What differs between two snapshots.
    public static func changes(_ root: String, from a: Snapshot, to b: Snapshot) -> [Change] {
        var out: [Change] = []
        if let x = a.commit, let y = b.commit, x != y {
            let counts = Checkpoint.git(root, ["diff", "--numstat", x, y]) ?? ""
            var lines: [String: (Int, Int)] = [:]
            for l in counts.split(separator: "\n") {
                let p = l.split(separator: "\t", maxSplits: 2)
                if p.count == 3 { lines[String(p[2])] = (Int(p[0]) ?? 0, Int(p[1]) ?? 0) }
            }
            for l in (Checkpoint.git(root, ["diff", "--name-status", "--no-renames", x, y]) ?? "").split(separator: "\n") {
                let p = l.split(separator: "\t", maxSplits: 1)
                guard p.count == 2 else { continue }
                let path = String(p[1]), n = lines[path] ?? (0, 0)
                let kind: Change.Kind = p[0] == "A" ? .added : p[0] == "D" ? .deleted : .modified
                out.append(Change(path: path, kind: kind, added: n.0, removed: n.1))
            }
        }
        for path in Set(a.envFiles.keys).union(b.envFiles.keys).sorted() where a.envFiles[path] != b.envFiles[path] {
            let rel = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
            let old = a.envFiles[path]?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
            let new = b.envFiles[path]?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
            let gone = Set(old).subtracting(new).count, came = Set(new).subtracting(old).count
            out.append(Change(path: rel, kind: a.envFiles[path] == nil ? .added : b.envFiles[path] == nil ? .deleted : .modified, added: came, removed: gone))
        }
        return out
    }

    /// The change to one file, as a unified diff.
    public static func diff(_ root: String, from a: Snapshot, to b: Snapshot, path: String) -> String {
        if let x = a.commit, let y = b.commit, let d = Checkpoint.git(root, ["diff", "--no-color", x, y, "--", path]), !d.isEmpty { return d }
        let full = root + "/" + path
        let old = a.envFiles[full] ?? "", new = b.envFiles[full] ?? ""
        let o = old.split(separator: "\n", omittingEmptySubsequences: false), n = new.split(separator: "\n", omittingEmptySubsequences: false)
        // .env files: values hidden, so a diff shown on screen never reveals a secret.
        func mask(_ l: Substring) -> String { l.firstIndex(of: "=").map { String(l[..<$0]) + "=…" } ?? String(l) }
        return (o.filter { !n.contains($0) }.map { "-" + mask($0) } + n.filter { !o.contains($0) }.map { "+" + mask($0) }).joined(separator: "\n")
    }

    /// Puts the project back as it was in `before`: changed files restored, added files removed, .env files rewritten.
    public static func undo(_ root: String, before: Snapshot, after: Snapshot) throws {
        let fm = FileManager.default
        for c in changes(root, from: before, to: after) {
            let full = root + "/" + c.path
            if before.envFiles[full] != nil || after.envFiles[full] != nil {
                if let old = before.envFiles[full] { try old.write(toFile: full, atomically: true, encoding: .utf8) } else { try? fm.removeItem(atPath: full) }
                continue
            }
            switch c.kind {
            case .added: try? fm.removeItem(atPath: full)
            case .modified, .deleted:
                guard let x = before.commit, Checkpoint.git(root, ["restore", "--source=\(x)", "--worktree", "--", c.path]) != nil else {
                    throw Checkpoint.Failure("Couldn't put back \(c.path).")
                }
            }
        }
    }

    // MARK: - Reading what the agent does

    public struct Step: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, Sendable { case read, edit, run, check, say, error }
        public var kind: Kind
        public var text: String
        public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    }

    /// One line of the agent's output, as a step to show (nil for lines that say nothing worth showing), and its final
    /// words when the line is the result.
    public static func read(_ line: String, agent: AgentCLI, root: String) -> (step: Step?, result: String?) {
        guard agent == .claude else {
            let t = line.trimmingCharacters(in: .whitespaces)
            return (t.isEmpty ? nil : Step(.say, String(t.prefix(300))), nil)
        }
        guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return (nil, nil) }
        func short(_ p: String) -> String { p.hasPrefix(root + "/") ? String(p.dropFirst(root.count + 1)) : p }
        switch o["type"] as? String {
        case "result":
            let text = o["result"] as? String
            return ((o["is_error"] as? Bool) == true ? Step(.error, text ?? "The agent stopped with an error.") : nil, text)
        case "assistant":
            let content = (o["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for c in content {
                if c["type"] as? String == "tool_use" {
                    let name = c["name"] as? String ?? "", input = c["input"] as? [String: Any] ?? [:]
                    let path = (input["file_path"] as? String).map(short) ?? (input["path"] as? String).map(short) ?? (input["pattern"] as? String) ?? ""
                    switch name {
                    case "Read": return (Step(.read, "Read \(path)"), nil)
                    case "Glob", "Grep": return (Step(.read, "Searched for \(path)"), nil)
                    case "Edit", "MultiEdit", "Write": return (Step(.edit, "\(name == "Write" ? "Wrote" : "Edited") \(path)"), nil)
                    case "Bash": return (Step(.run, "Ran \((input["command"] as? String ?? "").prefix(160))"), nil)
                    case let n where n.hasPrefix("mcp__devtop__"):
                        let tool = n.dropFirst("mcp__devtop__".count).replacingOccurrences(of: "_", with: " ")
                        return (Step(.check, "Devtop: \(tool)\((input["part"] as? String).map { " · \($0)" } ?? "")"), nil)
                    default: return (Step(.run, name), nil)
                    }
                }
                if c["type"] as? String == "text", let t = c["text"] as? String, !t.isEmpty {
                    return (Step(.say, String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))), nil)
                }
            }
            return (nil, nil)
        default: return (nil, nil)
        }
    }
}

/// One time an agent was asked to fix something, kept so the Agents screen can list them and undo one later.
public struct FixRun: Codable, Sendable, Identifiable, Equatable {
    public enum Status: String, Codable, Sendable { case running, done, failed, stopped, undone }
    public var id: String
    public var root: String, project: String, part: String?
    public var agent: AgentCLI
    public var problem: String
    public var started: Date, ended: Date?
    public var status: Status
    public var steps: [AgentFix.Step]
    public var summary: String?
    public var before: AgentFix.Snapshot?, after: AgentFix.Snapshot?
    public var changes: [AgentFix.Change]
    public init(id: String = UUID().uuidString, root: String, project: String, part: String?, agent: AgentCLI, problem: String, started: Date = Date()) {
        self.id = id; self.root = root; self.project = project; self.part = part; self.agent = agent; self.problem = problem
        self.started = started; status = .running; steps = []; changes = []
    }
}

public enum FixRuns {
    public static var path = Paths.support + "/fixes.json"
    public static func load() -> [FixRun] {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder.devtop.decode([FixRun].self, from: $0) } ?? []
    }
    /// Keeps the newest 50.
    public static func save(_ runs: [FixRun]) {
        let keep = Array(runs.sorted { $0.started > $1.started }.prefix(50))
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let d = try? JSONEncoder.devtop.encode(keep) { FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600]) }
    }
}
