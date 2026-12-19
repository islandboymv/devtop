import Foundation

/// A command a project runs on a schedule: a sitemap rebuild every hour, a sync script each weekday morning, a
/// backup at night. Unlike cron it belongs to the project: it can wait until the project is running, it runs once on
/// waking when the Mac slept through its time, and every run's output and result is kept.
public struct ScheduledTask: Codable, Sendable, Identifiable, Hashable {
    public enum Every: Codable, Sendable, Hashable {
        case minutes(Int)                       // every n minutes
        case hourly(minute: Int)
        case daily(hour: Int, minute: Int)
        case weekdays(hour: Int, minute: Int)   // Monday to Friday
        case weekly(weekday: Int, hour: Int, minute: Int) // 1 = Sunday … 7 = Saturday (Calendar's numbering)
    }
    public var id: String
    public var root: String
    public var name: String
    public var command: String
    public var folder: String                    // relative to the project; "" is the root
    public var every: Every
    public var enabled: Bool
    /// Runs only while one of the project's parts is running (a task that calls the app's own API, say).
    public var whileRunning: Bool
    /// When the Mac was asleep or off at its time: run once as soon as it can, rather than wait for the next time.
    public var catchUp: Bool
    public var created: Date
    public init(id: String = UUID().uuidString, root: String, name: String, command: String, folder: String = "", every: Every,
                enabled: Bool = true, whileRunning: Bool = false, catchUp: Bool = true, created: Date = Date()) {
        self.id = id; self.root = root; self.name = name; self.command = command; self.folder = folder; self.every = every
        self.enabled = enabled; self.whileRunning = whileRunning; self.catchUp = catchUp; self.created = created
    }

    /// The first time it should run after `date`.
    public func next(after date: Date, calendar: Calendar = .current) -> Date {
        func at(_ h: Int, _ m: Int, weekday: Int? = nil) -> DateComponents {
            var c = DateComponents(); c.hour = h; c.minute = m; c.second = 0; c.weekday = weekday; return c
        }
        switch every {
        case .minutes(let n):
            let step = Double(max(1, n) * 60)
            return Date(timeIntervalSince1970: (floor(date.timeIntervalSince1970 / step) + 1) * step)
        case .hourly(let m):
            var c = DateComponents(); c.minute = m; c.second = 0
            return calendar.nextDate(after: date, matching: c, matchingPolicy: .nextTime) ?? date.addingTimeInterval(3600)
        case .daily(let h, let m):
            return calendar.nextDate(after: date, matching: at(h, m), matchingPolicy: .nextTime) ?? date.addingTimeInterval(86400)
        case .weekdays(let h, let m):
            var d = date
            for _ in 0..<8 {
                d = calendar.nextDate(after: d, matching: at(h, m), matchingPolicy: .nextTime) ?? d.addingTimeInterval(86400)
                if !calendar.isDateInWeekend(d) { return d }
            }
            return d
        case .weekly(let w, let h, let m):
            return calendar.nextDate(after: date, matching: at(h, m, weekday: w), matchingPolicy: .nextTime) ?? date.addingTimeInterval(7 * 86400)
        }
    }

    public enum Decision: Equatable, Sendable { case wait, run, skip }
    /// Whether to run now, given when it last ran (or was created). A time missed by more than two minutes runs only
    /// with `catchUp`; otherwise it is skipped and the next time counts.
    public func decide(last: Date?, now: Date, calendar: Calendar = .current) -> Decision {
        let due = next(after: last ?? created, calendar: calendar)
        guard due <= now else { return .wait }
        return catchUp || now.timeIntervalSince(due) < 120 ? .run : .skip
    }

    /// "Every 15 minutes", "Daily at 02:00", "Weekdays at 09:00".
    public var phrase: String {
        func t(_ h: Int, _ m: Int) -> String { String(format: "%02d:%02d", h, m) }
        switch every {
        case .minutes(let n): return n == 1 ? "Every minute" : "Every \(n) minutes"
        case .hourly(let m): return m == 0 ? "Every hour" : "Every hour at :\(String(format: "%02d", m))"
        case .daily(let h, let m): return "Daily at \(t(h, m))"
        case .weekdays(let h, let m): return "Weekdays at \(t(h, m))"
        case .weekly(let w, let h, let m): return "\(Calendar.current.weekdaySymbols[(w - 1) % 7])s at \(t(h, m))"
        }
    }
}

/// One run of a task.
public struct TaskRun: Codable, Sendable, Hashable, Identifiable {
    public var task: String
    public var started: Date, ended: Date?
    public var status: Int32?           // exit status; nil while running or when it couldn't start
    public var skipped: Bool            // its time passed while the Mac was asleep and it doesn't catch up
    public var tail: [String]
    public var id: String { task + "\(started.timeIntervalSince1970)" }
    public var ok: Bool { status == 0 }
    public init(task: String, started: Date, ended: Date? = nil, status: Int32? = nil, skipped: Bool = false, tail: [String] = []) {
        self.task = task; self.started = started; self.ended = ended; self.status = status; self.skipped = skipped; self.tail = tail
    }
}

public enum TaskFile {
    public static var path = Paths.support + "/tasks.json"
    public static var runsPath = Paths.support + "/task-runs.json"
    public static func load() -> [ScheduledTask] { read(path) ?? [] }
    public static func save(_ t: [ScheduledTask]) { write(t, path) }
    public static func runs() -> [TaskRun] { read(runsPath) ?? [] }
    /// The last 20 runs of each task.
    public static func save(runs: [TaskRun]) {
        let keep = Dictionary(grouping: runs, by: \.task).flatMap { $0.value.sorted { $0.started > $1.started }.prefix(20) }
        write(keep, runsPath)
    }
    static func read<T: Decodable>(_ p: String) -> T? { FileManager.default.contents(atPath: p).flatMap { try? JSONDecoder.devtop.decode(T.self, from: $0) } }
    static func write<T: Encodable>(_ v: T, _ p: String) {
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if let d = try? JSONEncoder.devtop.encode(v) { try? d.write(to: URL(fileURLWithPath: p), options: .atomic) }
    }

    /// Where a task's output goes; each run replaces the last.
    public static func logPath(_ t: ScheduledTask) -> String {
        "\(StackRunner.logs)/\((t.root as NSString).lastPathComponent)/task-\(t.name.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)).log"
    }

    /// Runs the task in a login shell (so it has the same PATH as Terminal), at most an hour, and returns the run.
    public static func run(_ t: ScheduledTask, path: String? = nil, timeout: TimeInterval = 3600) -> TaskRun {
        var r = TaskRun(task: t.id, started: Date())
        let log = logPath(t), dir = t.folder.isEmpty ? t.root : t.root + "/" + t.folder
        try? FileManager.default.createDirectory(atPath: (log as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log, contents: Data("── \(r.started) · \(t.command)\n".utf8), attributes: [.posixPermissions: 0o600])
        guard let h = FileHandle(forWritingAtPath: log) else { r.ended = Date(); return r }
        h.seekToEndOfFile()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", t.command]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment; if let path { env["PATH"] = path }
        p.environment = env
        p.standardOutput = h; p.standardError = h; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            h.write(Data("Couldn't start: \(error.localizedDescription)\n".utf8)); try? h.close()
            r.ended = Date(); r.tail = StackRunner.tail(log, lines: 20); return r
        }
        let stop = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        p.waitUntilExit(); stop.cancel(); try? h.close()
        r.ended = Date(); r.status = p.terminationStatus; r.tail = StackRunner.tail(log, lines: 20)
        return r
    }

    /// A cron route and how often production calls it: vercel.json's crons, or app/api/cron/<name>/route.ts (hourly).
    public static func cronRoutes(_ dir: String) -> [(path: String, every: ScheduledTask.Every)] {
        var out: [(path: String, every: ScheduledTask.Every)] = []
        if let d = FileManager.default.contents(atPath: dir + "/vercel.json"), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let crons = j["crons"] as? [[String: Any]] {
            for c in crons { if let p = c["path"] as? String { out.append((p, every(cron: c["schedule"] as? String ?? ""))) } }
        }
        for base in ["app/api/cron", "src/app/api/cron", "pages/api/cron", "src/pages/api/cron"] {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: dir + "/" + base)) ?? []).sorted() where !name.hasPrefix(".") {
                let path = "/api/cron/" + name.replacingOccurrences(of: ".ts", with: "").replacingOccurrences(of: ".js", with: "")
                if !out.contains(where: { $0.path == path }) { out.append((path, .hourly(minute: 0))) }
            }
        }
        return out
    }
    /// "*/15 * * * *" → every 15 minutes, "0 3 * * *" → daily at 03:00, anything else hourly.
    static func every(cron: String) -> ScheduledTask.Every {
        let f = cron.split(separator: " ").map(String.init)
        guard f.count == 5 else { return .hourly(minute: 0) }
        if f[0].hasPrefix("*/"), let n = Int(f[0].dropFirst(2)), f[1] == "*" { return .minutes(n) }
        if let m = Int(f[0]), let h = Int(f[1]), f[2] == "*", f[3] == "*", f[4] == "*" { return .daily(hour: h, minute: m) }
        if let m = Int(f[0]), f[1] == "*" { return .hourly(minute: m) }
        return .hourly(minute: 0)
    }
    static func envHas(_ dir: String, _ key: String) -> Bool {
        [".env", ".env.local", ".env.example"].contains { ((try? String(contentsOfFile: dir + "/" + $0, encoding: .utf8)) ?? "").contains(key + "=") }
    }

    /// Ready-made tasks that fit a project, from what is in it.
    /// Looks in the project folder and in each of its parts' folders (a Laravel API in backend/, say).
    /// `ports`: the port each folder's web part has, so a cron route can be called on it.
    public static func suggestions(_ root: String, folders: [String] = [], ports: [String: UInt16] = [:]) -> [ScheduledTask] {
        var seenFolders = Set<String>(), seen = Set<String>()
        return ([""] + folders).filter { seenFolders.insert($0).inserted }.flatMap { f in
            suggestions(in: f.isEmpty ? root : root + "/" + f, port: ports[f]).map { s -> ScheduledTask in
                var t = s; t.root = root; t.folder = t.command.hasPrefix("git ") ? "" : f; return t
            }
        }.filter { seen.insert($0.folder + "|" + $0.command).inserted }
    }

    static func suggestions(in root: String, port: UInt16? = nil) -> [ScheduledTask] {
        let fm = FileManager.default
        var out: [ScheduledTask] = []
        // Cron routes a host calls in production (Vercel crons, /api/cron/… routes): nothing calls them while
        // developing, so a task does, on the part's port, with the CRON_SECRET the route checks.
        if let port {
            for c in cronRoutes(root) {
                // The secret is read from the app's own env file when the task runs, never stored in the task.
                let read = "S=$(grep -h '^CRON_SECRET=' .env.local .env 2>/dev/null | head -1 | cut -d= -f2- | tr -d \"\\\"'\"); "
                let cmd = envHas(root, "CRON_SECRET") ? read + "curl -fsS -H \"Authorization: Bearer $S\" http://127.0.0.1:\(port)\(c.path)"
                    : "curl -fsS http://127.0.0.1:\(port)\(c.path)"
                out.append(ScheduledTask(root: root, name: "Call " + c.path, command: cmd, every: c.every))
            }
        }
        if let d = fm.contents(atPath: root + "/package.json"), let pkg = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let scripts = pkg["scripts"] as? [String: String] {
            let runner = fm.fileExists(atPath: root + "/pnpm-lock.yaml") ? "pnpm" : fm.fileExists(atPath: root + "/bun.lockb") || fm.fileExists(atPath: root + "/bun.lock") ? "bun" : fm.fileExists(atPath: root + "/yarn.lock") ? "yarn" : "npm run"
            for (k, every) in [("sitemap", ScheduledTask.Every.daily(hour: 3, minute: 0)), ("sync", .hourly(minute: 0)), ("cron", .minutes(15)), ("backup", .daily(hour: 2, minute: 0))] {
                if let key = scripts.keys.sorted().first(where: { $0.lowercased().contains(k) }) {
                    out.append(ScheduledTask(root: root, name: key, command: "\(runner) \(key)", every: every))
                }
            }
        }
        if fm.fileExists(atPath: root + "/artisan") {
            // Not what the app's own schedule already does.
            let scheduled = LaravelJobs.declared(root).map(\.command).joined(separator: " ").lowercased()
            if !scheduled.contains("prune") {
                out.append(ScheduledTask(root: root, name: "Prune old models", command: "php artisan model:prune", every: .daily(hour: 3, minute: 0)))
            }
            if (try? String(contentsOfFile: root + "/composer.json", encoding: .utf8))?.contains("laravel/sanctum") == true, !scheduled.contains("token") {
                out.append(ScheduledTask(root: root, name: "Clear expired tokens", command: "php artisan sanctum:prune-expired --hours=24", every: .daily(hour: 4, minute: 0)))
            }
        }
        if fm.fileExists(atPath: root + "/manage.py") {
            out.append(ScheduledTask(root: root, name: "Clear expired sessions", command: "python manage.py clearsessions", every: .daily(hour: 3, minute: 0)))
        }
        if fm.fileExists(atPath: root + "/.git") {
            out.append(ScheduledTask(root: root, name: "Fetch from remote", command: "git fetch --all --prune --quiet", every: .hourly(minute: 0)))
        }
        return out
    }
}
