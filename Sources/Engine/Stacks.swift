import Darwin
import Foundation

/// One command in a project's stack, such as the web server or a websocket server.
public struct StackPart: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var folder: String   // relative to the project root; "" is the root
    public var command: String
    public var port: UInt16?    // checked before starting; nil = not checked
    /// Extra environment variables for this command only.
    public var env: [String: String]?
    /// The path checked to see that it answers, such as "/up"; nil checks "/".
    public var health: String?
    /// More ports the same process serves, such as an identity server's admin console beside its main port. They count
    /// as this part's own when ports are handed out and checked; whether it is running is still told by `port`.
    public var extraPorts: [UInt16]?
    /// Parts of the same project that must be ready before this one starts, by name (an app after its identity server).
    public var after: [String]?
    /// Ports that must accept connections before this part starts, such as a database Devtop doesn't run.
    public var waitFor: [UInt16]?
    /// Restart it when the code in its folder changes, for processes that load the code once and keep it, such as
    /// Laravel's queue:work or Horizon. Devtop's window does the watching (CodeWatch).
    public var watch: Bool?
    /// Extra folders to skip when watching, relative to this part's folder.
    public var watchIgnore: [String]?
    public var id: String { name }
    public init(name: String, folder: String = "", command: String, port: UInt16? = nil, env: [String: String]? = nil) {
        self.name = name; self.folder = folder; self.command = command; self.port = port; self.env = env?.isEmpty == true ? nil : env
    }
    private enum CodingKeys: String, CodingKey { case name, folder, command, port, env, health, extraPorts, after, waitFor, watch, watchIgnore }
    /// A part written by hand or by an older Devtop may leave out its folder: that is the project's root.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        command = try c.decode(String.self, forKey: .command)
        port = try c.decodeIfPresent(UInt16.self, forKey: .port)
        env = try c.decodeIfPresent([String: String].self, forKey: .env)
        health = try c.decodeIfPresent(String.self, forKey: .health)
        // Lists written by hand may be wrong without losing the part: what can't be read is left out.
        extraPorts = (try? c.decodeIfPresent([UInt16].self, forKey: .extraPorts)).flatMap { $0.isEmpty ? nil : $0 }
        after = (try? c.decodeIfPresent([String].self, forKey: .after)).flatMap { $0.isEmpty ? nil : $0 }
        waitFor = (try? c.decodeIfPresent([UInt16].self, forKey: .waitFor)).flatMap { $0.isEmpty ? nil : $0 }
        watchIgnore = (try? c.decodeIfPresent([String].self, forKey: .watchIgnore)).flatMap { $0.isEmpty ? nil : $0 }
        watch = (try? c.decodeIfPresent(Bool.self, forKey: .watch)).flatMap { $0 ? true : nil }
    }
    /// Every port this part serves: its main port first, then its extra ones.
    public var ports: [UInt16] { (port.map { [$0] } ?? []) + (extraPorts ?? []).filter { $0 != port } }
}

extension StackPart {
    /// The same part on another port: the old port number is replaced wherever the command names it (`-p 4000`,
    /// `--port=4000`, `:4000`, `PORT=4000`); a command that never names it gets `PORT` set instead.
    public func moved(to new: UInt16) -> StackPart {
        var p = self
        guard let old = port else { p.port = new; return p }
        let pattern = "(?<![0-9])\(old)(?![0-9])"
        let replaced = command.replacingOccurrences(of: pattern, with: "\(new)", options: .regularExpression)
        p.command = replaced
        if replaced == command { var e = env ?? [:]; e["PORT"] = "\(new)"; p.env = e }
        else if env?["PORT"] == "\(old)" { p.env?["PORT"] = "\(new)" }
        p.port = new
        return p
    }
}

/// Another way to run a project, kept on its card: a staging setup, or a Kubernetes service reached with `kubectl port-forward`.
public struct StackEnvironment: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case local, kubernetes }
    public var name: String
    public var kind: Kind
    public var parts: [StackPart]
    /// The domain the project's main part answers on while this environment is in use; nil keeps the current one.
    public var domain: String?
    public var https: Bool?
    // Kubernetes: what `kubectl port-forward` reaches.
    public var context: String?
    public var namespace: String?
    public var resource: String?
    public var remotePort: UInt16?
    public var id: String { name }
    public init(name: String, kind: Kind = .local, parts: [StackPart], domain: String? = nil, https: Bool? = nil,
                context: String? = nil, namespace: String? = nil, resource: String? = nil, remotePort: UInt16? = nil) {
        self.name = name; self.kind = kind; self.parts = parts; self.domain = domain; self.https = https
        self.context = context; self.namespace = namespace; self.resource = resource; self.remotePort = remotePort
    }
    /// A Kubernetes environment: one part that keeps a port-forward open on `localPort`.
    public static func kubernetes(name: String, context: String?, namespace: String?, resource: String, localPort: UInt16, remotePort: UInt16,
                                  domain: String?, https: Bool?) -> StackEnvironment {
        var cmd = "kubectl"
        if let c = context, !c.isEmpty { cmd += " --context " + Shell.quote(c) }
        if let n = namespace, !n.isEmpty { cmd += " -n " + Shell.quote(n) }
        cmd += " port-forward " + Shell.quote(resource) + " \(localPort):\(remotePort)"
        return StackEnvironment(name: name, kind: .kubernetes, parts: [StackPart(name: "port-forward", command: cmd, port: localPort)], domain: domain, https: https,
                                context: context, namespace: namespace, resource: resource, remotePort: remotePort)
    }
}

public struct Stack: Codable, Hashable, Sendable, Identifiable {
    public var root: String
    public var parts: [StackPart]
    /// Start the stack when you log in (devtopd starts it once per boot).
    public var autoStart: Bool?
    /// Start a part again when it crashes, waiting longer each time and giving up after three tries in five minutes.
    public var autoRestart: Bool?
    /// Stop the stack after this many minutes without a request to its local domains, and start it again on the next
    /// request. Nil keeps it running.
    public var sleepAfter: Int?
    /// Saved alternatives; using one swaps in its parts while the stack is stopped.
    public var environments: [StackEnvironment]?
    /// The environment in use, by name; nil is the stack's own setup.
    public var environment: String?
    /// Addresses checked by smoke_project and project_health while the project runs, each with the answer it should give.
    public var smoke: [SmokeCheck]?
    /// Parts Devtop suggested later and you said it doesn't need (StackReview.Missing.key).
    public var notNeeded: [String]?
    public var id: String { root }
    public var name: String { (root as NSString).lastPathComponent }
    /// The part people open in a browser: the web app rather than its API, a worker or the mobile bundler.
    public var mainPart: StackPart? {
        func rank(_ p: StackPart) -> Int {
            let n = p.name.lowercased()
            if ["web", "frontend", "app", "site", "client"].contains(n) { return 0 }
            if ["frontend", "web", "client", "site"].contains(where: { w in n.split { "-_ .".contains($0) }.contains { $0 == w } }) { return 1 }
            return ["api", "back", "server", "reverb", "socket", "mobile", "worker", "queue"].contains(where: n.contains) ? 3 : 2
        }
        return parts.filter { $0.port != nil }.enumerated().min { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }?.element
    }
    public init(root: String, parts: [StackPart], autoStart: Bool? = nil, environments: [StackEnvironment]? = nil, environment: String? = nil) {
        self.root = root; self.parts = parts; self.autoStart = autoStart; self.environments = environments; self.environment = environment
    }
}

/// Quoting for the commands Devtop writes.
public enum Shell {
    /// zsh arguments that run a command with the PATH a terminal has: a login shell that also reads ~/.zshrc, where nvm,
    /// Herd and most version managers add themselves. Not interactive, so it never waits for input.
    public static func userArgs(_ cmd: String) -> [String] {
        ["-l", "-c", "[[ -r ~/.zshrc ]] && source ~/.zshrc >/dev/null 2>&1 </dev/null; " + cmd]
    }
    /// The same for Devtop's own quick checks (versions, artisan, package audits). The mark in the command line lets
    /// Devtop leave them out of a project's usage: they are Devtop looking, not the project running.
    public static func checkArgs(_ cmd: String) -> [String] { userArgs(": " + checkMark + "; " + cmd) }
    public static let checkMark = "devtop-check"
    public static func quote(_ s: String) -> String {
        s.allSatisfy { $0.isLetter || $0.isNumber || "-_./:=@%+,".contains($0) } && !s.isEmpty ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Suggests a stack from the files in a project. Nothing runs until the person saves and starts it.
public enum StackSuggest {
    /// Where Devtop gives out ports when the registry has no ranges of its own: away from the framework defaults
    /// (3000, 5173, 8000, 8080) that make projects clash, and from ports macOS uses (5000, 7000).
    public static let webRange: ClosedRange<UInt16> = 4100...4999, apiRange: ClosedRange<UInt16> = 8100...8999
    /// `taken` is every port already spoken for (saved stacks, the registry, what is listening). A part that would run
    /// on a framework default gets its own free port instead, so every project can run at the same time.
    /// `own` is what the project listens on now, when it is already running: those ports are kept rather than new ones given.
    public static func parts(root: String, registry: PortRegistry?, taken: Set<UInt16> = [], own: [UInt16] = []) -> [StackPart] {
        var own = own.sorted()
        let project = (root as NSString).lastPathComponent
        // The registry may name the project by its own folder or by an enclosing one (members/portal).
        let names = [project] + (root as NSString).pathComponents.dropLast().reversed().prefix(2)
        var ports = names.lazy.compactMap { n in registry?.ports(for: n) }.first { !$0.isEmpty } ?? []
        var used = taken.union(registry?.entries.keys.map { $0 } ?? [])
        func take(_ words: [String], api: Bool = false, pinned: UInt16? = nil) -> UInt16? {
            // The project's own files and the list agree: no guessing from descriptions.
            if let pinned, let i = ports.firstIndex(where: { $0.port == pinned }) { return ports.remove(at: i).port }
            // The most telling word first (the part's own folder), so "collab" never takes the port listed for "web".
            for w in words { if let i = ports.firstIndex(where: { $0.service.lowercased().contains(w) }) { return ports.remove(at: i).port } }
            // One port listed for the project, described in words that name no part ("static server"): it is this one.
            if ports.count == 1, !["docker", "sql", "maria", "postgres", "redis", "e2e", "socket", "reverb", "front", "back", "web", "api"].contains(where: ports[0].service.lowercased().contains) { return ports.removeFirst().port }
            // The port the project's own files name stays, unless another project has it.
            if let pinned, own.contains(pinned) || !used.contains(pinned) { own.removeAll { $0 == pinned }; used.insert(pinned); return pinned }
            // A running project keeps its ports: backends usually sit on the higher one (8010 beside 3012).
            if !own.isEmpty { return api ? own.removeLast() : own.removeFirst() }
            let range = registry?.range(api: api)?.ports ?? (api ? apiRange : webRange)
            guard let free = range.first(where: { !used.contains($0) && $0 != 5000 && $0 != 7000 }) else { return nil }
            used.insert(free)
            return free
        }
        var out: [StackPart] = []
        // The project's own .devtop.yaml (or LocalDock's .localdock.yaml) says exactly what to run.
        if let c = ProjectConfig.load(root), !c.parts.isEmpty { return c.parts }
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
        // One app in a folder: Laravel (plus Reverb), a JavaScript dev server, or Django.
        func app(_ dir: String, folder: String, name: String) -> [StackPart] {
            var parts: [StackPart] = []
            let words = folder.isEmpty ? [] : [folder.lowercased(), (folder as NSString).lastPathComponent.lowercased()]
            if fm.fileExists(atPath: dir + "/artisan") {
                let composer = (try? String(contentsOfFile: dir + "/composer.json", encoding: .utf8)) ?? ""
                let p = take(words + ["octane", "laravel", "backend", "app", "api"], api: true, pinned: envPort(dir, "SERVER_PORT"))
                let n = folder.isEmpty ? "app" : name
                if composer.contains("laravel/octane") { parts.append(.init(name: n, folder: folder, command: "php artisan octane:start --watch" + (p.map { " --port=\($0)" } ?? ""), port: p)) }
                else { parts.append(.init(name: n, folder: folder, command: "php artisan serve" + (p.map { " --port=\($0)" } ?? ""), port: p)) }
                // Laravel 11 and later answer on /up when the app has booted.
                if (try? String(contentsOfFile: dir + "/bootstrap/app.php", encoding: .utf8))?.contains("health: '/up'") == true { parts[parts.count - 1].health = "/up" }
                if composer.contains("laravel/reverb") {
                    let r = take(["reverb", "websocket"], api: true, pinned: envPort(dir, "REVERB_SERVER_PORT"))
                    parts.append(.init(name: folder.isEmpty ? "reverb" : name + "-reverb", folder: folder, command: "php artisan reverb:start" + (r.map { " --port=\($0)" } ?? ""), port: r))
                }
                // A queue that isn't run inline needs a worker, or jobs (mail, PDFs, imports) wait forever. queue:listen
                // picks up code changes, as Laravel's own `composer dev` does.
                // No .env yet: the example says how the app is meant to run.
                let env = (try? String(contentsOfFile: dir + "/.env", encoding: .utf8)) ?? (try? String(contentsOfFile: dir + "/.env.example", encoding: .utf8)) ?? ""
                if let q = env.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("QUEUE_CONNECTION=") })?
                    .dropFirst("QUEUE_CONNECTION=".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")).lowercased(),
                   !["", "sync", "null"].contains(q) {
                    parts.append(.init(name: folder.isEmpty ? "queue" : name + "-queue", folder: folder, command: LaravelJobs.workerCommand(dir)))
                }
                // Scheduled commands only run while something runs the scheduler: schedule:work does, once a minute.
                if schedules(dir) { parts.append(.init(name: folder.isEmpty ? "scheduler" : name + "-scheduler", folder: folder, command: "php artisan schedule:work")) }
                if let dev = script(dir, "dev"), !orchestrates(dev), usesVite(dir) {
                    // Its own port from the list, so two Laravel apps' Vite servers never fight over 5173.
                    let v = take(words + ["vite", "assets"], pinned: pinned(dev))
                    let r = runner(dir)
                    parts.append(.init(name: folder.isEmpty ? "vite" : name + "-vite", folder: folder,
                                       command: r + " run dev" + (v.map { (r == "npm" ? " -- " : " ") + "--port \($0) --strictPort" } ?? ""), port: v))
                }
            } else if let found = script(dir, "dev") ?? script(dir, "start") {
                let api = ["backend", "api", "server"].contains { name.lowercased().contains($0) }
                // A dev script that also starts its own database server collides with the one already on this Mac:
                // run the web server's own script instead (the database is set up beside it).
                let web = webOnly(dir, found)
                let dev = web.flatMap { script(dir, $0) } ?? found
                parts.append(js(folder.isEmpty ? "web" : name, dir, folder, dev, named: web,
                                take(words + (api ? ["backend", "api", "server"] : ["frontend", "web", "next", "vite", "app"]), api: api, pinned: pinned(dir, dev))))
            } else if fm.fileExists(atPath: dir + "/manage.py") {
                let p = take(words + ["backend", "api", "django", "app"], api: true)
                parts.append(.init(name: folder.isEmpty ? "app" : name, folder: folder, command: "python manage.py runserver" + (p.map { " \($0)" } ?? ""), port: p))
            } else if PythonJobs.isApp(dir), PythonJobs.webCommand(dir, port: nil) != nil {
                let p = take(words + ["backend", "api", "fastapi", "flask", "python", "app"], api: true)
                if let c = PythonJobs.webCommand(dir, port: p) { parts.append(.init(name: folder.isEmpty ? "app" : name, folder: folder, command: c, port: p)) }
            }
            // A Python program that isn't a web framework app: a bot, a worker loop, a small http.server. Its entry file
            // runs it; a port only when it serves one.
            if parts.isEmpty, !fm.fileExists(atPath: dir + "/artisan"), !fm.fileExists(atPath: dir + "/package.json"), let s = pythonScript(dir) {
                let p = s.serves ? take(words + ["python", "server", "app", "api"], api: true, pinned: s.port) : nil
                parts.append(.init(name: folder.isEmpty ? (s.serves ? "web" : "app") : name, folder: folder,
                                   command: (p.map { "\(s.variable ?? "PORT")=\($0) " } ?? "") + PythonJobs.python(dir) + " " + s.file, port: p))
            }
            // A Go service: `go run` on its main package, on the port its config falls back to.
            if parts.isEmpty, fm.fileExists(atPath: dir + "/go.mod"), let g = goService(dir) {
                let p = g.serves ? take(words + ["go", "gateway", "server", "api", "backend"], api: true, pinned: g.port) : nil
                parts.append(.init(name: folder.isEmpty ? "app" : name, folder: folder,
                                   command: (p.map { "\(g.variable ?? "PORT")=\($0) " } ?? "") + "go run " + g.package, port: p))
            }
            // A Python app's workers (Celery, RQ, Dramatiq, arq, Huey) each run as a part of their own.
            if PythonJobs.isApp(dir), !fm.fileExists(atPath: dir + "/artisan") {
                for r in PythonJobs.read(dir, folder: folder).runners {
                    let slug = r.title.lowercased().replacingOccurrences(of: " ", with: "-")
                    parts.append(.init(name: folder.isEmpty ? slug : name + "-" + slug, folder: folder, command: r.command))
                }
            }
            return parts
        }
        // A monorepo's parts: apps in folders one level down, or in apps/, packages/ and services/.
        var subParts: [StackPart] = []
        for sub in subfolders(root) where subParts.count < 14 {
            let name = (sub as NSString).lastPathComponent
            subParts += app(root + "/" + sub, folder: sub, name: name)
        }
        let rootScript = script(root, "dev") ?? script(root, "start")
        // A root script that only starts the parts (concurrently, turbo, nx…) is left out when the parts are known.
        if let rootScript, orchestrates(rootScript), !subParts.isEmpty {
            out = subParts
        } else {
            out = app(root, folder: "", name: "web") + subParts
        }
        if out.isEmpty, fm.fileExists(atPath: root + "/go.mod") {
            let p = take(["backend", "api", "go", "app", "server"], api: true)
            out.append(.init(name: "app", command: (p.map { "PORT=\($0) " } ?? "") + "go run .", port: p))
        } else if out.isEmpty, fm.fileExists(atPath: root + "/bin/rails") {
            let p = take(["rails", "backend", "web", "app"], api: true)
            out.append(.init(name: "web", command: "bin/rails server" + (p.map { " -p \($0)" } ?? ""), port: p))
            // Sidekiq runs jobs in a process of its own; without it they sit in Redis forever.
            if usesSidekiq(root) { out.append(.init(name: "worker", command: "bundle exec sidekiq")) }
        }
        if out.isEmpty, ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.yaml"].contains(where: { fm.fileExists(atPath: root + "/" + $0) }) {
            out.append(.init(name: "containers", command: "docker compose up"))
        }
        return out
    }

    /// The web server's own script, when the dev script also starts a database server
    /// (`concurrently "node scripts/postgres-server.mjs" "next dev"`, `npm:db npm:next-dev`).
    static func webOnly(_ dir: String, _ dev: String) -> String? {
        let d = dev.lowercased()
        let db = ["postgres", "pg_ctl", "mysqld", "mongod", "redis-server", "npm:db", "run db", "db:start", "docker compose up"]
        guard orchestrates(dev), db.contains(where: d.contains) else { return nil }
        guard let data = FileManager.default.contents(atPath: dir + "/package.json"),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let scripts = j["scripts"] as? [String: String] else { return nil }
        let servers = ["next dev", "vite", "nuxt dev", "astro dev", "remix dev", "react-router dev", "svelte-kit dev"]
        return scripts.filter { k, v in k != "dev" && servers.contains { v.contains($0) } && !orchestrates(v) }
            .sorted { $0.key.count < $1.key.count }.first?.key
    }

    /// A Python program's entry file (main.py, bot.py, server.py…) with `if __name__ == "__main__"`, whether it serves
    /// HTTP, and the setting and port it reads.
    static func pythonScript(_ dir: String) -> (file: String, serves: Bool, variable: String?, port: UInt16?)? {
        let names = ["main.py", "bot.py", "app.py", "server.py", "run.py", "__main__.py"]
        for f in names {
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8), t.contains("__name__") || f == "__main__.py" else { continue }
            let serves = ["http.server", "HTTPServer", "socketserver", "aiohttp", "web.run_app", "serve_forever"].contains(where: t.contains)
            var variable: String?, port: UInt16?
            if let r = t.range(of: #"environ(?:\.get)?\(\s*['"](\w*PORT\w*)['"]\s*(?:,\s*['"]?(\d{2,5}))?"#, options: .regularExpression) {
                let m = String(t[r]); variable = m.components(separatedBy: CharacterSet(charactersIn: "'\"")).dropFirst().first
                port = m.split(whereSeparator: { !$0.isNumber }).last.flatMap { UInt16($0) }
            } else if let r = t.range(of: #"PORT\s*=\s*(\d{2,5})"#, options: .regularExpression) {
                port = String(t[r]).split(whereSeparator: { !$0.isNumber }).last.flatMap { UInt16($0) }
            }
            return (f, serves, variable, port)
        }
        return nil
    }

    /// A Go module's main package (`./cmd/gateway`, or `.`), whether it listens, and the setting and default port its
    /// code reads (`getenv("GATEWAY_PORT", "8124")`, `os.Getenv("PORT")`, `":8124"`).
    static func goService(_ dir: String) -> (package: String, serves: Bool, variable: String?, port: UInt16?)? {
        let fm = FileManager.default
        var pkg: String?
        if fm.fileExists(atPath: dir + "/main.go") { pkg = "." }
        else if let cmds = try? fm.contentsOfDirectory(atPath: dir + "/cmd") {
            // Several programs: the one named after the service, or a server, before tools and simulators.
            let mains = cmds.sorted().filter { fm.fileExists(atPath: dir + "/cmd/" + $0 + "/main.go") }
            let own = (dir as NSString).lastPathComponent.lowercased()
            let pick = mains.first { own.contains($0.lowercased()) || $0.lowercased().contains(own) }
                ?? mains.first { ["server", "api", "web", "gateway", "app", "service"].contains($0.lowercased()) }
                ?? (mains.count == 1 ? mains[0] : mains.first { !["sim", "gen", "probe", "tool", "migrate", "release", "seed", "cli"].contains(where: $0.lowercased().contains) })
            pkg = pick.map { "./cmd/" + $0 }
        }
        guard let pkg else { return nil }
        var text = ""
        if let e = fm.enumerator(atPath: dir) {
            var n = 0
            while let f = e.nextObject() as? String, n < 400 {
                if f.hasPrefix("vendor") || f.hasPrefix(".") { e.skipDescendants(); continue }
                guard f.hasSuffix(".go"), !f.hasSuffix("_test.go") else { continue }
                n += 1; text += (try? String(contentsOfFile: dir + "/" + f, encoding: .utf8)) ?? ""
            }
        }
        let serves = ["ListenAndServe", "net.Listen", ".Run(\"", "Listen(\"", "fiber.New", "echo.New", "gin.Default", "gin.New"].contains(where: text.contains)
        var variable: String?, port: UInt16?
        if let r = text.range(of: #"\(\s*"(\w*(?:PORT|ADDR)\w*)"\s*,\s*"?:?(\d{2,5})"?"#, options: .regularExpression) {
            let m = String(text[r]); variable = m.components(separatedBy: "\"").dropFirst().first
            port = m.split(whereSeparator: { !$0.isNumber }).last.flatMap { UInt16($0) }
        } else if let r = text.range(of: #"Getenv\("(\w*PORT\w*)"\)"#, options: .regularExpression) {
            variable = String(text[r]).components(separatedBy: "\"").dropFirst().first
        }
        if port == nil, let r = text.range(of: #""(?:0\.0\.0\.0|127\.0\.0\.1|localhost)?:(\d{4,5})""#, options: .regularExpression) {
            port = String(text[r]).split(whereSeparator: { !$0.isNumber }).last.flatMap { UInt16($0) }
        }
        // An ADDR setting holds ":8124", not a bare number.
        if variable?.contains("ADDR") == true { variable = nil }
        return (pkg, serves, variable, port)
    }

    /// A script that runs other scripts or the workspace's parts rather than a server of its own.
    static func orchestrates(_ script: String) -> Bool {
        let s = script.lowercased()
        return ["concurrently", "turbo ", "turbo run", "nx ", "npm-run-all", "run-p ", "lerna ", "pnpm -r", "pnpm --recursive", "--workspaces", "yarn workspaces", "foreman ", "overmind ", "honcho "].contains { s.contains($0) }
    }
    /// Folders that may hold an app of their own, relative to the root.
    static func subfolders(_ root: String) -> [String] {
        let fm = FileManager.default
        let skip: Set<String> = ["node_modules", "vendor", "Pods", "build", "dist", "target", "storage", "public", "tmp", "docs", "scripts", "e2e", "tests", "test", "src", "resources", "config", "database", "bootstrap", "routes"]
        func dirs(_ rel: String) -> [String] {
            let base = rel.isEmpty ? root : root + "/" + rel
            return ((try? fm.contentsOfDirectory(atPath: base)) ?? []).sorted().filter { n in
                var d: ObjCBool = false
                return !n.hasPrefix(".") && !skip.contains(n) && fm.fileExists(atPath: base + "/" + n, isDirectory: &d) && d.boolValue
            }.map { rel.isEmpty ? $0 : rel + "/" + $0 }
        }
        let top = dirs("")
        // apps/, packages/ and services/ hold apps; so does any folder that isn't one itself but has apps in it (mobile/ios-app).
        // Not a store of copies, though (logto/logto-1.40.1, logto-1.41.0…), and not a folder of many unrelated apps.
        func holdsApps(_ f: String) -> Bool {
            guard !isApp(root + "/" + f) else { return false }
            let kids = dirs(f), apps = kids.filter { isApp(root + "/" + $0) }
            let copies = kids.contains { ($0 as NSString).lastPathComponent.firstMatch(of: #/\d+\.\d+/#) != nil }
            return (1...4).contains(apps.count) && !copies
        }
        let grouped = top.filter { f in ["apps", "packages", "services"].contains(f) || holdsApps(f) }
        return top.filter { !grouped.contains($0) } + grouped.flatMap(dirs)
    }
    /// The files that make a folder an app of its own.
    public static let manifests = ["package.json", "composer.json", "artisan", "manage.py", "pyproject.toml", "requirements.txt", "Pipfile", "setup.py",
                                   "go.mod", "Cargo.toml", "Gemfile", "Package.swift", "pubspec.yaml"]
    public static func isApp(_ dir: String) -> Bool { manifests.contains { FileManager.default.fileExists(atPath: dir + "/" + $0) } }
    public static func script(_ dir: String, _ name: String) -> String? {
        guard let d = FileManager.default.contents(atPath: dir + "/package.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = j["scripts"] as? [String: Any] else { return nil }
        return s[name] as? String
    }
    /// The package manager a folder uses: its own lock file, or, for an app inside a workspace, the workspace's lock file
    /// or packageManager field a few folders up. An app in a pnpm monorepo runs with pnpm, not npm.
    static func runner(_ dir: String) -> String {
        let fm = FileManager.default
        var d = dir
        for _ in 0..<4 {
            if fm.fileExists(atPath: d + "/pnpm-lock.yaml") || fm.fileExists(atPath: d + "/pnpm-workspace.yaml") { return "pnpm" }
            if fm.fileExists(atPath: d + "/yarn.lock") { return "yarn" }
            if fm.fileExists(atPath: d + "/bun.lockb") || fm.fileExists(atPath: d + "/bun.lock") { return "bun" }
            if fm.fileExists(atPath: d + "/package-lock.json") { return "npm" }
            if let data = fm.contents(atPath: d + "/package.json"), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let pm = (j["packageManager"] as? String)?.split(separator: "@").first.map(String.init), ["pnpm", "yarn", "bun", "npm"].contains(pm) { return pm }
            // Stop at the repository's edge.
            if fm.fileExists(atPath: d + "/.git") { break }
            let up = (d as NSString).deletingLastPathComponent
            if up == d || up.count < 2 { break }
            d = up
        }
        return "npm"
    }
    /// The port goes on the command line the way each tool expects, so the server can't drift to another port.
    /// A Laravel app that schedules commands: Schedule:: in routes/console.php, withSchedule in bootstrap/app.php,
    /// or $schedule-> in an older app/Console/Kernel.php.
    static func schedules(_ dir: String) -> Bool {
        let files = [("routes/console.php", "Schedule::"), ("bootstrap/app.php", "withSchedule"), ("app/Console/Kernel.php", "$schedule->")]
        return files.contains { f, mark in
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) else { return false }
            // Lines that are comments don't count (the stock Kernel shows `// $schedule->command('inspire')`).
            return t.split(whereSeparator: \.isNewline).contains { l in
                let x = l.trimmingCharacters(in: .whitespaces)
                return x.contains(mark) && !x.hasPrefix("//") && !x.hasPrefix("*") && !x.hasPrefix("#")
            }
        }
    }

    /// Whether a Ruby app asks for Sidekiq in its Gemfile or has it in its Gemfile.lock. Comments don't count, nor do
    /// other gems with its name in theirs: opentelemetry-instrumentation-sidekiq comes without Sidekiq itself.
    static func usesSidekiq(_ dir: String) -> Bool {
        let files = [("Gemfile", #"(?m)^\s*gem[\s(]+["']sidekiq"#), ("Gemfile.lock", #"(?m)^ +sidekiq \("#)]
        return files.contains { f, mark in
            (try? String(contentsOfFile: dir + "/" + f, encoding: .utf8))?.range(of: mark, options: .regularExpression) != nil
        }
    }

    /// A Laravel app whose own pages load Vite's assets. Only the stock welcome page doing so means an API whose
    /// interface is a separate front end, and a Vite server would serve nothing.
    static func usesVite(_ dir: String) -> Bool {
        let views = dir + "/resources/views"
        guard let e = FileManager.default.enumerator(atPath: views) else { return true }
        var sawWelcome = false
        for case let f as String in e where f.hasSuffix(".blade.php") {
            guard let t = try? String(contentsOfFile: views + "/" + f, encoding: .utf8), t.contains("@vite") || t.contains("Vite::") || t.contains("@inertia") else { continue }
            if f == "welcome.blade.php" { sawWelcome = true } else { return true }
        }
        // Filament, Livewire or Inertia apps load assets through their own layouts.
        let composer = (try? String(contentsOfFile: dir + "/composer.json", encoding: .utf8)) ?? ""
        if ["filament/filament", "livewire/livewire", "inertiajs/inertia-laravel"].contains(where: composer.contains) { return true }
        return !sawWelcome
    }

    /// The port a dev script names itself: -p 3006, --port=4100, --port 4100, PORT=4100.
    static func pinned(_ script: String) -> UInt16? {
        guard let r = script.range(of: #"(?:(?:^|\s)(?:-p|--port)[ =]|PORT=)(\d{2,5})\b"#, options: .regularExpression) else { return nil }
        return UInt16(script[r].filter(\.isNumber))
    }

    /// The same for a script that only runs others ("concurrently npm:db npm:next-dev"): the port one of those names.
    static func pinned(_ dir: String, _ script: String) -> UInt16? {
        if let p = pinned(script) { return p }
        // wrangler dev listens on 8787 unless told otherwise.
        if script.contains("wrangler dev") { return 8787 }
        if let p = entry(dir, script)?.port { return p }
        guard let r = try? NSRegularExpression(pattern: #"(?:npm:|npm run |pnpm run |pnpm |yarn |bun run )([\w:.-]+)"#) else { return nil }
        return r.matches(in: script, range: NSRange(script.startIndex..., in: script)).lazy
            .compactMap { Range($0.range(at: 1), in: script).map { String(script[$0]) } }
            .compactMap { self.script(dir, $0) }.compactMap { pinned($0) }.first
    }
    /// A dev script that runs a file of the project's own (`node scripts/serve.mjs`, `tsx src/server.ts`): the setting that
    /// file reads its port from and the port it falls back to, as in `process.env.COLLAB_PORT ?? 4007` or `listen(8120)`.
    static func entry(_ dir: String, _ script: String) -> (variable: String?, port: UInt16?)? {
        guard let r = script.range(of: #"(?:^|\s)(?:node|bun|tsx|ts-node|nodemon|deno run(?: -A)?)\s+(?:watch\s+|--\S+\s+)*([\w./-]+\.(?:m?js|cjs|ts|mts))"#, options: .regularExpression) else { return nil }
        let file = String(script[r]).split(separator: " ").last.map(String.init) ?? ""
        guard let text = try? String(contentsOfFile: dir + "/" + file, encoding: .utf8) else { return nil }
        func first(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
        if let g = first(#"process\.env\.(\w*PORT\w*)\s*(?:\?\?|\|\|)\s*['"]?(\d{2,5})"#) ?? first(#"Number\(\s*process\.env\.(\w*PORT\w*)\s*(?:\?\?|\|\|)\s*['"]?(\d{2,5})"#) {
            return (g[0], UInt16(g[1]))
        }
        if let g = first(#"Number\(\s*process\.env\.(\w*PORT\w*)\s*\)\s*\|\|\s*(\d{2,5})"#) ?? first(#"parseInt\(\s*process\.env\.(\w*PORT\w*)[^)]*\)\s*\|\|\s*(\d{2,5})"#) {
            return (g[0], UInt16(g[1]))
        }
        if let g = first(#"process\.env\.(\w*PORT\w*)"#) { return (g[0], nil) }
        // A port written into the file: `const PORT = 4001`.
        if let g = first(#"(?:const|let|var)\s+PORT\s*=\s*(\d{4,5})\b"#) { return (nil, UInt16(g[0])) }
        if let g = first(#"\.listen\(\s*(\d{4,5})"#) { return (nil, UInt16(g[0])) }
        return nil
    }

    /// A port named in the project's .env, or in its .env.example when there is no .env line for it.
    static func envPort(_ dir: String, _ key: String) -> UInt16? {
        for f in [".env", ".env.example"] {
            guard let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8),
                  let l = t.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(key + "=") }) else { continue }
            if let p = UInt16(l.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))), p > 0 { return p }
        }
        return nil
    }

    static func js(_ name: String, _ dir: String, _ folder: String, _ script: String, named: String? = nil, _ port: UInt16?) -> StackPart {
        let r = runner(dir), run = r == "npm" ? "npm run dev --" : "\(r) run dev"
        let base = named.map { r == "npm" ? "npm run \($0) --" : "\(r) run \($0)" }
            ?? (script == self.script(dir, "dev") ? run : (r == "npm" ? "npm start --" : "\(r) start"))
        guard let port else { return StackPart(name: name, folder: folder, command: base.replacingOccurrences(of: " --", with: "")) }
        let s = script.lowercased(), flag: String
        // The script already pins this port (next dev -p 3006): run it as it is rather than name the port twice.
        if pinned(s) == port { return StackPart(name: name, folder: folder, command: base.replacingOccurrences(of: " --", with: ""), port: port) }
        if s.contains("next ") || s.hasPrefix("next") { flag = " -p \(port)" }
        else if s.contains("vite") || s.contains("astro") { flag = " --port \(port) --strictPort" }
        else if s.contains("nuxt") || s.contains("expo") || s.contains("remix") { flag = " --port \(port)" }
        else if s.contains("wrangler") { flag = " --port \(port)" }
        else {
            // The server reads its own setting for the port (COLLAB_PORT), or none at all: say it the way it listens.
            let e = entry(dir, script)
            if let e, e.variable == nil, e.port == port { return StackPart(name: name, folder: folder, command: base.replacingOccurrences(of: " --", with: ""), port: port) }
            return StackPart(name: name, folder: folder, command: "\(e?.variable ?? "PORT")=\(port) " + base.replacingOccurrences(of: " --", with: ""), port: port)
        }
        return StackPart(name: name, folder: folder, command: base + flag, port: port)
    }
}

/// Saved stacks, in a private file.
public enum StackFile {
    public static var path = Paths.support + "/stacks.json"
    /// Every project that can be read. One that can't (edited by hand, say) doesn't hide the rest: the file as it was
    /// is copied beside it once, so saving the others can't lose it for good.
    public static func load() -> [Stack] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        if let all = try? JSONDecoder().decode([Stack].self, from: d) { return all }
        guard let items = try? JSONDecoder().decode([Lossy].self, from: d) else { keepUnreadable(d); return [] }
        if items.contains(where: { $0.stack == nil }) { keepUnreadable(d) }
        return items.compactMap(\.stack)
    }
    private struct Lossy: Decodable {
        let stack: Stack?
        init(from d: Decoder) throws { stack = try? Stack(from: d) }
    }
    private static func keepUnreadable(_ d: Data) {
        let copy = path + ".unreadable"
        guard !FileManager.default.fileExists(atPath: copy) else { return }
        FileManager.default.createFile(atPath: copy, contents: d, attributes: [.posixPermissions: 0o600])
    }
    public static func save(_ s: [Stack]) { _ = update { $0 = s } }

    /// Changes the saved list as it is on disk now, under a lock, so the app, the command line and `devtop mcp`
    /// can each add or change a project without writing over what another just saved. Returns the list as saved.
    @discardableResult
    public static func update(_ change: (inout [Stack]) throws -> Void) rethrows -> [Stack] {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let lock = open(path + ".lock", O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { flock(lock, LOCK_UN); close(lock) } }
        var all = load()
        try change(&all)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? e.encode(all) else { return all }
        // Written whole beside it and moved into place: a reader never sees half a file.
        let tmp = path + ".saving"
        if FileManager.default.createFile(atPath: tmp, contents: d, attributes: [.posixPermissions: 0o600]) {
            if rename(tmp, path) != 0 { FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600]) }
        }
        return all
    }

    /// Which file is there and when it was written, to the nanosecond: every save moves a new file into place, so
    /// two saves in the same second still differ.
    public struct Stamp: Equatable, Sendable { let inode: UInt64, sec: Int, nsec: Int, size: Int64 }
    public static func stamp() -> Stamp? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return Stamp(inode: UInt64(st.st_ino), sec: st.st_mtimespec.tv_sec, nsec: st.st_mtimespec.tv_nsec, size: Int64(st.st_size))
    }

    /// When the list was last saved, by anyone; nil when there is none.
    public static func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

/// Starts stack parts in their own session with output in a log file, and remembers what it started.
public final class StackRunner: @unchecked Sendable {
    public struct Started: Codable, Hashable, Sendable { public let root: String, part: String, pid: Int32, start: UInt64, log: String
        /// What it was started with beyond its command: "xdebug", "dumps".
        public var extras: [String]? = nil
        public var key: ProcKey { ProcKey(pid: pid, start: start) }
        /// Still running. Without a start time (it couldn't be read when it was started) only the pid is checked.
        public var isAlive: Bool {
            if start != 0 { return Stop.alive(key) }
            return kill(pid, 0) == 0 || errno == EPERM
        }
    }
    public enum Failure: Error, Equatable { case portTaken(UInt16, String), missingFolder(String), spawn(Int32) }
    /// How a part ended when nobody asked it to stop: its exit code, or the signal that ended it.
    public struct Exit: Sendable, Equatable {
        public let code: Int32?, signal: Int32?
        public init(status: Int32) {
            let sig = status & 0x7f
            if sig == 0 { code = (status >> 8) & 0xff; signal = nil } else { code = nil; signal = sig }
        }
        public init(code: Int32?, signal: Int32?) { self.code = code; self.signal = signal }
        /// A clean exit (code 0) is a command that finished, not a crash.
        public var crashed: Bool { code != 0 }
        public var summary: String {
            if let code { return code == 0 ? "Finished" : "Exited with code \(code)" }
            guard signal != nil else { return "Stopped unexpectedly" }
            switch signal {
            case SIGKILL: return "Killed (out of memory or force quit)"
            case SIGSEGV: return "Crashed (segmentation fault)"
            case SIGABRT: return "Crashed (abort)"
            case SIGTERM: return "Stopped by another process"
            default: return "Ended by signal \(signal ?? 0)"
            }
        }
    }
    /// Called (on a background queue) when a part Devtop started exits without Devtop stopping it.
    public var exited: (@Sendable (Started, Exit) -> Void)?
    private var stopping = Set<Int32>()
    /// Parts this runner spawned and reaps itself; the others (started by devtopd, or by the app before it was
    /// relaunched) are watched until they are gone.
    private var spawned = Set<Int32>()
    private var watchingStop = Set<Int32>()

    public static var logs = Paths.logs
    private let file: String
    private let lock = NSLock()
    private var started: [Started]
    public init(file: String = Paths.support + "/running.json") {
        self.file = file
        started = Self.read(file).filter(\.isAlive)
    }
    /// Parts started by the app or devtopd that are still running, read from the shared file (for other processes).
    public static func runningNow(_ file: String = Paths.support + "/running.json") -> [Started] { read(file).filter(\.isAlive) }
    static func read(_ file: String) -> [Started] {
        (FileManager.default.contents(atPath: file)).flatMap { try? JSONDecoder().decode([Started].self, from: $0) } ?? []
    }

    /// Parts Devtop started that are still running. The file is shared with devtopd, which starts stacks at login.
    public var running: [Started] {
        lock.lock(); defer { lock.unlock() }
        var seen = Set(started)
        for s in Self.read(file) where seen.insert(s).inserted { started.append(s) }
        started = started.filter(\.isAlive)
        return started
    }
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
        // After .zshrc (which may set PATH), the versions the project asks for go first.
        // PHP parts: dumps to Devtop and Xdebug, when switched on.
        let php = PHPDev.prepared(part, root: root)
        let args = [shell] + Shell.userArgs(Runtimes.shellPrefix(for: root) + php.prefix + php.command)
        var fa: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fa); posix_spawnattr_init(&attr)
        defer { posix_spawn_file_actions_destroy(&fa); posix_spawnattr_destroy(&attr) }
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
        posix_spawn_file_actions_addchdir_np(&fa, dir)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var env = Self.environment(for: part)
        for (k, v) in php.env where part.env?[k] == nil { env[k] = v } // the part's own variables still win
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let argv = args.map { strdup($0) } + [nil]
        defer { envp.forEach { free($0) }; argv.forEach { free($0) } }
        var pid: pid_t = 0
        let r = posix_spawn(&pid, shell, &fa, &attr, argv, envp)
        guard r == 0 else { throw Failure.spawn(r) }
        var key = Kernel.identity(pid)
        for _ in 0..<20 where key == nil { usleep(5_000); key = Kernel.identity(pid) }
        let extras = (php.env["XDEBUG_MODE"] != nil ? ["xdebug"] : []) + (php.env["VAR_DUMPER_FORMAT"] != nil ? ["dumps"] : [])
        let s = Started(root: root, part: part.name, pid: pid, start: key?.start ?? 0, log: log, extras: extras.isEmpty ? nil : extras)
        // Reap it when it exits so it never lingers as a zombie of this app, and say how it ended. Holds the runner
        // until then, so the exit is noted even when whoever started it has let the runner go.
        DispatchQueue.global(qos: .utility).async {
            var st: Int32 = 0
            while waitpid(pid, &st, 0) == -1 && errno == EINTR {}
            self.reaped(s, Exit(status: st))
        }
        _ = running
        lock.lock(); started.append(s); spawned.insert(pid); let all = started; lock.unlock()
        persist(all)
        return s
    }

    /// The environment a part starts with, before its login shell sets PATH: this process's own, without Devtop's
    /// settings, with colours off and the part's own variables on top.
    public static func environment(for part: StackPart, base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = base
        env["FORCE_COLOR"] = "0"; env["NO_COLOR"] = "1"; env["TERM"] = "dumb"
        for k in env.keys where k.hasPrefix("DEVTOP_") || k.hasPrefix("__CF") || k == "XPC_SERVICE_NAME" { env[k] = nil }
        for (k, v) in part.env ?? [:] { env[k] = v }
        DevtopTrust.prepare(&env, base: base)
        return env
    }

    /// Signals the part's whole process group (it was started as its own session), only if it is still the same process.
    /// A part this runner didn't spawn (devtopd started it at login, or the app did before it was relaunched) is
    /// noted in exits.jsonl as asked to stop before it is signalled, and taken out of running.json once it is gone,
    /// so watchers don't take it for a part that stopped unexpectedly.
    @discardableResult
    public func stop(_ s: Started, force: Bool = false) -> Bool {
        lock.lock()
        stopping.insert(s.pid)
        let mine = spawned.contains(s.pid)
        let watch = !mine && watchingStop.insert(s.pid).inserted
        lock.unlock()
        guard s.isAlive else {
            if watch { lock.lock(); watchingStop.remove(s.pid); lock.unlock() }
            forget(s); return false
        }
        if watch {
            Self.record(ExitRecord(s, Exit(code: nil, signal: force ? SIGKILL : SIGTERM), asked: true), in: exitsFile)
            DispatchQueue.global(qos: .utility).async {
                let end = Date().addingTimeInterval(120)
                while s.isAlive && Date() < end { usleep(100_000) }
                self.lock.lock(); self.watchingStop.remove(s.pid); self.stopping.remove(s.pid); self.lock.unlock()
                if !s.isAlive { self.forget(s) }
            }
        }
        return killpg(s.pid, force ? SIGKILL : SIGTERM) == 0 || kill(s.pid, force ? SIGKILL : SIGTERM) == 0
    }

    /// Asked to stop and not yet exited.
    public func isStopping(_ s: Started) -> Bool { lock.lock(); defer { lock.unlock() }; return stopping.contains(s.pid) }

    private func reaped(_ s: Started, _ e: Exit) {
        lock.lock(); var asked = stopping.remove(s.pid) != nil; spawned.remove(s.pid); lock.unlock()
        // Another process (the app, for a part devtopd started) may have been the one asked to stop it.
        if !asked { asked = Self.askedToStop(s, in: exitsFile) }
        // Noted before it leaves running.json, so a watcher in another process (devtop mcp) never takes it for a
        // part that vanished without a word.
        Self.record(ExitRecord(s, e, asked: asked), in: exitsFile)
        forget(s)
        if !asked { exited?(s, e) }
    }

    /// How a part ended, kept in exits.jsonl beside running.json so other processes can hear about crashes.
    public struct ExitRecord: Codable, Sendable, Equatable {
        public let root: String, part: String, pid: Int32, log: String
        public let code: Int32?, signal: Int32?
        /// Devtop was asked to stop it: not a problem.
        public let asked: Bool
        public let at: Date
        /// The process's start time, which tells it from a later process with the same pid. Nil in older records.
        public let start: UInt64?
        public init(root: String, part: String, pid: Int32, log: String, code: Int32?, signal: Int32?, asked: Bool, at: Date = Date(), start: UInt64? = nil) {
            self.root = root; self.part = part; self.pid = pid; self.log = log; self.code = code; self.signal = signal; self.asked = asked; self.at = at
            self.start = start
        }
        init(_ s: Started, _ e: Exit, asked: Bool) {
            self.init(root: s.root, part: s.part, pid: s.pid, log: s.log, code: e.code, signal: e.signal, asked: asked, start: s.start == 0 ? nil : s.start)
        }
        public var exit: Exit { Exit(code: code, signal: signal) }
    }
    public var exitsFile: String { Self.exitsFile(running: file) }
    public static func exitsFile(running: String = Paths.support + "/running.json") -> String {
        (running as NSString).deletingLastPathComponent + "/exits.jsonl"
    }
    /// Appends one line; keeps the file small by dropping the oldest lines past 64 KB.
    static func record(_ r: ExitRecord, in path: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(r) else { return }
        let lockFD = open(path + ".lock", O_CREAT | O_RDWR, 0o600)
        if lockFD >= 0 { flock(lockFD, LOCK_EX) }
        defer { if lockFD >= 0 { flock(lockFD, LOCK_UN); close(lockFD) } }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let old = FileManager.default.contents(atPath: path), old.count > 65_536 {
            let lines = String(decoding: old, as: UTF8.self).split(separator: "\n").suffix(100)
            FileManager.default.createFile(atPath: path, contents: Data((lines.joined(separator: "\n") + "\n").utf8), attributes: [.posixPermissions: 0o600])
        }
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let line = d + Data("\n".utf8)
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }
    /// Whether exits.jsonl says someone asked this very process to stop.
    static func askedToStop(_ s: Started, in path: String) -> Bool {
        guard let d = FileManager.default.contents(atPath: path) else { return false }
        return readExits(d).contains { $0.asked && $0.pid == s.pid && ($0.start == nil || s.start == 0 || $0.start == s.start) && Date().timeIntervalSince($0.at) < 3600 }
    }
    public static func readExits(_ data: Data) -> [ExitRecord] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? dec.decode(ExitRecord.self, from: Data($0)) }
    }

    /// The last lines a part wrote, for saying why it stopped.
    public static func tail(_ log: String, lines n: Int = 6) -> [String] {
        guard let h = FileHandle(forReadingAtPath: log) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 8192 ? size - 8192 : 0)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        return Array(text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("── ") }.suffix(n))
    }

    /// Adds a line of Devtop's own to a part's log, such as why it started before what it waits for was ready.
    public static func note(_ text: String, root: String, part: String) {
        let fd = open(logPath(root, part), O_WRONLY | O_APPEND)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let line = Data("── \(text)\n".utf8)
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    public func forget(_ s: Started) { _ = running; lock.lock(); started.removeAll { $0 == s }; let all = started; lock.unlock(); persist(all) }
    private func persist(_ all: [Started]) {
        // Keep entries the other process (app or devtopd) added since this one last read the file.
        let lockFD = open(file + ".lock", O_CREAT | O_RDWR, 0o600)
        if lockFD >= 0 { flock(lockFD, LOCK_EX) }
        defer { if lockFD >= 0 { flock(lockFD, LOCK_UN); close(lockFD) } }
        if let d = try? JSONEncoder().encode(all) {
            try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600])
        }
    }
}

/// Ports two saved projects both start on: they can't run at the same time, though neither fails until both are started.
public enum SavedPorts {
    public struct Owner: Sendable, Equatable, Hashable { public let root: String, part: String }
    public struct Clash: Sendable, Equatable, Identifiable {
        public let port: UInt16, owners: [Owner]
        public var id: UInt16 { port }
    }
    public static func clashes(_ stacks: [Stack]) -> [Clash] {
        var by: [UInt16: [Owner]] = [:]
        for s in stacks { for p in s.parts { for port in Set(p.ports) { by[port, default: []].append(Owner(root: s.root, part: p.name)) } } }
        return by.filter { Set($0.value.map(\.root)).count > 1 }.map { Clash(port: $0.key, owners: $0.value) }.sorted { $0.port < $1.port }
    }
    /// Every port a saved project other than `root` starts on.
    public static func others(_ stacks: [Stack], besides root: String) -> Set<UInt16> {
        Set(stacks.filter { $0.root != root }.flatMap { $0.parts.flatMap(\.ports) })
    }
    /// Every port any saved project starts on, extra ports included.
    public static func all(_ stacks: [Stack]) -> Set<UInt16> { Set(stacks.flatMap { $0.parts.flatMap(\.ports) }) }
}
