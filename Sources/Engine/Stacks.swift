import Darwin
import Foundation

/// One command in a project's stack, such as the web server or a websocket server.
public struct StackPart: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var folder: String   // relative to the project root; "" is the root
    public var command: String
    public var port: UInt16?    // checked before starting; nil = not checked
    public var id: String { name }
    public init(name: String, folder: String = "", command: String, port: UInt16? = nil) {
        self.name = name; self.folder = folder; self.command = command; self.port = port
    }
}

public struct Stack: Codable, Hashable, Sendable, Identifiable {
    public var root: String
    public var parts: [StackPart]
    public var id: String { root }
    public var name: String { (root as NSString).lastPathComponent }
    public init(root: String, parts: [StackPart]) { self.root = root; self.parts = parts }
}

/// Suggests a stack from the files in a project. Nothing runs until the person saves and starts it.
public enum StackSuggest {
    public static func parts(root: String, registry: PortRegistry?) -> [StackPart] {
        let project = (root as NSString).lastPathComponent
        var ports = registry?.ports(for: project) ?? []
        func take(_ words: [String]) -> UInt16? {
            let i = ports.firstIndex { e in words.contains { e.service.lowercased().contains($0) } }
            return i.map { ports.remove(at: $0).port }
        }
        var out: [StackPart] = []
        // Procfiles say exactly what to run.
        for f in ["Procfile.dev", "Procfile"] {
            guard let text = try? String(contentsOfFile: root + "/" + f, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                guard let c = line.firstIndex(of: ":") else { continue }
                out.append(StackPart(name: String(line[..<c]).trimmingCharacters(in: .whitespaces), command: String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)))
            }
            if !out.isEmpty { return out }
        }
        let fm = FileManager.default
        // Laravel: the app, plus Reverb when it is installed.
        if fm.fileExists(atPath: root + "/artisan") {
            let composer = (try? String(contentsOfFile: root + "/composer.json", encoding: .utf8)) ?? ""
            let p = take(["octane", "laravel", "backend", "app", "api"])
            if composer.contains("laravel/octane") { out.append(.init(name: "app", command: "php artisan octane:start --watch" + (p.map { " --port=\($0)" } ?? ""), port: p)) }
            else { out.append(.init(name: "app", command: "php artisan serve" + (p.map { " --port=\($0)" } ?? ""), port: p)) }
            if composer.contains("laravel/reverb") {
                let r = take(["reverb", "websocket"])
                out.append(.init(name: "reverb", command: "php artisan reverb:start" + (r.map { " --port=\($0)" } ?? ""), port: r))
            }
            if script(root, "dev") != nil { out.append(.init(name: "vite", command: runner(root) + " run dev")) }
        } else if let dev = script(root, "dev") ?? script(root, "start") {
            out.append(js("web", root, "", dev, take(["frontend", "web", "next", "vite", "app"])))
        } else if fm.fileExists(atPath: root + "/manage.py") {
            let p = take(["backend", "api", "django", "app"])
            out.append(.init(name: "app", command: "python manage.py runserver" + (p.map { " \($0)" } ?? ""), port: p))
        }
        // Common sub-folders with their own package.json.
        for sub in ["frontend", "web", "admin", "client", "app", "backend", "api", "server"] where out.count < 6 {
            guard let dev = script(root + "/" + sub, "dev") ?? script(root + "/" + sub, "start") else { continue }
            out.append(js(sub, root + "/" + sub, sub, dev, take([sub, sub == "client" ? "frontend" : sub])))
        }
        if out.isEmpty, ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml"].contains(where: { fm.fileExists(atPath: root + "/" + $0) }) {
            out.append(.init(name: "containers", command: "docker compose up"))
        }
        return out
    }

    static func script(_ dir: String, _ name: String) -> String? {
        guard let d = FileManager.default.contents(atPath: dir + "/package.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = j["scripts"] as? [String: Any] else { return nil }
        return s[name] as? String
    }
    static func runner(_ dir: String) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir + "/pnpm-lock.yaml") { return "pnpm" }
        if fm.fileExists(atPath: dir + "/yarn.lock") { return "yarn" }
        if fm.fileExists(atPath: dir + "/bun.lockb") || fm.fileExists(atPath: dir + "/bun.lock") { return "bun" }
        return "npm"
    }
    /// The port goes on the command line the way each tool expects, so the server can't drift to another port.
    static func js(_ name: String, _ dir: String, _ folder: String, _ script: String, _ port: UInt16?) -> StackPart {
        let r = runner(dir), run = r == "npm" ? "npm run dev --" : "\(r) run dev"
        let base = script == self.script(dir, "dev") ? run : (r == "npm" ? "npm start --" : "\(r) start")
        guard let port else { return StackPart(name: name, folder: folder, command: base.replacingOccurrences(of: " --", with: "")) }
        let s = script.lowercased(), flag: String
        if s.contains("next ") || s.hasPrefix("next") { flag = " -p \(port)" }
        else if s.contains("vite") || s.contains("astro") { flag = " --port \(port) --strictPort" }
        else if s.contains("nuxt") || s.contains("expo") || s.contains("remix") { flag = " --port \(port)" }
        else { return StackPart(name: name, folder: folder, command: "PORT=\(port) " + base.replacingOccurrences(of: " --", with: ""), port: port) }
        return StackPart(name: name, folder: folder, command: base + flag, port: port)
    }
}

/// Saved stacks, in a private file.
public enum StackFile {
    public static var path = Paths.support + "/stacks.json"
    public static func load() -> [Stack] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        return (try? JSONDecoder().decode([Stack].self, from: d)) ?? []
    }
    public static func save(_ s: [Stack]) {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? e.encode(s) else { return }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600])
    }
}

/// Starts stack parts in their own session with output in a log file, and remembers what it started.
public final class StackRunner: @unchecked Sendable {
    public struct Started: Codable, Hashable, Sendable { public let root: String, part: String, pid: Int32, start: UInt64, log: String
        public var key: ProcKey { ProcKey(pid: pid, start: start) } }
    public enum Failure: Error, Equatable { case portTaken(UInt16, String), missingFolder(String), spawn(Int32) }

    public static var logs = Paths.logs
    private let file: String
    private let lock = NSLock()
    private var started: [Started]
    public init(file: String = Paths.support + "/running.json") {
        self.file = file
        started = (FileManager.default.contents(atPath: file)).flatMap { try? JSONDecoder().decode([Started].self, from: $0) } ?? []
        started = started.filter { Stop.alive($0.key) }
    }

    /// Parts this app started that are still running.
    public var running: [Started] { lock.lock(); defer { lock.unlock() }; started = started.filter { Stop.alive($0.key) }; return started }
    public func started(_ root: String, _ part: String) -> Started? { running.first { $0.root == root && $0.part == part } }
    public static func logPath(_ root: String, _ part: String) -> String {
        "\(logs)/\((root as NSString).lastPathComponent)/\(part.replacingOccurrences(of: "/", with: "-")).log"
    }

    /// `owner` names whoever already listens on a port, or nil when it is free.
    public func start(_ part: StackPart, in root: String, owner: (UInt16) -> String?) throws -> Started {
        if let p = part.port, let o = owner(p) { throw Failure.portTaken(p, o) }
        let dir = part.folder.isEmpty ? root : root + "/" + part.folder
        guard FileManager.default.fileExists(atPath: dir) else { throw Failure.missingFolder(dir) }
        let log = Self.logPath(root, part.name)
        try? FileManager.default.createDirectory(atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if FileManager.default.fileExists(atPath: log) { _ = try? FileManager.default.removeItem(atPath: log + ".1"); try? FileManager.default.moveItem(atPath: log, toPath: log + ".1") }
        FileManager.default.createFile(atPath: log, contents: Data("── \(Date()) · \(part.command)\n".utf8), attributes: [.posixPermissions: 0o600])

        // A login zsh that also reads .zshrc picks up the PATH a terminal has (nvm, Herd, Homebrew).
        // Not interactive: interactive shells ignore SIGTERM, so stopping would leave them behind.
        let shell = "/bin/zsh"
        let args = [shell, "-l", "-c", "[[ -r ~/.zshrc ]] && source ~/.zshrc >/dev/null 2>&1 </dev/null; " + part.command]
        var fa: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fa); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&fa); posix_spawnattr_destroy(&attr) }
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
        posix_spawn_file_actions_addchdir_np(&fa, dir)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var env = ProcessInfo.processInfo.environment
        env["FORCE_COLOR"] = "0"; env["NO_COLOR"] = "1"; env["TERM"] = "dumb"
        for k in env.keys where k.hasPrefix("DEVTOP_") || k.hasPrefix("__CF") || k == "XPC_SERVICE_NAME" { env[k] = nil }
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let argv = args.map { strdup($0) } + [nil]
        defer { envp.forEach { free($0) }; argv.forEach { free($0) } }
        var pid: pid_t = 0
        let r = posix_spawn(&pid, shell, &fa, &attr, argv, envp)
        guard r == 0 else { throw Failure.spawn(r) }
        // Reap it when it exits so it never lingers as a zombie of this app.
        DispatchQueue.global(qos: .utility).async { var st: Int32 = 0; waitpid(pid, &st, 0) }
        var key = Kernel.identity(pid)
        for _ in 0..<20 where key == nil { usleep(5_000); key = Kernel.identity(pid) }
        let s = Started(root: root, part: part.name, pid: pid, start: key?.start ?? 0, log: log)
        lock.lock(); started.append(s); let all = started; lock.unlock()
        persist(all)
        return s
    }

    /// Signals the part's whole process group (it was started as its own session), only if it is still the same process.
    @discardableResult
    public func stop(_ s: Started, force: Bool = false) -> Bool {
        guard Stop.alive(s.key) else { forget(s); return false }
        return killpg(s.pid, force ? SIGKILL : SIGTERM) == 0 || kill(s.pid, force ? SIGKILL : SIGTERM) == 0
    }

    public func forget(_ s: Started) { lock.lock(); started.removeAll { $0 == s }; let all = started; lock.unlock(); persist(all) }
    private func persist(_ all: [Started]) {
        if let d = try? JSONEncoder().encode(all) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600])
        }
    }
}
