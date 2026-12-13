import Foundation

/// Everything an upgrade does to the outside world, so the whole flow, failures included, can run against a fake.
/// Methods that return a String return nil when it worked, else what went wrong in the tool's words.
public protocol UpgradeRunner: Sendable {
    /// `brew install` the formula, or `brew upgrade` it when the server already uses it.
    func install(_ formula: String, upgrade: Bool) -> String?
    /// The folder of the version of a formula installed now (its keg), so the old version can be kept to roll back to.
    func keg(_ formula: String) -> String?
    func running(_ s: OwnServer) -> Bool
    func start(_ s: OwnServer) -> String?
    func stop(_ s: OwnServer) -> String?
    /// Sets up the server's data folder with its own version.
    func initialize(_ s: OwnServer) -> String?
    /// Writes its LaunchAgent for this record without starting it.
    func writeAgent(_ s: OwnServer) -> String?
    /// Saves the record in Devtop's list of servers.
    func save(_ s: OwnServer)

    func databases(_ s: OwnServer) throws -> [String]
    func tableCount(_ s: OwnServer, _ db: String) throws -> Int
    func keyCount(_ s: OwnServer) throws -> Int
    /// A full backup of one database; returns the file.
    func backup(_ s: OwnServer, _ db: String) throws -> String
    /// Server-wide settings a database backup leaves out (PostgreSQL's roles); returns the file, or nil if none.
    func backupUsers(_ s: OwnServer) throws -> String?
    func restoreUsers(_ s: OwnServer, from file: String) throws
    /// Makes the database if it isn't there and restores the backup into it.
    func restore(_ s: OwnServer, _ db: String, from file: String) throws

    func exists(_ path: String) -> Bool
    func copyFolder(_ from: String, to: String) throws
    func move(_ from: String, to: String) throws
    func trash(_ path: String) throws
}

/// Moving one of Devtop's own servers to a newer version, on the same port so projects' .env files keep working.
/// SQL servers: every database is backed up with the old programs, then restored into a fresh data folder set up by
/// the new ones and checked. Redis: its data folder (RDB/AOF) is copied. The old data folder is kept under its version's
/// name until it is deleted, so the upgrade can be rolled back. If any step fails, the new server is stopped, its
/// half-made folder goes to the Trash and the old server is brought back as it was.
public enum DBUpgrade {
    public enum Step: String, Sendable, CaseIterable, Identifiable {
        case install, backup, stop, initialize, copy, start, restore, verify, switchOver
        public var id: String { rawValue }
    }

    public struct Plan: Sendable {
        public let server: OwnServer
        public let target: OwnServers.Offer
        public init(server: OwnServer, target: OwnServers.Offer) { self.server = server; self.target = target }
        public var redis: Bool { server.engine == "redis" }
        /// The same formula, newer: Homebrew replaces the program, so the old version's folder is kept to roll back to.
        public var sameFormula: Bool { target.formula == server.formula }
        public var needsInstall: Bool { sameFormula || !target.installed }
        public var command: String { "brew \(sameFormula ? "upgrade" : "install") \(target.formula)" }
        public var steps: [Step] {
            (needsInstall ? [.install] : []) + (redis ? [.stop, .copy, .start, .verify, .switchOver] : [.backup, .stop, .initialize, .start, .restore, .verify, .switchOver])
        }
        public func title(_ step: Step) -> String {
            let type = server.type
            switch step {
            case .install: return sameFormula ? "Upgrade \(target.formula) with Homebrew" : "Install \(target.formula) with Homebrew"
            case .backup: return "Back up every database with \(type) \(server.version)"
            case .stop: return "Stop \(type) \(server.version)"
            case .initialize: return "Set up a new data folder with \(target.version)"
            case .copy: return "Copy the data folder"
            case .start: return "Start \(type) \(target.version) on port \(server.port)"
            case .restore: return "Restore each database"
            case .verify: return redis ? "Compare key counts" : "Compare databases and table counts"
            case .switchOver: return "Switch the server over to \(target.version)"
            }
        }
    }

    /// One database's tables (or Redis's keys) before and after.
    public struct Check: Sendable, Equatable, Identifiable {
        public let name: String, before: Int
        public var after: Int?
        public var id: String { name }
        public var matches: Bool { after == before }
        public init(name: String, before: Int, after: Int? = nil) { self.name = name; self.before = before; self.after = after }
    }

    public struct Report: Sendable {
        public var server: OwnServer          // the record as it is now
        public var failed: Step?
        public var error: String?
        public var rollbackProblems: [String] = []
        public var checks: [Check] = []
        public var ok: Bool { failed == nil }
        public init(server: OwnServer, failed: Step? = nil, error: String? = nil, rollbackProblems: [String] = [], checks: [Check] = []) {
            self.server = server; self.failed = failed; self.error = error; self.rollbackProblems = rollbackProblems; self.checks = checks
        }
    }

    // MARK: Choosing

    /// The versions Homebrew has that are newer than the server's, newest first.
    public static func newer(_ offers: [String: [OwnServers.Offer]], than s: OwnServer) -> [OwnServers.Offer] {
        (offers[s.engine] ?? []).filter { $0.version.compare(s.version, options: .numeric) == .orderedDescending }
    }
    /// Why it can't be upgraded now, if so.
    public static func blocker(_ s: OwnServer) -> String? {
        if !OwnServers.engines.contains(where: { $0.id == s.engine }) { return "Devtop can't upgrade \(s.engine)." }
        if let p = s.previous { return "The data from \(s.type) \(p.version) is still kept. Roll back or delete it first." }
        return nil
    }
    /// A free name in the server's folder for a data folder of this version: "data-18.1", "data-18.1-2"…
    static func folderName(_ s: OwnServer, version: String, runner: UpgradeRunner) -> String {
        let base = "data-" + version.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        var name = base, n = 2
        while runner.exists(OwnServers.dir(s) + "/" + name) { name = base + "-\(n)"; n += 1 }
        return name
    }
    static func message(_ e: Error) -> String { (e as? LocalizedError)?.errorDescription ?? "\(e)" }

    // MARK: Upgrading

    /// Runs every step in order; `progress` hears each step as it begins, with a detail such as the database.
    public static func run(_ plan: Plan, runner: UpgradeRunner, progress: @Sendable (Step, String?) -> Void = { _, _ in }) -> Report {
        let original = plan.server
        var old = original
        let wasRunning = runner.running(old)
        var oldStarted = false, oldStopped = false, newStarted = false, pinned = false
        var new: OwnServer?
        var checks: [Check] = []

        func fail(_ step: Step, _ error: String) -> Report {
            var problems: [String] = []
            if let n = new {
                if newStarted, let e = runner.stop(n) { problems.append(e) }
                let folder = OwnServers.data(n)
                if runner.exists(folder) { do { try runner.trash(folder) } catch { problems.append(message(error)) } }
            }
            // Its LaunchAgent and record as they were (pointing at the old version's folder if Homebrew replaced it).
            if new != nil || pinned, let e = runner.writeAgent(old) { problems.append(e) }
            if pinned { runner.save(old) }
            if wasRunning {
                if oldStopped || newStarted || !runner.running(old) { if let e = runner.start(old) { problems.append(e) } }
            } else if oldStarted && !oldStopped {
                if let e = runner.stop(old) { problems.append(e) }
            }
            return Report(server: old, failed: step, error: error, rollbackProblems: problems, checks: checks)
        }

        if let b = blocker(original) { return Report(server: original, failed: plan.steps.first, error: b) }

        // Homebrew replaces the program in place: keep using the version installed now, by its own folder.
        if plan.sameFormula && old.binaries == nil {
            guard let k = runner.keg(old.formula) else {
                return Report(server: original, failed: plan.steps.first, error: "Couldn't find the installed \(old.formula) to keep for rolling back.")
            }
            old.binaries = k; pinned = true
        }

        if plan.needsInstall {
            progress(.install, plan.command)
            if let e = runner.install(plan.target.formula, upgrade: plan.sameFormula) { return fail(.install, e) }
        }

        var backups: [(db: String, file: String)] = [], users: String?
        var keysBefore: Int?
        if plan.redis {
            if wasRunning { keysBefore = try? runner.keyCount(old) }
        } else {
            progress(.backup, nil)
            if !wasRunning {
                oldStarted = true
                if let e = runner.start(old) { return fail(.backup, "It had to be started to back it up: " + e) }
            }
            do {
                let dbs = try runner.databases(old)
                for db in dbs { checks.append(Check(name: db, before: try runner.tableCount(old, db))) }
                users = try runner.backupUsers(old)
                for (i, db) in dbs.enumerated() {
                    progress(.backup, "\(db) (\(i + 1) of \(dbs.count))")
                    backups.append((db, try runner.backup(old, db)))
                }
            } catch { return fail(.backup, message(error)) }
        }

        progress(.stop, nil)
        if let e = runner.stop(old) { return fail(.stop, e) }
        oldStopped = true

        var n = old
        n.formula = plan.target.formula; n.version = plan.target.version; n.binaries = nil
        n.dataFolder = folderName(old, version: plan.target.version, runner: runner)
        if old.name == "\(old.type) \(OwnServers.major(old.version, engine: old.engine))" { n.name = "\(old.type) \(OwnServers.major(n.version, engine: n.engine))" }
        new = n

        if plan.redis {
            progress(.copy, nil)
            do { try runner.copyFolder(OwnServers.data(old), to: OwnServers.data(n)) } catch { return fail(.copy, message(error)) }
        } else {
            progress(.initialize, nil)
            if let e = runner.initialize(n) { return fail(.initialize, e) }
        }

        progress(.start, nil)
        newStarted = true
        if let e = runner.start(n) { return fail(.start, e) }

        if !plan.redis {
            progress(.restore, nil)
            do {
                if let users { try runner.restoreUsers(n, from: users) }
                for (i, b) in backups.enumerated() {
                    progress(.restore, "\(b.db) (\(i + 1) of \(backups.count))")
                    try runner.restore(n, b.db, from: b.file)
                }
            } catch { return fail(.restore, message(error)) }
        }

        progress(.verify, nil)
        do {
            if plan.redis {
                if let before = keysBefore {
                    let after = try runner.keyCount(n)
                    checks = [Check(name: "Keys", before: before, after: after)]
                    // Keys with an expiry can lapse while the data is copied, so a few fewer is fine.
                    if after < before - before / 100 { return fail(.verify, "Redis has \(after) keys; it had \(before).") }
                }
            } else {
                let now = Set(try runner.databases(n))
                let missing = checks.map(\.name).filter { !now.contains($0) }
                if !missing.isEmpty { return fail(.verify, "Missing after the restore: \(missing.joined(separator: ", ")).") }
                for i in checks.indices { checks[i].after = try runner.tableCount(n, checks[i].name) }
                if let c = checks.first(where: { !$0.matches }) {
                    return fail(.verify, "\(c.name) has \(c.after ?? 0) tables; it had \(c.before).")
                }
            }
        } catch { return fail(.verify, message(error)) }

        progress(.switchOver, nil)
        if let e = runner.writeAgent(n) { return fail(.switchOver, e) }
        // Keep the old data under its version's name; if it can't be renamed it stays where it is.
        var kept = old.dataFolder ?? "data"
        let name = folderName(old, version: old.version, runner: runner)
        if !kept.hasPrefix("data-" + old.version) {
            do { try runner.move(OwnServers.data(old), to: OwnServers.dir(old) + "/" + name); kept = name } catch {}
        }
        n.previous = .init(formula: old.formula, version: old.version, name: old.name, binaries: old.binaries, dataFolder: kept)
        runner.save(n)
        if !wasRunning { _ = runner.stop(n) } // left as it was: stopped
        return Report(server: n, checks: checks)
    }

    // MARK: Afterwards

    /// Back to the version before the upgrade, on its own data folder. The newer data folder moves to the Trash.
    /// Started again only if it was running. If the old version won't start, the newer one is brought back.
    public static func rollBack(_ s: OwnServer, runner: UpgradeRunner) -> (server: OwnServer, error: String?) {
        guard let p = s.previous else { return (s, "There is nothing to roll back to.") }
        var old = s
        old.formula = p.formula; old.version = p.version; old.name = p.name; old.binaries = p.binaries
        old.dataFolder = p.dataFolder; old.previous = nil
        guard runner.exists(OwnServers.data(old)) else { return (s, "The data from \(s.type) \(p.version) is gone: \(OwnServers.data(old))") }
        let wasRunning = runner.running(s)
        if wasRunning, let e = runner.stop(s) { return (s, e) }
        if wasRunning {
            if let e = runner.start(old) {
                _ = runner.stop(old)
                var problem = "\(s.type) \(p.version) didn't start: \(e)"
                if let e2 = runner.start(s) { problem += "\nStarting \(s.version) again also failed: \(e2)" }
                return (s, problem)
            }
        } else if let e = runner.writeAgent(old) {
            _ = runner.writeAgent(s)
            return (s, e)
        }
        runner.save(old)
        var note: String?
        do { try runner.trash(OwnServers.data(s)) } catch { note = "Rolled back, but the newer data folder couldn't be moved to the Trash: " + message(error) }
        return (old, note)
    }

    /// Moves the data kept from before the upgrade to the Trash; rolling back is then no longer possible.
    public static func deleteOldData(_ s: OwnServer, runner: UpgradeRunner) -> (server: OwnServer, error: String?) {
        guard let p = s.previous else { return (s, nil) }
        let path = OwnServers.dir(s) + "/" + p.dataFolder
        guard path != OwnServers.data(s) else { return (s, "That folder is the one the server uses.") }
        if runner.exists(path) {
            do { try runner.trash(path) } catch { return (s, message(error)) }
        }
        var t = s; t.previous = nil
        runner.save(t)
        return (t, nil)
    }
}

// MARK: The real thing

/// Runs the upgrade with Homebrew, launchd and each engine's own tools.
public struct LiveUpgradeRunner: UpgradeRunner {
    public init() {}

    static func db(_ s: OwnServer) -> DBServer {
        var d = DBServer(id: "devtop:" + s.id, name: s.name, type: s.type, version: s.version, port: s.port, running: true, managed: true, binaries: OwnServers.binaries(s))
        d.source = .devtop; d.formula = s.formula
        return d
    }

    public func install(_ formula: String, upgrade: Bool) -> String? {
        // No clean-up, so the old version's folder stays for the server until the upgrade is done and for rolling back.
        guard let r = Brew.run([upgrade ? "upgrade" : "install", formula], timeout: 1800, env: ["HOMEBREW_NO_INSTALL_CLEANUP": "1"]) else { return "Homebrew couldn't be run." }
        return r.status == 0 ? nil : Brew.failure(r.errors, r.output)
    }
    public func keg(_ formula: String) -> String? {
        let path = URL(fileURLWithPath: Brew.prefix + "/opt/" + formula).resolvingSymlinksInPath().path
        return path.contains("/Cellar/") && FileManager.default.fileExists(atPath: path + "/bin") ? path : nil
    }
    public func running(_ s: OwnServer) -> Bool { OwnServers.running()[OwnServers.label(s)] != nil }
    public func start(_ s: OwnServer) -> String? { OwnServers.start(s, wait: 90) }
    public func stop(_ s: OwnServer) -> String? { OwnServers.stop(s, wait: 90) }
    public func initialize(_ s: OwnServer) -> String? { OwnServers.initialize(s) }
    public func writeAgent(_ s: OwnServer) -> String? { OwnServers.writePlist(s) }
    public func save(_ s: OwnServer) { OwnServers.save(OwnServers.load().map { $0.id == s.id ? s : $0 }) }

    public func databases(_ s: OwnServer) throws -> [String] {
        let bin = OwnServers.binaries(s) + "/bin/"
        switch s.engine {
        case "postgresql":
            return try Self.query(bin + "psql", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-d", "postgres", "-w", "-Atq", "-c",
                                                 "SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY 1"]).lines
        case "mysql", "mariadb":
            return try Self.query(bin + "mysql", ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", "root", "-N", "-B", "-e", "SHOW DATABASES"]).lines
                .filter { !["mysql", "sys", "performance_schema", "information_schema"].contains($0) }
        default: throw DBTools.Failure("\(s.type) has no databases to list.")
        }
    }
    public func tableCount(_ s: OwnServer, _ db: String) throws -> Int {
        let bin = OwnServers.binaries(s) + "/bin/"
        let out: String
        switch s.engine {
        case "postgresql":
            out = try Self.query(bin + "psql", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-d", db, "-w", "-Atq", "-c",
                "SELECT count(*) FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')"])
        default:
            out = try Self.query(bin + "mysql", ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", "root", "-N", "-B", "-e",
                "SELECT count(*) FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema = '\(db.replacingOccurrences(of: "'", with: "''"))'"])
        }
        guard let n = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw DBTools.Failure("Couldn't count the tables in \(db).") }
        return n
    }
    public func keyCount(_ s: OwnServer) throws -> Int {
        let out = try Self.query(OwnServers.binaries(s) + "/bin/redis-cli", ["-h", "127.0.0.1", "-p", "\(s.port)", "INFO", "keyspace"])
        return Self.keys(out)
    }
    /// The keys in every database of `INFO keyspace`: "db0:keys=12,expires=0,avg_ttl=0".
    static func keys(_ info: String) -> Int {
        info.split(whereSeparator: \.isNewline).reduce(0) { sum, l in
            guard l.hasPrefix("db"), let r = l.range(of: "keys=") else { return sum }
            return sum + (Int(l[r.upperBound...].prefix { $0.isNumber }) ?? 0)
        }
    }
    public func backup(_ s: OwnServer, _ db: String) throws -> String {
        try DBTools.backup(Self.db(s), db, note: "before-upgrade").path
    }
    public func backupUsers(_ s: OwnServer) throws -> String? {
        guard s.engine == "postgresql" else { return nil } // MySQL and MariaDB here have only root, which every new server has
        let d = DBTools.folder + "/upgrades/\(s.id)-\(Int(Date().timeIntervalSince1970))"
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        let file = d + "/roles.sql"
        let r = DBTools.exec(OwnServers.binaries(s) + "/bin/pg_dumpall", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-w", "--globals-only", "--no-tablespaces", "-f", file], timeout: 120)
        guard r.ok else { throw DBTools.Failure(r.err) }
        return file
    }
    public func restoreUsers(_ s: OwnServer, from file: String) throws {
        // Without stopping at errors: "role postgres already exists" is expected.
        let r = DBTools.exec(OwnServers.binaries(s) + "/bin/psql", DBTools.pg(Self.db(s), "postgres") + ["-q", "-f", file], timeout: 120)
        guard r.ok else { throw DBTools.Failure(r.err) }
    }
    public func restore(_ s: OwnServer, _ db: String, from file: String) throws {
        let d = Self.db(s)
        if try !databases(s).contains(db), let e = DBTools.create(d, db) { throw DBTools.Failure(e) }
        guard let b = DBTools.describe(file, db) else { throw DBTools.Failure("The backup of \(db) is gone: \(file)") }
        try DBTools.restore(d, db, from: b, safetyCopy: false)
    }

    public func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    public func copyFolder(_ from: String, to: String) throws { try FileManager.default.copyItem(atPath: from, toPath: to) }
    public func move(_ from: String, to: String) throws { try FileManager.default.moveItem(atPath: from, toPath: to) }
    public func trash(_ path: String) throws { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }

    /// A tool's standard output, or its error as a thrown message.
    static func query(_ exe: String, _ args: [String], timeout: Double = 30) throws -> String {
        guard FileManager.default.isExecutableFile(atPath: exe) else { throw DBTools.Failure("\((exe as NSString).lastPathComponent) wasn't found next to the server.") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["PGCONNECT_TIMEOUT"] = "5"; env["MYSQL_PWD"] = nil; p.environment = env
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw DBTools.Failure(error.localizedDescription) }
        let t = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: t)
        final class Box: @unchecked Sendable { var data = Data() }
        let e = Box(), g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { e.data = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        g.wait(); p.waitUntilExit(); t.cancel()
        guard p.terminationStatus == 0 else {
            let said = String(decoding: e.data, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            throw DBTools.Failure(said ?? "\((exe as NSString).lastPathComponent) stopped with code \(p.terminationStatus).")
        }
        return String(decoding: d, as: UTF8.self)
    }
}

private extension String {
    var lines: [String] { split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}
