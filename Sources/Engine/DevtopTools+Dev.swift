import Foundation

extension DevtopTools {
    /// Tests, dumps, health and databases: what an assistant needs while working in a project.
    static func devTools(_ env: Env) -> [MCPTool] {
        let project: [String: any Sendable] = ["type": "string", "description": "The project's folder name, such as shop. Leave out to use the project the folder below is in."]
        let folder: [String: any Sendable] = ["type": "string", "description": "The folder you are working in; Devtop picks the project it belongs to."]
        let app: [String: any Sendable] = ["type": "string", "description": "In a monorepo, one app: a part's name (api) or its folder (backend). Leave out for all of them."]
        return [
            MCPTool("run_tests", "Run a project's tests the way the developer set them up (each app's, in a monorepo, plus Playwright, Cypress and e2e suites anywhere in it; a suite that starts its own servers on the parts' ports runs only when named as part), and say what passed and what failed: each failure with its test, file:line and message. Use failed_only to run only the tests that failed last time, after a fix.",
                    concurrent: 1, properties: ["project": project, "folder": folder, "part": app,
                                                "failed_only": ["type": "boolean", "description": "Run only the tests that failed in the last run."],
                                                "filter": ["type": "string", "description": "Run only tests whose name contains this (for pytest and RSpec: a test file or node id)."],
                                                "timeout_seconds": ["type": "number", "description": "Stop the run after this long. 600 when left out; at most 3600."]]) { a, call in
                try runTests(a, env, call)
            },
            MCPTool("last_test_results", "The result of the last test run of each of a project's apps, from Devtop's Tests tab, without running anything. To run them again, use run_tests.",
                    properties: ["project": project, "folder": folder]) { a in
                try lastTestResults(a, env)
            },
            MCPTool("read_dumps", "The latest PHP dump() output Devtop's dump catcher caught (port 8139), newest first: the dumped value, where dump() was called and the request or command that ran it.",
                    properties: ["project": ["type": "string", "description": "Only dumps from this project's files. Leave out for all."], "folder": folder,
                                 "count": ["type": "integer", "description": "How many, newest first. 10 when left out; at most 50."]]) { a in
                try readDumps(a, env)
            },
            MCPTool("project_health", "Can the project run: its .env against the example, installed packages, the Laravel app key, tool versions, whether each saved part's command is found on the PATH Devtop starts parts with, whether the database servers its .env names accept connections, databases its .env names, pending migrations, ports held by something else, addresses .devtop.yaml asks for and, while the project runs, its smoke checks (set_smoke). Each problem comes with its fix. Changes nothing. For problems across every project (port clashes, stuck servers), use find_problems.",
                    properties: ["project": project, "folder": folder,
                                 "audit": ["type": "boolean", "description": "Also audit the packages for known security problems (slower; uses the network)."]]) { a in
                try projectHealth(a, env)
            },
            MCPTool("list_jobs", "A project's background work. Laravel: whether a queue worker and the scheduler run, failed jobs, and what the scheduler runs next. Python: the workers its code needs (Celery, RQ, Dramatiq, arq, Huey) and whether a part runs each, its timed jobs (APScheduler, Celery beat, schedule) with how often, and settings they read that .env doesn't set. Also the tasks Devtop runs on a timer for the project.",
                    properties: ["project": project, "folder": folder, "part": app]) { a in
                try listJobs(a, env)
            },
            MCPTool("retry_failed_jobs", "Send a Laravel project's failed jobs back to the queue (php artisan queue:retry), all of them or one by its id from list_jobs.",
                    changes: true, properties: ["project": project, "folder": folder, "part": app,
                                                "id": ["type": "string", "description": "The failed job's id. Leave out to retry all of them."]]) { a in
                try retryFailedJobs(a, env)
            },
            MCPTool("list_databases", "The databases a project's .env files name, the server each is on (engine, port, who runs it), whether that server is running and whether the database exists. Passwords are never shown.",
                    properties: ["project": project, "folder": folder]) { a in
                try listDatabases(a, env)
            },
            MCPTool("query_database", "Run one read-only SQL query (SELECT, WITH, SHOW, EXPLAIN, DESCRIBE) on one of the project's PostgreSQL or MySQL databases. Writes are refused, and the server is told the session is read only too.",
                    properties: ["project": project, "folder": folder,
                                 "sql": ["type": "string", "description": "One statement that only reads."],
                                 "database": ["type": "string", "description": "Which of the project's databases. Leave out when it has one."],
                                 "limit": ["type": "integer", "description": "Most rows to show. 100 when left out; at most 500."]],
                    required: ["sql"]) { a in
                try queryDatabase(a, env)
            },
        ]
    }

    // MARK: - Where things come from; tests replace these

    /// Database servers on this Mac: Devtop's own, DBngin's, Homebrew's and any started by hand.
    nonisolated(unsafe) static var dbServers: ([Proc]) -> [DBServer] = { DBControl.all(procs: $0).databases }
    /// The databases on a running server; nil when it can't be asked.
    nonisolated(unsafe) static var dbNames: (DBServer) -> [String]? = { s in
        let i = DBProbe.info(s)
        return i.problem == nil ? i.databases.map(\.name) : nil
    }
    nonisolated(unsafe) static var dbQuery: (DBServer, String, String) throws -> DBBrowser.Result = { try DBBrowser.query($0, $1, $2) }
    /// `php artisan …` in a folder, its output.
    nonisolated(unsafe) static var artisan: (String, String) -> String = { LaravelJobs.artisan($0, $1) }

    // MARK: - Which project

    /// The saved project's folder, else (like `devtop test`) the folder given when it isn't in a saved project.
    static func projectRoot(_ a: [String: Any], _ env: Env) throws -> String {
        do { return try stack(a, env).root } catch let e as ToolFailure {
            if a.string("project") == nil, let f = a.string("folder") {
                let path = URL(fileURLWithPath: (f as NSString).expandingTildeInPath).standardizedFileURL.path
                var dir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue { return path }
            }
            throw e
        }
    }
    static func folderArg(_ a: [String: Any]) -> String? {
        a.string("folder").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path }
    }
    static func name(_ root: String, _ folder: String) -> String {
        (root as NSString).lastPathComponent + (folder.isEmpty ? "" : "/" + folder)
    }

    /// The app folders `part` picks: a saved part's folder, or an app folder by its path or last name.
    static func pickFolders(_ folders: [String], root: String, _ a: [String: Any], _ env: Env) throws -> [String] {
        guard let p = a.string("part") else {
            // Working inside one app of a monorepo: only that app, as `devtop test` does.
            if a.string("project") == nil, let f = folderArg(a),
               let mine = folders.filter({ !$0.isEmpty && (f == root + "/" + $0 || f.hasPrefix(root + "/" + $0 + "/")) }).max(by: { $0.count < $1.count }) {
                return [mine]
            }
            return folders
        }
        let saved = env.stacks().first { $0.root == root }?.parts.first { $0.name.lowercased() == p.lowercased() }?.folder
        let want = p.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let found = folders.filter { f in
            if let saved { return f == saved }
            return f.lowercased() == want || (f as NSString).lastPathComponent.lowercased() == want || (want == "root" && f.isEmpty)
        }
        if found.isEmpty {
            throw ToolFailure("\((root as NSString).lastPathComponent) has no app called \(p). Apps: " + folders.map { $0.isEmpty ? "(the project folder)" : $0 }.joined(separator: ", "))
        }
        return found
    }

    // MARK: - Tests

    static func runTests(_ a: [String: Any], _ env: Env, _ call: MCPCall) throws -> String {
        let root = try projectRoot(a, env)
        let all = TestDetect.plans(root, ports: Set(env.stacks().first { $0.root == root }?.parts.flatMap(\.ports) ?? []))
        if all.isEmpty { throw ToolFailure("No tests found in \(root). The developer can set the command on the project's Tests tab in Devtop.") }
        let folders = try pickFolders(all.map(\.folder), root: root, a, env)
        let plans = all.filter { folders.contains($0.folder) }
        let failedOnly = a.bool("failed_only"), filter = a.string("filter")
        if failedOnly && filter != nil { throw ToolFailure("Use failed_only or filter, not both.") }
        let timeout = min(max(a.double("timeout_seconds") ?? 600, 1), 3600)
        let last = TestFile.results()
        var out: [String] = []
        for plan in plans {
            if call.isCancelled { throw ToolFailure("Cancelled.") }
            let label = name(root, plan.folder), key = TestFile.key(root, plan.folder)
            // A suite that starts its own servers on the parts' ports runs only when asked for by name.
            if let note = plan.note, plans.count > 1 || a.string("part") == nil {
                out.append("\(label) (\(plan.command)): skipped. \(note) To run it anyway, give part \"\(plan.folder)\".")
                continue
            }
            var only: [TestFailure] = []
            if failedOnly {
                only = last[key]?.report?.failures ?? []
                if only.isEmpty { out.append("\(label): no failures from the last run, so nothing to run again."); continue }
                if !plan.filters(only) {
                    out.append("\(label): \(plan.rerunsFailures ? "the earlier failures can't be picked out one by one" : "\(plan.tool.name) can't run single tests"); running them all.")
                    only = []
                }
            } else if let filter {
                guard plan.rerunsFailures else {
                    out.append("\(label): \(plan.tool.name) (\(plan.command)) can't run single tests, so it was skipped. Leave out filter to run them all.")
                    continue
                }
                only = [TestFailure(name: filter, message: "", key: filter)]
            }
            let job = TestJob(plan: plan, root: root, only: only)
            let tail = Tail(40)
            final class Flag: @unchecked Sendable { var on = false }
            let timedOut = Flag()
            call.whenCancelled { job.cancel() }
            let stop = DispatchWorkItem { timedOut.on = true; job.cancel() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            let r = job.run { tail.add($0) }
            stop.cancel()
            if call.isCancelled { throw ToolFailure("Cancelled.") }
            if r.cancelled {
                out.append("\(label): stopped after \(Int(timeout)) seconds without finishing. Raise timeout_seconds or use filter.\nLast output:\n" + tail.lines.suffix(15).map { "  " + $0 }.joined(separator: "\n"))
                continue
            }
            // A filtered run isn't the project's result: only full runs and re-runs of failures are kept for the Tests tab.
            let keep = filter == nil ? r.merged(after: last[key]?.report) : r
            if filter == nil { TestFile.save(keep) }
            out.append(describe(keep, label: label, root: root, ran: r, tail: tail.lines, filtered: filter))
        }
        // Apps of the project that have nothing to run, so a short answer isn't read as all of it.
        if a.string("part") == nil, let st = env.stacks().first(where: { $0.root == root }) {
            let tested = Set(all.map(\.folder))
            for f in Set(st.parts.map(\.folder)).subtracting(tested).sorted() where !f.isEmpty || !tested.contains("") {
                out.append("\(name(root, f)): no tests set up (no test script or test runner found).")
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// "shop/api: 1 failed, 12 passed in 3.1s", then each failure.
    static func describe(_ keep: TestResult, label: String, root: String, ran r: TestResult, tail: [String], filtered: String?) -> String {
        let head = keep.report.map(\.summary) ?? (r.status == 0 ? "passed" : r.status == nil ? "didn't start" : "failed (exit \(r.status!))")
        let scope = filtered.map { " (only tests matching \"\($0)\")" } ?? (r.onlyFailed ? " (earlier failures only; counted with the run before)" : "")
        var lines = ["\(label): \(keep.ok ? "PASSED" : "FAILED") — \(head) in \(r.took)" + scope]
        if let note = keep.note { lines.append("  " + note) }
        let failures = keep.report?.failures ?? []
        for f in failures.prefix(30) {
            lines.append("  ✗ " + (f.suite.isEmpty || f.name.contains(f.suite) ? f.name : f.shownSuite(in: root) + " › " + f.name))
            if let at = f.location(in: root) { lines.append("    " + at) }
            for l in f.message.split(whereSeparator: \.isNewline).prefix(4) { lines.append("    " + l.prefix(300)) }
        }
        if failures.count > 30 { lines.append("  and \(failures.count - 30) more failures") }
        // Failed with nothing to show for it (it didn't start, or crashed before reporting): its last output says why.
        if !keep.ok && failures.isEmpty && !tail.isEmpty {
            lines.append("Last output:"); lines += tail.suffix(25).map { "  " + $0 }
        }
        lines.append("Command: " + r.command)
        return lines.joined(separator: "\n")
    }

    /// The last lines a run printed.
    final class Tail: @unchecked Sendable {
        private let lock = NSLock(), size: Int
        private var buf: [String] = []
        init(_ size: Int) { self.size = size }
        func add(_ s: String) {
            lock.lock(); defer { lock.unlock() }
            for l in s.split(separator: "\n", omittingEmptySubsequences: false) { buf.append(String(l.prefix(400))) }
            if buf.count > size { buf.removeFirst(buf.count - size) }
        }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return buf }
    }

    static func lastTestResults(_ a: [String: Any], _ env: Env) throws -> String {
        let root = try projectRoot(a, env)
        let results = TestFile.results()
        let mine = results.values.filter { $0.root == root }.sorted { $0.folder < $1.folder }
        if mine.isEmpty { return "\((root as NSString).lastPathComponent)'s tests haven't been run in Devtop yet. Use run_tests." }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
        return mine.map { r in
            describe(r, label: name(root, r.folder) + " (\(f.string(from: r.started)))", root: root, ran: r, tail: [], filtered: nil)
        }.joined(separator: "\n\n")
    }

    // MARK: - Dumps

    static func readDumps(_ a: [String: Any], _ env: Env) throws -> String {
        var root: String?
        if a.string("project") != nil || a.string("folder") != nil { root = try projectRoot(a, env) }
        let n = min(max(a.int("count") ?? 10, 1), 50)
        let roots = Array(Set(env.stacks().map(\.root) + (root.map { [$0] } ?? [])))
        var dumps = PHPDev.keptDumps()
        if let root { dumps = dumps.filter { $0.project(in: roots) == root } }
        let listening = ProjectService.listening(PHPDev.dumpPort)
        let status = listening ? "Devtop's dump catcher is listening on :\(PHPDev.dumpPort)."
            : "Devtop's dump catcher isn't running: the developer switches it on with Catch Dumps on a PHP project's Dumps tab, then restarts the project so dump() is sent to it."
        guard !dumps.isEmpty else {
            return "No dumps caught\(root.map { " from \(($0 as NSString).lastPathComponent)" } ?? "") yet. \(status)"
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let shown = dumps.sorted { $0.time > $1.time }.prefix(n).map { d -> String in
            var head = f.string(from: d.time)
            if let l = d.label, !l.isEmpty { head += " · " + l }
            if let o = d.origin { head += " · " + o }
            if let file = d.file {
                let r = root ?? d.project(in: roots)
                let rel = r.map { file.hasPrefix($0 + "/") ? String(file.dropFirst($0.count + 1)) : file } ?? file
                head += "\n" + rel + (d.line.map { ":\($0)" } ?? "")
            }
            let text = d.text.count > 4000 ? String(d.text.prefix(4000)) + "\n… (\(d.text.count - 4000) more characters)" : d.text
            return head + "\n" + text
        }
        return shown.joined(separator: "\n\n────────\n\n") + (listening ? "" : "\n\n" + status)
    }

    // MARK: - Health

    static func projectHealth(_ a: [String: Any], _ env: Env) throws -> String {
        let root = try projectRoot(a, env)
        typealias Check = ProjectHealth.Check
        var checks: [(check: Check, folder: String)] = ProjectHealth.all(root, parts: env.stacks().first { $0.root == root }?.parts ?? [])
        // Each saved part's program, found the way Devtop starts it.
        checks += commandChecks(env.stacks().first { $0.root == root }?.parts ?? [], root: root, env: env.partEnv()).map { ($0, "") }
        // Background parts its code needs.
        if let s = env.stacks().first(where: { $0.root == root }) {
            checks += missing(s, env).map { m in (Check(id: "part-" + m.part.name, title: "No " + m.part.name, detail: m.why + "; add_missing_parts adds it", ok: false), "") }
        }
        // The database servers its .env files name accept connections on their ports (passwords are never read out).
        let reached = databaseChecks(ProjectDB.read(root), connects: env.connects)
        checks += reached.map { ($0, "") }
        let down = Set(reached.filter { !$0.ok }.map(\.id))
        // Databases its .env files name, on servers that are running.
        let uses = ProjectDB.read(root).filter { $0.database != nil && !down.contains(dbPortID($0)) }
        if !uses.isEmpty {
            let servers = dbServers(env.procs())
            for u in uses {
                let db = u.database!
                let title = "Database \(db)"
                let on = servers.filter { serves($0, u) }
                guard let s = on.first(where: \.running) ?? on.first else {
                    checks.append((Check(id: "db-" + db, title: title, detail: "No \(u.engine) server on port \(u.port.map(String.init) ?? "?"); list_databases shows the servers there are", ok: false), "")); continue
                }
                guard s.running else {
                    checks.append((Check(id: "db-" + db, title: title, detail: "\(s.type) on :\(s.port) isn't running; start it in Devtop's Databases screen (\(s.source.rawValue))", ok: false), "")); continue
                }
                guard let names = dbNames(s) else {
                    checks.append((Check(id: "db-" + db, title: title, detail: "\(s.type) on :\(s.port) is running but couldn't be asked which databases it has", ok: false), "")); continue
                }
                let ok = names.contains(db)
                checks.append((Check(id: "db-" + db, title: title, detail: ok ? "Exists on \(s.type) :\(s.port)" : "Not created on \(s.type) :\(s.port)", ok: ok,
                                     fix: ok ? nil : .command(s.engine == "postgresql" ? "createdb -h 127.0.0.1 -p \(s.port) -U postgres \(db)" : "mysql -h 127.0.0.1 -P \(s.port) -u root -e 'CREATE DATABASE `\(db)`'")), ""))
            }
        }
        // Migrations not run yet, in each Laravel app with its packages installed.
        for dir in laravelFolders(root) where FileManager.default.fileExists(atPath: (dir.isEmpty ? root : root + "/" + dir) + "/vendor/autoload.php") {
            let path = dir.isEmpty ? root : root + "/" + dir
            checks.append((migrationCheck(artisan(path, "migrate:status")), dir))
        }
        // Ports its saved parts need that another project's process holds.
        let procs = env.procs()
        for p in env.stacks().first(where: { $0.root == root })?.parts ?? [] {
            guard let port = p.port, let holder = procs.first(where: { $0.listeners.contains { $0.port == port } }) else { continue }
            if let r = holder.projectRoot, r == root || r.hasPrefix(root + "/") { continue }
            if env.running().contains(where: { $0.root == root && $0.part == p.name && $0.pid == holder.key.pid }) { continue }
            checks.append((Check(id: "port-" + p.name, title: "Port \(port)", detail: "\(p.name) needs it; \(holder.label) (PID \(holder.key.pid)) has it. Use free_port for another one, or stop_port if it is left over", ok: false), ""))
        }
        // Addresses .devtop.yaml names that aren't set up.
        if let cfg = ProjectConfig.load(root), !cfg.domains.isEmpty {
            let have = Set(env.routes().map(\.domain))
            let missing = cfg.domains.filter { !have.contains($0) }
            checks.append((Check(id: "domains", title: "Address" + (cfg.domains.count == 1 ? "" : "es"),
                                 detail: missing.isEmpty ? cfg.domains.joined(separator: ", ") + " set up" : missing.joined(separator: ", ") + " from .devtop.yaml not set up in Devtop's Domains screen",
                                 ok: missing.isEmpty), ""))
        }
        // The project's smoke checks, while it runs.
        checks += smokeHealthChecks(env.stacks().first { $0.root == root }, env).map { ($0, "") }
        if a.bool("audit") {
            for part in ProjectPart.read(root) {
                let dir = part.folder.isEmpty ? root : root + "/" + part.folder
                guard let audit = PackageAudit.run(dir) else { continue }
                checks.append((Check(id: "packages", title: "Packages", detail: audit.summary, ok: audit.serious == 0, fix: audit.serious > 0 ? audit.fix.map(ProjectHealth.Fix.command) : nil), part.folder))
            }
        }
        if checks.isEmpty { return "Nothing to check in \(root): no .env example, packages or databases Devtop knows about." }
        let bad = checks.filter { !$0.check.ok }
        var out = [bad.isEmpty ? "\((root as NSString).lastPathComponent) is ready to run: all \(checks.count) checks pass." : "\((root as NSString).lastPathComponent): \(bad.count) of \(checks.count) checks need fixing."]
        for c in bad + checks.filter(\.check.ok) {
            let where_ = c.folder.isEmpty ? "" : c.folder + " · "
            out.append("\(c.check.ok ? "✓" : "✗") \(where_)\(c.check.title): \(c.check.detail)")
            if !c.check.ok, let fix = c.check.fix { out.append("    Fix: " + describe(fix, folder: c.folder)) }
        }
        return out.joined(separator: "\n")
    }

    /// One check per saved part whose command runs a program: whether Devtop's shell finds it. Each program is
    /// looked up once per folder.
    static func commandChecks(_ parts: [StackPart], root: String, env: [String: String]) -> [ProjectHealth.Check] {
        var seen: [String: Bool] = [:], out: [ProjectHealth.Check] = []
        for p in parts {
            guard let prog = PartCommand.program(p.command) else { continue }
            let dir = p.folder.isEmpty ? root : root + "/" + p.folder
            let key = dir + "|" + prog
            let ok = seen[key] ?? PartCommand.resolves(prog, in: dir, root: root, env: StackRunner.environment(for: p, base: env))
            seen[key] = ok
            out.append(.init(id: "command-" + p.name, title: "\(p.name) command",
                             detail: ok ? "\(prog) is found the way Devtop starts it" : PartCommand.fix(prog), ok: ok))
        }
        return out
    }

    static func dbPortID(_ u: ProjectDB) -> String { "db-port-\(u.engine)-\(u.port.map(String.init) ?? "")" }

    /// Whether each database server the project's .env names (on this Mac) accepts connections on its port.
    static func databaseChecks(_ uses: [ProjectDB], connects: (UInt16) -> Bool) -> [ProjectHealth.Check] {
        var seen = Set<String>(), out: [ProjectHealth.Check] = []
        for u in uses where u.isLocal {
            guard let port = u.port, seen.insert(dbPortID(u)).inserted else { continue }
            let name = ["postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "redis": "Redis", "mongodb": "MongoDB"][u.engine] ?? u.engine
            let ok = connects(port)
            out.append(.init(id: dbPortID(u), title: "\(name) on :\(port)",
                             detail: ok ? "Accepts connections" : "Nothing accepts connections on port \(port), which .env names. Start it (DBngin, or Devtop's Services screen), or fix the port in .env",
                             ok: ok))
        }
        return out
    }

    static func serves(_ s: DBServer, _ u: ProjectDB) -> Bool {
        (u.engine == s.engine || (u.engine == "mysql" && s.engine == "mariadb")) && u.port == s.port
    }

    static func describe(_ fix: ProjectHealth.Fix, folder: String) -> String {
        let in_ = folder.isEmpty ? "in the project folder" : "in \(folder)"
        switch fix {
        case .command(let c): return "run `\(c)` \(in_)"
        case .createEnv(let ex): return "copy \(ex) to .env \(in_), then fill in its values"
        case .addKeys(let ex, let keys): return "add \(keys.joined(separator: ", ")) to .env \(in_) (\(ex) shows their example values)"
        case .fillSecrets(let keys): return "the developer fills \(keys.joined(separator: ", ")) from 1Password on the project's Health tab in Devtop"
        case .moveOldBackups(let f): return "the developer moves \(f.joined(separator: ", ")) into Devtop's backups with Move on the project's Health tab in Devtop"
        case .importSecrets(let f): return "the developer imports \(f) with the team's passphrase on the project's Health tab in Devtop"
        }
    }

    /// From `php artisan migrate:status`: how many migrations are pending, or why it couldn't tell.
    static func migrationCheck(_ out: String) -> ProjectHealth.Check {
        let lines = out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // "2024_01_01_000000_create_orders_table ........ Pending", or the older table: "| No   | 2024_… |".
        let pending = lines.filter { $0.hasSuffix("Pending") || $0.hasPrefix("| No ") }
            .map { l in l.replacingOccurrences(of: #"^\|\s*No\s*\|\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*(\.{2,}|\|).*$"#, with: "", options: .regularExpression) }
        let ran = lines.contains { $0.range(of: #"\]\s+Ran$|^\|\s*Yes\s"#, options: .regularExpression) != nil }
        if !pending.isEmpty {
            return .init(id: "migrations", title: "Migrations", detail: "\(pending.count) pending: " + pending.prefix(3).joined(separator: ", ") + (pending.count > 3 ? "…" : ""),
                         ok: false, fix: .command("php artisan migrate"))
        }
        if ran { return .init(id: "migrations", title: "Migrations", detail: "All run", ok: true) }
        let lower = lines.map { $0.lowercased() }
        if lower.contains(where: { $0.contains("migration table not found") }) {
            return .init(id: "migrations", title: "Migrations", detail: "None run yet", ok: false, fix: .command("php artisan migrate"))
        }
        if lower.contains(where: { $0.contains("no migrations found") }) { return .init(id: "migrations", title: "Migrations", detail: "The app has none", ok: true) }
        if lower.contains(where: { $0.contains("vendor/autoload.php") }) {
            return .init(id: "migrations", title: "Migrations", detail: "Can't check until the PHP packages are installed", ok: false, fix: .command("composer install"))
        }
        let why = lines.first { $0.contains("SQLSTATE") } ?? lines.first { $0.lowercased().contains("error") || $0.lowercased().contains("exception") } ?? lines.last ?? "artisan printed nothing"
        return .init(id: "migrations", title: "Migrations", detail: "Couldn't check: " + String(why.prefix(240)), ok: false)
    }

    // MARK: - Jobs

    /// The project's Laravel apps, as folders relative to it ("" is the project itself).
    static func laravelFolders(_ root: String) -> [String] {
        LaravelJobs.folders(root)
    }

    static func listJobs(_ a: [String: Any], _ env: Env) throws -> String {
        let root = try projectRoot(a, env)
        let st = env.stacks().first { $0.root == root }
        let running = env.running(), open = Set(env.procs().flatMap { $0.listeners.map(\.port) })
        var out: [String] = []
        let apps = laravelFolders(root)
        for dir in apps.isEmpty ? [] : try pickFolders(apps, root: root, a, env) {
            let path = dir.isEmpty ? root : root + "/" + dir
            out.append("── \(name(root, dir)) (Laravel)")
            for (title, words, command) in [("Queue worker", LaravelJobs.workerWords, LaravelJobs.workerCommand(path)), ("Scheduler", LaravelJobs.schedulerWords, "php artisan schedule:work")] {
                if title == "Queue worker", LaravelJobs.runsAtOnce(path) {
                    out.append("Queue worker: not needed, jobs run as they're sent (QUEUE_CONNECTION=sync)")
                } else if let p = LaravelJobs.runner(words, folder: dir, in: st) {
                    let up = running.contains { $0.root == root && $0.part == p.name } || (p.port.map(open.contains) ?? false)
                    out.append("\(title): part \(p.name), \(up ? "running" : "not running (start it with start_project, part \(p.name))")")
                } else {
                    out.append("\(title): none. The project's saved parts don't run `\(command)`; the developer adds it on the Jobs tab in Devtop.")
                }
            }
            guard LaravelJobs.installed(path) else {
                out.append("Failed jobs: can't read them. " + LaravelJobs.notInstalled)
                let tasks = LaravelJobs.declared(path)
                out.append(tasks.isEmpty ? "Nothing scheduled in the code." : "Scheduled in the code:")
                out += tasks.map { "  \($0.cron)  \($0.command)" }
                continue
            }
            let failedText = artisan(path, "queue:failed")
            let failed = LaravelJobs.parseFailed(failedText)
            if failed.isEmpty {
                let problem = failedText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                    .sorted { $0.contains("SQLSTATE") && !$1.contains("SQLSTATE") }
                    .first { $0.contains("SQLSTATE") || $0.lowercased().contains("error") || $0.lowercased().contains("exception") }
                out.append(problem.map { "Failed jobs: couldn't read them: " + String($0.prefix(240)) } ?? "No failed jobs.")
            } else {
                out.append("\(failed.count) failed \(failed.count == 1 ? "job" : "jobs") (retry with retry_failed_jobs):")
                out += failed.prefix(20).map { "  id \($0.id) · \($0.job) · \($0.queue) · failed \($0.at)" }
                if failed.count > 20 { out.append("  and \(failed.count - 20) more") }
            }
            let tasks = LaravelJobs.parseSchedule(artisan(path, "schedule:list"))
            if tasks.isEmpty { out.append("Nothing scheduled.") } else {
                out.append("Scheduled:")
                out += tasks.map { "  \($0.cron)  \($0.command) · next \($0.next)" }
            }
        }
        out += pythonJobs(root, stack: st, running: running, open: open, procs: env.procs())
        // Tasks Devtop itself runs on a timer for this project.
        let own = TaskFile.load().filter { $0.root == root }
        if !own.isEmpty {
            let runs = TaskFile.runs()
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
            out.append("── Devtop's scheduled tasks")
            for t in own {
                var line = "\(t.name): \(t.phrase) · \(t.folder.isEmpty ? "" : t.folder + ": ")\(t.command)\(t.enabled ? "" : " · paused")"
                if let r = runs.filter({ $0.task == t.id }).max(by: { $0.started < $1.started }) {
                    line += " · last ran \(f.string(from: r.started)): " + (r.skipped ? "skipped" : r.ended == nil ? "running" : r.ok ? "ok" : "failed (exit \(r.status.map(String.init) ?? "?"))")
                    if !r.ok, r.ended != nil, let l = r.tail.last { line += " — " + l.prefix(200) }
                }
                out.append(line)
            }
        }
        if out.isEmpty { return "\((root as NSString).lastPathComponent) has no background jobs Devtop knows about: no Laravel queue or scheduler, no Python workers or timed jobs (Celery, RQ, Dramatiq, arq, Huey, APScheduler, schedule), and no scheduled tasks in Devtop." }
        return out.joined(separator: "\n")
    }

    /// The Python apps' workers and timed jobs, for list_jobs.
    static func pythonJobs(_ root: String, stack st: Stack?, running: [StackRunner.Started], open: Set<UInt16>, procs: [Proc] = []) -> [String] {
        var out: [String] = []
        for r in PythonJobs.reports(root, parts: st?.parts ?? []) {
            out.append("── \(name(root, r.folder)) (Python)")
            func up(_ p: StackPart) -> Bool { running.contains { $0.root == root && $0.part == p.name } || (p.port.map(open.contains) ?? false) || PythonJobs.running(p, folder: r.folder, root: root, procs: procs) }
            for runner in r.runners {
                if let p = PythonJobs.part(runner, folder: r.folder, in: st) {
                    out.append("\(runner.title): part \(p.name), \(up(p) ? "running" : "not running (start it with start_project, part \(p.name))")")
                } else {
                    out.append("\(runner.title): no part runs it, so \(runner.why). Add a part with update_project: `\(runner.command)` in \(r.folder.isEmpty ? "the project folder" : r.folder).")
                }
            }
            if let s = r.scheduler {
                var head = "Timed jobs (\(s))"
                if r.inProcess {
                    if let p = PythonJobs.appPart(folder: r.folder, in: st) { head += ": they run inside part \(p.name), which is \(up(p) ? "running" : "not running")" }
                    else { head += ": they run inside the app, while it runs" }
                }
                out.append(head + (r.jobs.isEmpty ? "." : ":"))
                out += r.jobs.map { "  \($0.name) · \($0.when) · \($0.file)" }
            }
            if !r.unset.isEmpty {
                out.append("Settings the job code reads that .env doesn't set, so the code's defaults apply (a switch left off keeps the jobs from running): " + r.unset.joined(separator: ", "))
            }
        }
        return out
    }

    static func retryFailedJobs(_ a: [String: Any], _ env: Env) throws -> String {
        let root = try projectRoot(a, env)
        let apps = laravelFolders(root)
        if apps.isEmpty { throw ToolFailure("\((root as NSString).lastPathComponent) isn't a Laravel app, so it has no failed jobs to retry.") }
        let chosen = try pickFolders(apps, root: root, a, env)
        guard chosen.count == 1 else { throw ToolFailure("\((root as NSString).lastPathComponent) has more than one Laravel app; name one as part: " + chosen.map { $0.isEmpty ? "root" : $0 }.joined(separator: ", ")) }
        let path = chosen[0].isEmpty ? root : root + "/" + chosen[0]
        if let id = a.string("id") {
            guard id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw ToolFailure("That isn't a failed job's id; list_jobs shows them.") }
            return trimmed(artisan(path, "queue:retry " + Shell.quote(id)), or: "Sent job \(id) back to the queue.")
        }
        return trimmed(artisan(path, "queue:retry all"), or: "Sent the failed jobs back to the queue.")
    }
    static func trimmed(_ s: String, or fallback: String) -> String {
        let t = LogText.clean(s).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : String(t.suffix(2000))
    }

    // MARK: - Databases

    static func listDatabases(_ a: [String: Any], _ env: Env) throws -> String {
        let root = try projectRoot(a, env)
        let uses = ProjectDB.read(root)
        if uses.isEmpty {
            let files = DatabaseFile.find(root)
            if !files.isEmpty {
                return files.map { "SQLite: \($0.name)" + ($0.exists ? " (\(ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file)))" : " (not created yet: the app's migrations create it)") }.joined(separator: "\n")
            }
            let want = ProjectDB.expected(root).map { " It expects \($0)." } ?? ""
            return "\((root as NSString).lastPathComponent)'s .env files don't name a database server.\(want)"
        }
        let servers = dbServers(env.procs())
        var cache: [String: [String]?] = [:]
        return uses.map { u -> String in
            let what = u.database.map { "\($0) (\(u.engine))" } ?? u.engine
            var line = "\(what) on :\(u.port.map(String.init) ?? "?")"
            let on = servers.filter { serves($0, u) }
            guard let s = on.first(where: \.running) ?? on.first else { return line + " — no \(u.engine) server set up on that port" }
            line += " — \(s.type) \(s.version) (\(s.source.rawValue)\(s.name != s.type ? ", \(s.name)" : "")), \(s.running ? "running" : "not running")"
            guard s.running, let db = u.database, s.engine != "redis" else { return line }
            if cache[s.id] == nil { cache[s.id] = .some(dbNames(s)) }
            guard let names = cache[s.id] ?? nil else { return line + " · couldn't list its databases" }
            return line + (names.contains(db) ? " · exists" + (DBBrowser.supports(s) ? "; query it with query_database" : "") : " · not created yet")
        }.joined(separator: "\n")
    }

    static func queryDatabase(_ a: [String: Any], _ env: Env) throws -> String {
        guard let sql = a["sql"] as? String, !sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolFailure("Give the SQL to run.") }
        // Refused before anything is looked up; the server is told the session is read only as well.
        if let why = DBBrowser.refusal(sql) { throw ToolFailure(why) }
        let root = try projectRoot(a, env)
        let uses = ProjectDB.read(root).filter { $0.database != nil && $0.engine != "redis" }
        if uses.isEmpty { throw ToolFailure("\((root as NSString).lastPathComponent)'s .env files don't name a PostgreSQL or MySQL database.") }
        let u: ProjectDB
        if let want = a.string("database") {
            guard let m = uses.first(where: { $0.database == want }) else {
                throw ToolFailure("\((root as NSString).lastPathComponent) doesn't use a database called \(want). Its databases: " + uses.compactMap(\.database).joined(separator: ", "))
            }
            u = m
        } else {
            let names = Array(Set(uses.compactMap(\.database))).sorted()
            guard names.count == 1 else { throw ToolFailure("\((root as NSString).lastPathComponent) uses more than one database; name one as database: " + names.joined(separator: ", ")) }
            u = uses[0]
        }
        let db = u.database!
        let on = dbServers(env.procs()).filter { serves($0, u) }
        guard let s = on.first(where: \.running) else {
            if let s = on.first { throw ToolFailure("\(s.type) on :\(s.port) isn't running. The developer starts it in Devtop's Databases screen.") }
            throw ToolFailure("No \(u.engine) server is set up on port \(u.port.map(String.init) ?? "?"), where \(db) is meant to be.")
        }
        guard DBBrowser.supports(s) else { throw ToolFailure("\(s.type) can't be queried here; only PostgreSQL and MySQL can.") }
        let limit = min(max(a.int("limit") ?? 100, 1), DBBrowser.limit)
        let r: DBBrowser.Result
        do { r = try dbQuery(s, db, sql) } catch { throw ToolFailure("\(db): " + error.localizedDescription) }
        if r.columns.isEmpty { return "The query returned nothing." }
        func cell(_ v: String?) -> String {
            guard let v else { return "NULL" }
            let one = v.replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: " ")
            return one.count > 200 ? String(one.prefix(200)) + "…" : one
        }
        let rows = r.rows.prefix(limit)
        var out = [r.columns.joined(separator: " | ")] + rows.map { $0.map(cell).joined(separator: " | ") }
        if r.rows.isEmpty { out.append("(no rows)") }
        if r.rows.count > limit || r.truncated {
            out.append("Showing the first \(rows.count) rows; there are more. Add a WHERE or LIMIT to narrow it.")
        } else if !r.rows.isEmpty {
            out.append("\(r.rows.count) \(r.rows.count == 1 ? "row" : "rows") from \(db) on \(s.type) :\(s.port).")
        }
        return out.joined(separator: "\n")
    }
}
