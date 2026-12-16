import Foundation

public struct GitInfo: Sendable, Equatable {
    public var branch = "", changed = 0, untracked = 0, ahead = 0, behind = 0
    public var remote: URL?
    /// False when these are the sums of several repositories in the folder, or of a bigger one it is part of.
    public var own = true
    public init(branch: String = "", changed: Int = 0, untracked: Int = 0, ahead: Int = 0, behind: Int = 0, remote: URL? = nil) {
        self.branch = branch; self.changed = changed; self.untracked = untracked; self.ahead = ahead; self.behind = behind; self.remote = remote
    }
    public var dirty: Bool { changed + untracked > 0 }
    public var summary: String {
        var p = [branch]
        if changed + untracked > 0 { p.append("\(changed + untracked) changed") }
        if ahead > 0 { p.append("↑\(ahead)") }
        if behind > 0 { p.append("↓\(behind)") }
        return p.joined(separator: " · ")
    }
}

public enum Git {
    /// Read-only: no optional locks, no fsmonitor hooks, never fetches.
    /// The checked-out branch, read from .git/HEAD without running git (worktrees included). Nil when detached.
    public static func branch(_ root: String) -> String? {
        var gitDir = root + "/.git"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: gitDir, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue, let t = try? String(contentsOfFile: gitDir, encoding: .utf8), t.hasPrefix("gitdir: ") {
            let p = t.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            gitDir = p.hasPrefix("/") ? p : root + "/" + p
        }
        guard let head = try? String(contentsOfFile: gitDir + "/HEAD", encoding: .utf8), head.hasPrefix("ref: refs/heads/") else { return nil }
        return head.dropFirst(16).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// When the checked-out commit was made, and its subject line.
    public static func lastCommit(_ root: String) -> (date: Date, subject: String)? {
        guard let out = run(["-C", root, "log", "-1", "--format=%ct%x09%s"]) else { return nil }
        let p = out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", maxSplits: 1)
        guard p.count == 2, let t = Double(p[0]) else { return nil }
        return (Date(timeIntervalSince1970: t), String(p[1]))
    }

    /// A project's git in one line, also when its folder holds several repositories or is part of a bigger one.
    public static func project(_ root: String) -> GitInfo? {
        if let g = info(root) { return g }
        let repos = GitRepo.find(root)
        let all = repos.compactMap { r -> GitInfo? in
            guard r.kind == .enclosing else { return info(r.root) }
            return run(["-C", r.root, "-c", "core.fsmonitor=false", "status", "--porcelain=v2", "--branch", "--", r.scope]).map(parse)
        }
        guard let first = all.first else { return nil }
        var g = first; g.own = false; g.remote = all.count == 1 ? first.remote : nil
        if all.count > 1 {
            g.branch = "\(all.count) repositories"
            g.changed = all.reduce(0) { $0 + $1.changed }; g.untracked = all.reduce(0) { $0 + $1.untracked }
            g.ahead = all.reduce(0) { $0 + $1.ahead }; g.behind = all.reduce(0) { $0 + $1.behind }
        }
        return g
    }

    public static func info(_ root: String) -> GitInfo? {
        guard FileManager.default.fileExists(atPath: root + "/.git"),
              let out = run(["-C", root, "-c", "core.fsmonitor=false", "status", "--porcelain=v2", "--branch"]) else { return nil }
        var g = parse(out)
        // Reading .git/config saves starting a second git on every refresh; worktrees (.git is a file) fall back to git.
        if let r = originURL(root) ?? run(["-C", root, "config", "--get", "remote.origin.url"]) { g.remote = web(r.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return g
    }

    /// `url` of `[remote "origin"]` in .git/config; nil when there is no readable config or no origin.
    static func originURL(_ root: String) -> String? {
        guard let text = try? String(contentsOfFile: root + "/.git/config", encoding: .utf8) else { return nil }
        return originURL(config: text)
    }

    static func originURL(config text: String) -> String? {
        var inOrigin = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("[") { inOrigin = l.replacingOccurrences(of: " ", with: "") == "[remote\"origin\"]"; continue }
            if inOrigin, let eq = l.firstIndex(of: "="), l[..<eq].trimmingCharacters(in: .whitespaces).lowercased() == "url" {
                return l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func parse(_ s: String) -> GitInfo {
        var g = GitInfo()
        for l in s.split(separator: "\n") {
            if l.hasPrefix("# branch.head ") { g.branch = String(l.dropFirst(14)) }
            else if l.hasPrefix("# branch.ab ") {
                let p = l.dropFirst(12).split(separator: " ")
                if p.count == 2 { g.ahead = Int(p[0].dropFirst()) ?? 0; g.behind = Int(p[1].dropFirst()) ?? 0 }
            } else if l.hasPrefix("?") { g.untracked += 1 } else if !l.hasPrefix("#") { g.changed += 1 }
        }
        return g
    }

    /// Web page for a remote. Credentials embedded in the URL are dropped.
    static func web(_ r: String) -> URL? {
        var s = r
        if !s.contains("://"), let at = s.firstIndex(of: "@"), let c = s[at...].firstIndex(of: ":") {
            s = "https://" + s[s.index(after: at)..<c] + "/" + s[s.index(after: c)...]
        }
        if s.hasSuffix(".git") { s.removeLast(4) }
        guard let u = URLComponents(string: s), let h = u.host, ["https", "http", "ssh", "git"].contains(u.scheme ?? "") else { return nil }
        return URL(string: "https://\(h)\(u.path)")
    }

    static func run(_ args: [String], timeout: Double = 4) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: GitCLI.binary); p.arguments = args
        p.environment = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/opt/homebrew/bin"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        let ended = p.signalsEnd()
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        ended.wait(); kill.cancel()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
