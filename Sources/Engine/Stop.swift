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
    public static func isInteractive(_ p: Proc) -> Bool {
        if interactive.contains(p.name) { return true }
        // Some CLIs install as versioned binaries, so also check argv[0].
        let arg0 = p.command.split(separator: " ").first.map(String.init) ?? ""
        let tail = arg0.split(separator: "/").last.map(String.init) ?? arg0
        return interactive.contains(tail) || p.path.contains("/claude/") || (p.path.contains(".app/Contents/") && !p.path.contains("/Python.app/"))
    }
}
