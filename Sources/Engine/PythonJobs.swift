import Foundation

/// A Python app's background work, read from its code: workers that need a process of their own (Celery, RQ,
/// Dramatiq, arq, Huey) and jobs that run on a timer inside the app (APScheduler, `schedule`, Celery beat).
/// Only the app's own files are read, never its .venv or site-packages, and nothing is run.
public enum PythonJobs {
    /// Something that has to run as its own process for the jobs to happen.
    public struct Runner: Sendable, Equatable, Identifiable {
        public let title: String
        /// The command that runs it, from the app's folder.
        public let command: String
        /// Words a saved part's command has when it already runs it.
        public let words: [String]
        /// What goes undone without it, in a sentence.
        public let why: String
        public var id: String { title }
        public init(title: String, command: String, words: [String], why: String) { self.title = title; self.command = command; self.words = words; self.why = why }
    }
    /// A job that runs on a timer.
    public struct Job: Sendable, Equatable, Identifiable {
        public let name: String
        /// "every 5 minutes", "cron hour=3 minute=0", "every 30 seconds (set by secs)".
        public let when: String
        /// Where it's set, relative to the app: "app/jobs/scheduler.py".
        public let file: String
        public var id: String { file + "|" + name + "|" + when }
        public init(name: String, when: String, file: String) { self.name = name; self.when = when; self.file = file }
    }
    public struct Report: Sendable, Equatable {
        /// The app's folder in the project; "" for the project itself.
        public var folder: String
        public var runners: [Runner] = []
        public var jobs: [Job] = []
        /// What runs the timed jobs: "APScheduler, inside the app", "Celery beat". nil when nothing is timed.
        public var scheduler: String?
        /// The timed jobs run inside the web app's own process, so they run while it does.
        public var inProcess = false
        /// Settings the job code reads that neither .env nor the app's saved parts set, so their defaults apply.
        public var unset: [String] = []
        public init(folder: String) { self.folder = folder }
        public var isEmpty: Bool { runners.isEmpty && jobs.isEmpty && scheduler == nil }
    }

    /// The project's Python apps with background work, each with its report.
    public static func reports(_ root: String, parts: [StackPart] = []) -> [Report] {
        ProjectHealth.folders(root, parts: parts).compactMap { f in
            let r = read(f.isEmpty ? root : root + "/" + f, folder: f, given: Set(parts.filter { $0.folder == f }.flatMap { $0.env?.keys.map { $0 } ?? [] }))
            return r.isEmpty ? nil : r
        }
    }

    /// Whether a folder is a Python app: it names its packages.
    public static func isApp(_ dir: String) -> Bool {
        ["requirements.txt", "pyproject.toml", "Pipfile", "setup.py", "setup.cfg"].contains { FileManager.default.fileExists(atPath: dir + "/" + $0) }
    }

    /// The packages a Python app names, lowercased: requirements files, pyproject.toml, Pipfile, setup.cfg.
    static func dependencies(_ dir: String) -> String {
        let fm = FileManager.default
        var files = ["requirements.txt", "requirements-dev.txt", "pyproject.toml", "Pipfile", "setup.cfg", "setup.py"]
        if let more = try? fm.contentsOfDirectory(atPath: dir + "/requirements") { files += more.filter { $0.hasSuffix(".txt") }.map { "requirements/" + $0 } }
        return files.compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n").lowercased()
    }
    /// The package is named as a dependency: `celery`, `celery[redis]==5.4`, `"celery>=5"`, but not `celery-types`'s prefix alone.
    static func uses(_ deps: String, _ package: String) -> Bool {
        deps.split(whereSeparator: \.isNewline).contains { line in
            let l = line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"',"))
            guard !l.hasPrefix("#"), l.hasPrefix(package) else { return false }
            let next = l.dropFirst(package.count).first
            return next == nil || !(next!.isLetter || next!.isNumber || next! == "-" || next! == "_")
        }
    }

    /// How a tool installed for the app runs: from its virtual environment, through uv or Poetry, or as installed.
    public static func tool(_ dir: String, _ name: String) -> String {
        let fm = FileManager.default
        for v in [".venv", "venv", "env"] where fm.isExecutableFile(atPath: "\(dir)/\(v)/bin/\(name)") { return "\(v)/bin/\(name)" }
        if fm.fileExists(atPath: dir + "/uv.lock") { return "uv run \(name)" }
        if fm.fileExists(atPath: dir + "/poetry.lock") { return "poetry run \(name)" }
        return name
    }
    /// The app's Python, to run a module with `-m`.
    public static func python(_ dir: String) -> String {
        let fm = FileManager.default
        for v in [".venv", "venv", "env"] where fm.isExecutableFile(atPath: "\(dir)/\(v)/bin/python") { return "\(v)/bin/python" }
        if fm.fileExists(atPath: dir + "/uv.lock") { return "uv run python" }
        if fm.fileExists(atPath: dir + "/poetry.lock") { return "poetry run python" }
        return "python3"
    }

    /// The app's own .py files, relative to it: not its virtual environment, packages, caches or tests.
    static func sources(_ dir: String, limit: Int = 600) -> [(path: String, text: String)] {
        let skip: Set<String> = [".venv", "venv", "env", ".env", "node_modules", "__pycache__", "site-packages", ".git", ".tox", ".mypy_cache",
                                 ".pytest_cache", "build", "dist", "migrations", "alembic", "tests", "test"]
        guard let e = FileManager.default.enumerator(atPath: dir) else { return [] }
        var out: [(String, String)] = []
        while let f = e.nextObject() as? String, out.count < limit {
            let name = (f as NSString).lastPathComponent
            if skip.contains(name) || (name.hasPrefix(".") && name != ".") { e.skipDescendants(); continue }
            guard f.hasSuffix(".py"), !name.hasPrefix("test_"),
                  let size = (e.fileAttributes?[.size] as? NSNumber)?.intValue, size < 300_000,
                  let t = try? String(contentsOfFile: dir + "/" + f, encoding: .utf8) else { continue }
            out.append((f, t))
        }
        return out.sorted { $0.0 < $1.0 }
    }
    /// "app/worker.py" → "app.worker"; a package's __init__.py is the package.
    static func module(_ path: String) -> String {
        var p = (path as NSString).deletingPathExtension
        if p.hasSuffix("/__init__") { p = String(p.dropLast("/__init__".count)) }
        if p.hasPrefix("src/") { p = String(p.dropFirst(4)) }
        return p.replacingOccurrences(of: "/", with: ".")
    }
    /// The name a module-level object is given: `celery_app = Celery(` → "celery_app".
    static func assigned(_ text: String, _ call: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix(" ") && !line.hasPrefix("\t") {
            let l = String(line)
            guard let c = l.range(of: call), let eq = l[..<c.lowerBound].lastIndex(of: "=") else { continue }
            let name = l[..<eq].trimmingCharacters(in: .whitespaces).split(separator: ":").first.map(String.init) ?? ""
            if !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) { return name }
        }
        return nil
    }

    public static func read(_ dir: String, folder: String = "", given: Set<String> = []) -> Report {
        var r = Report(folder: folder)
        guard isApp(dir) else { return r }
        let deps = dependencies(dir)
        let kinds = ["celery", "rq", "dramatiq", "arq", "huey", "apscheduler", "schedule"].filter { uses(deps, $0) }
        guard !kinds.isEmpty else { return r }
        let files = sources(dir)
        var jobFiles = Set<String>()

        if kinds.contains("celery"), let f = files.first(where: { $0.text.contains("Celery(") }) {
            let m = module(f.path), app = assigned(f.text, "Celery(").map { m + ":" + $0 } ?? m
            let celery = tool(dir, "celery")
            r.runners.append(Runner(title: "Celery worker", command: "\(celery) -A \(app) worker -l info", words: ["celery", "worker"],
                                    why: "it sends work to Celery, but no part runs a worker, so the tasks wait in the queue"))
            jobFiles.insert(f.path)
            let beat = files.filter { $0.text.contains("beat_schedule") || $0.text.contains("add_periodic_task") || $0.text.contains("@periodic_task") }
            if !beat.isEmpty {
                r.runners.append(Runner(title: "Celery beat", command: "\(celery) -A \(app) beat -l info", words: ["celery", "beat"],
                                        why: "it schedules Celery tasks, but no part runs beat, so they're never sent"))
                r.scheduler = "Celery beat"
                for b in beat { r.jobs += celeryBeat(b.text, file: b.path); jobFiles.insert(b.path) }
            }
        }
        if kinds.contains("rq"), let f = files.first(where: { $0.text.contains("from rq") || $0.text.contains("import rq") }) {
            r.runners.append(Runner(title: "RQ worker", command: "\(tool(dir, "rq")) worker", words: ["rq", "worker"],
                                    why: "it puts jobs on an RQ queue, but no part runs a worker, so they wait"))
            jobFiles.insert(f.path)
        }
        if kinds.contains("dramatiq"), let f = files.first(where: { $0.text.contains("dramatiq.actor") || $0.text.contains("@actor") }) {
            r.runners.append(Runner(title: "Dramatiq worker", command: "\(tool(dir, "dramatiq")) \(module(f.path))", words: ["dramatiq"],
                                    why: "it sends work to Dramatiq actors, but no part runs a worker, so it waits"))
            jobFiles.insert(f.path)
        }
        if kinds.contains("arq"), let f = files.first(where: { $0.text.contains("class WorkerSettings") }) {
            r.runners.append(Runner(title: "arq worker", command: "\(tool(dir, "arq")) \(module(f.path)).WorkerSettings", words: ["arq"],
                                    why: "it queues arq jobs, but no part runs a worker, so they wait"))
            if f.text.contains("cron(") { r.scheduler = r.scheduler ?? "arq, in its worker" }
            jobFiles.insert(f.path)
        }
        if kinds.contains("huey"), let f = files.first(where: { $0.text.contains("Huey(") }) {
            let name = ["RedisHuey(", "SqliteHuey(", "MemoryHuey(", "FileHuey(", "PriorityRedisHuey(", "Huey("].lazy.compactMap { assigned(f.text, $0) }.first ?? "huey"
            r.runners.append(Runner(title: "Huey consumer", command: "\(tool(dir, "huey_consumer")) \(module(f.path)).\(name)", words: ["huey_consumer"],
                                    why: "it queues Huey tasks, but no part runs the consumer, so they wait"))
            jobFiles.insert(f.path)
        }
        // Timers inside the app's own process: they run while the app does, and need no part of their own.
        for f in files {
            let aps = kinds.contains("apscheduler") ? apscheduler(f.text, file: f.path) : []
            let lib = kinds.contains("schedule") ? schedule(f.text, file: f.path) : []
            guard !aps.isEmpty || !lib.isEmpty else { continue }
            r.jobs += aps + lib; jobFiles.insert(f.path); r.inProcess = true
            if r.scheduler == nil { r.scheduler = aps.isEmpty ? "schedule, inside the app" : "APScheduler, inside the app" }
        }
        r.unset = unset(dir, files: files.filter { jobFiles.contains($0.path) }.map(\.text), given: given)
        return r
    }

    /// `"name": {"task": "app.tasks.cleanup", "schedule": crontab(minute=0)}` → cleanup, "crontab(minute=0)".
    static func celeryBeat(_ text: String, file: String) -> [Job] {
        text.matches(of: #/["']task["']\s*:\s*["']([\w\.]+)["']\s*,\s*["']schedule["']\s*:\s*([^,\n}]+)/#).map { m in
            let task = String(m.1).split(separator: ".").last.map(String.init) ?? String(m.1)
            let s = m.2.trimmingCharacters(in: .whitespaces)
            return Job(name: task, when: Double(s).map { "every \(seconds($0))" } ?? s, file: file)
        } + text.matches(of: #/add_periodic_task\(\s*([\w\.\(\)=, ]+?)\s*,\s*([\w\.]+)\.s\(/#).map { m in
            let s = m.1.trimmingCharacters(in: .whitespaces)
            return Job(name: String(m.2).split(separator: ".").last.map(String.init) ?? String(m.2), when: Double(s).map { "every \(seconds($0))" } ?? s, file: file)
        }
    }
    static func seconds(_ s: Double) -> String {
        s >= 3600 && s.truncatingRemainder(dividingBy: 3600) == 0 ? plural(Int(s / 3600), "hour")
            : s >= 60 && s.truncatingRemainder(dividingBy: 60) == 0 ? plural(Int(s / 60), "minute") : plural(Int(s), "second")
    }
    static func plural(_ n: Int, _ unit: String) -> String { n == 1 ? unit : "\(n) \(unit)s" }

    /// `sched.add_job(_run_job, trigger="interval", minutes=interval, …)` and `@sched.scheduled_job("cron", hour=3)`.
    static func apscheduler(_ text: String, file: String) -> [Job] {
        var out: [Job] = []
        // The call's arguments, up to its closing parenthesis, across lines.
        func args(after i: String.Index) -> String {
            var depth = 1, j = i
            while j < text.endIndex, depth > 0 {
                if text[j] == "(" { depth += 1 } else if text[j] == ")" { depth -= 1 }
                if depth > 0 { j = text.index(after: j) }
            }
            return String(text[i..<j])
        }
        for m in text.matches(of: #/\.add_job\(/#) {
            let a = args(after: m.range.upperBound)
            let parts = split(a)
            guard let fn = parts.first.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }), !fn.contains("=") else { continue }
            out.append(Job(name: fn.split(separator: ".").last.map(String.init) ?? fn, when: when(parts.dropFirst(), in: text), file: file))
        }
        for m in text.matches(of: #/@[\w\.]+\.scheduled_job\(/#) {
            let a = args(after: m.range.upperBound)
            let rest = text[m.range.upperBound...]
            guard let def = rest.firstMatch(of: #/def\s+(\w+)/#) else { continue }
            out.append(Job(name: String(def.1), when: when(split(a)[...], in: text), file: file))
        }
        return out
    }
    /// Arguments at the top level of a call, split on commas outside brackets and strings.
    static func split(_ a: String) -> [String] {
        var out: [String] = [], cur = "", depth = 0, quote: Character?
        for c in a {
            if let q = quote { cur.append(c); if c == q { quote = nil }; continue }
            if c == "\"" || c == "'" { quote = c } else if "([{".contains(c) { depth += 1 } else if ")]}".contains(c) { depth -= 1 }
            if c == ",", depth == 0 { out.append(cur); cur = "" } else { cur.append(c) }
        }
        if !cur.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(cur) }
        return out
    }
    /// The trigger in words: "every 5 minutes", "every few minutes (set by interval)", "cron hour=3 minute=0".
    static func when(_ args: ArraySlice<String>, in text: String = "") -> String {
        var kw: [(String, String)] = [], trigger = ""
        for a in args {
            let t = a.trimmingCharacters(in: .whitespacesAndNewlines)
            if let eq = t.firstIndex(of: "=") {
                let k = t[..<eq].trimmingCharacters(in: .whitespaces), v = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if k == "trigger" { trigger = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) } else { kw.append((k, v)) }
            } else if trigger.isEmpty, t.hasPrefix("\"") || t.hasPrefix("'") {
                trigger = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            } else if trigger.isEmpty, t.contains("Trigger(") {
                trigger = t
            }
        }
        let units = ["weeks": "week", "days": "day", "hours": "hour", "minutes": "minute", "seconds": "second"]
        if trigger == "interval" || (trigger.isEmpty && kw.contains { units[$0.0] != nil }) {
            if let (k, v) = kw.first(where: { units[$0.0] != nil }) {
                if let n = Int(v) { return "every " + plural(n, units[k]!) }
                return "every \(setting(v, in: text) ?? v) \(k)"
            }
            return "on an interval"
        }
        if trigger == "cron" {
            let fields = kw.filter { ["year", "month", "day", "week", "day_of_week", "hour", "minute", "second"].contains($0.0) }
            return fields.isEmpty ? "on a cron schedule" : "cron " + fields.map { "\($0.0)=\($0.1)" }.joined(separator: " ")
        }
        if trigger == "date" { return "once" }
        return trigger.isEmpty ? "on a timer" : trigger
    }
    /// The setting a value comes from: `minutes=interval` after `interval = max(1, int(settings.alert_interval_minutes))`
    /// is ALERT_INTERVAL_MINUTES; `os.getenv("POLL")` is POLL.
    static func setting(_ v: String, in text: String) -> String? {
        func named(_ t: Substring) -> String? {
            if let m = t.firstMatch(of: #/settings\.([a-z][a-z0-9_]*)/#) { return String(m.1).uppercased() }
            if let m = t.firstMatch(of: #/(?:getenv|environ\.get|environ\[)\(?\s*["']([A-Z][A-Z0-9_]*)["']/#) { return String(m.1) }
            return nil
        }
        if let direct = named(v[...]) { return direct }
        guard v.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix(v), let eq = l.dropFirst(v.count).trimmingCharacters(in: .whitespaces).first, eq == "=" || eq == ":" else { continue }
            if let n = named(l[...]) { return n }
        }
        return nil
    }

    /// `schedule.every(10).minutes.do(job)`, `schedule.every().day.at("03:00").do(backup)`.
    static func schedule(_ text: String, file: String) -> [Job] {
        text.matches(of: #/schedule\.every\((\d*)\)\.(\w+)(?:\.at\(["']([^"']+)["']\))?\.do\(\s*(\w+)/#).map { m in
            let n = Int(m.1) ?? 1, unit = String(m.2).hasSuffix("s") ? String(String(m.2).dropLast()) : String(m.2)
            return Job(name: String(m.4), when: "every " + plural(n, unit) + (m.3.map { " at \($0)" } ?? ""), file: file)
        }
    }

    /// Settings the job code reads (`settings.alerts_enabled`, `os.getenv("X")`) that .env doesn't set.
    static func unset(_ dir: String, files: [String], given: Set<String>) -> [String] {
        var keys: [String] = []
        for t in files {
            for m in t.matches(of: #/settings\.([a-z][a-z0-9_]*)/#) { keys.append(String(m.1).uppercased()) }
            for m in t.matches(of: #/(?:getenv|environ\.get|environ\[)\(?\s*["']([A-Z][A-Z0-9_]*)["']/#) { keys.append(String(m.1)) }
        }
        let env = [".env", ".env.local"].compactMap { try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
        let set = Set(EnvCheck.keys(env)).union(given)
        var seen = Set<String>()
        return keys.filter { !set.contains($0) && seen.insert($0).inserted }
    }

    /// The saved part that runs it, when one does.
    public static func part(_ runner: Runner, folder: String, in stack: Stack?) -> StackPart? {
        stack?.parts.first { p in (p.folder == folder || p.folder.isEmpty) && runner.words.allSatisfy { p.command.contains($0) } }
    }
    /// The saved part that runs the web app itself, which in-process timers live in.
    public static func appPart(folder: String, in stack: Stack?) -> StackPart? {
        let servers = ["uvicorn", "gunicorn", "hypercorn", "granian", "daphne", "flask", "manage.py", "fastapi", "waitress", "python"]
        return stack?.parts.first { p in p.folder == folder && servers.contains { p.command.contains($0) } && !p.command.contains("celery") }
    }

    /// The web app a Python folder serves and the command that runs it in development: FastAPI, Starlette, Litestar
    /// and Quart through uvicorn, Flask through its own server. nil when there's none (Django has manage.py).
    public static func webCommand(_ dir: String, port: UInt16?) -> String? {
        guard isApp(dir) else { return nil }
        let rank = ["main.py", "app.py", "app/main.py", "src/main.py", "src/app.py", "server.py", "api.py", "asgi.py", "wsgi.py", "app/__init__.py"]
        let files = sources(dir, limit: 300).sorted { (rank.firstIndex(of: $0.path) ?? 99, $0.path) < (rank.firstIndex(of: $1.path) ?? 99, $1.path) }
        let py = python(dir), p = port.map { " --port \($0)" } ?? ""
        for f in files {
            for call in ["FastAPI(", "Starlette(", "Litestar(", "Quart("] {
                if let v = assigned(f.text, call) {
                    return "\(py) -m uvicorn \(module(f.path)):\(v) --reload --reload-exclude .venv" + p
                }
            }
            if assigned(f.text, "Flask(") != nil { return "\(py) -m flask --app \(module(f.path)) run --debug" + p }
        }
        return nil
    }

    /// Words for a Jobs line: "2 timed jobs inside api" and the like.
    public static func summary(_ r: Report) -> String {
        let n = r.jobs.count
        if n > 0 { return (n == 1 ? "1 timed job" : "\(n) timed jobs") + (r.inProcess ? " inside the app" : "") }
        return r.runners.map(\.title).joined(separator: ", ")
    }

    /// Whether a process runs a part's command in its folder, though Devtop didn't start it (a worker started in a terminal).
    public static func running(_ part: StackPart, folder: String, root: String, procs: [Proc]) -> Bool {
        let dir = folder.isEmpty ? root : root + "/" + folder
        let words = part.command.split(separator: " ").map(String.init).filter { !$0.hasPrefix("-") && !$0.contains("=") }.map { ($0 as NSString).lastPathComponent }
        guard !words.isEmpty else { return false }
        return procs.contains { p in
            (p.cwd == dir || p.cwd.hasPrefix(dir + "/")) && words.allSatisfy { w in p.command.split(separator: " ").contains { ($0 as NSString).lastPathComponent == w } }
        }
    }
}
