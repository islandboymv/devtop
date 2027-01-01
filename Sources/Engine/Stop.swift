import Darwin

public enum Stop {
    public enum Result: Equatable { case sent, gone, refused, failed(Int32) }

    /// Signals only if the PID still belongs to the same process. Never signals pid 0/1 or this app.
    public static func signal(_ key: ProcKey, force: Bool) -> Result {
        guard key.pid > 1, key.pid != getpid() else { return .refused }
        guard Kernel.identity(key.pid) == key else { return .gone }
        if kill(key.pid, force ? SIGKILL : SIGTERM) == 0 { return .sent }
        return errno == ESRCH ? .gone : .failed(errno)
    }

    public static func alive(_ key: ProcKey) -> Bool { Kernel.identity(key.pid) == key }

    /// Shells, editors and coding agents: left alone when stopping a whole project.
    public static let interactive: Set<String> = ["zsh", "bash", "sh", "fish", "-zsh", "login", "tmux", "vim", "nvim",
                                                  "emacs", "claude", "codex", "ssh", "screen"]
    /// A terminal's shell, or a command that only keeps the Mac awake: nothing of the project itself.
    public static func isIdle(_ p: Proc) -> Bool { ["caffeinate", "zsh", "bash", "sh", "fish", "-zsh", "login", "tmux", "screen"].contains(p.name) }
    /// git and gh, and whatever they started: they look at a project or sync it and are gone, so a project isn't running
    /// because of them. Devtop's own checks are among these.
    public static func passing(_ procs: [Proc]) -> Set<Int32> {
        // git and gh come and go, and so do Devtop's own checks, with whatever they start.
        var out = Set(procs.filter { $0.name == "git" || $0.name == "gh" || $0.name.hasPrefix("git-") || isCheck($0.command) }.map(\.pid))
        guard !out.isEmpty else { return out }
        let children = Dictionary(grouping: procs, by: \.ppid)
        var next = Array(out)
        while let p = next.popLast() { for c in children[p] ?? [] where out.insert(c.pid).inserted { next.append(c.pid) } }
        return out
    }
    private static let mark = Array((": " + Shell.checkMark + ";").utf8)
    /// Compared as bytes: this reads every command line on the Mac at each refresh, on the main thread, and `contains`
    /// goes by characters, which takes about 30 times as long.
    static func isCheck(_ command: String) -> Bool {
        var c = command
        return c.withUTF8 { b in b.count >= mark.count && memmem(b.baseAddress!, b.count, mark, mark.count) != nil }
    }
    public static func isInteractive(_ p: Proc) -> Bool {
        if interactive.contains(p.name) { return true }
        // Some CLIs install as versioned binaries, so also check argv[0].
        let arg0 = p.command.split(separator: " ").first.map(String.init) ?? ""
        let tail = arg0.split(separator: "/").last.map(String.init) ?? arg0
        return interactive.contains(tail) || p.path.contains("/claude/") || (p.path.contains(".app/Contents/") && !p.path.contains("/Python.app/"))
    }
}
