import CryptoKit
import Foundation

/// Everything an upgrade does to the outside world, so the whole flow, failures included, can run against a fake.
/// Methods that return a String return nil when it worked, else what went wrong in the tool's words.
public protocol UpgradeRunner: Sendable {
    /// `brew install` the formula, or `brew upgrade` it when the server already uses it.
    func install(_ formula: String, upgrade: Bool) -> String?
    /// The folder of the version of a formula installed now (its keg), so the old version can be kept to roll back to.
    func keg(_ formula: String) -> String?
    /// Copies a keg into the server's own folder, out of Homebrew's reach (`brew cleanup` deletes old kegs); returns
    /// the copy, to use as the server's `binaries`.
    func keep(_ keg: String, for s: OwnServer) throws -> String
    /// Nil if the server's own program runs (`postgres --version`…), else why not.
    func works(_ s: OwnServer) -> String?
    /// Every server in Devtop's list.
    func servers() -> [OwnServer]
    func running(_ s: OwnServer) -> Bool
    /// What else answers on the server's port (not its own LaunchAgent), or nil if nothing does.
    func portTaken(_ s: OwnServer) -> String?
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
    /// The rows in each table of a database (exact counts), by table.
    func rowCounts(_ s: OwnServer, _ db: String) throws -> [String: Int]
    func keyCount(_ s: OwnServer) throws -> Int
    /// A full backup of one database, with its tables and rows counted in the very data the backup holds (the same
    /// snapshot), so an app writing meanwhile can't make the counts disagree with it.
    func backup(_ s: OwnServer, _ db: String) throws -> DBUpgrade.Backup
    /// Server-wide settings a database backup leaves out (PostgreSQL's roles, MySQL's users and their grants), or nil
    /// if there are none. Grants come apart from the users: some name routines or columns, which only exist once the
    /// databases are restored.
    func backupUsers(_ s: OwnServer) throws -> DBUpgrade.Accounts?
    /// Makes the users (PostgreSQL: the roles), before the databases, which may name them as owners.
    func restoreUsers(_ s: OwnServer, from file: String) throws
    /// Gives the users their grants, once the databases they name are there.
    func restoreGrants(_ s: OwnServer, from file: String) throws
    /// MySQL's accounts that sign in with mysql_native_password, as 'user'@'host' (MySQL 8.4 turns it off).
    func nativePasswordUsers(_ s: OwnServer) throws -> [String]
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
///
/// The record carries an `upgrading` mark from the first step to the last, so an upgrade cut short (Devtop killed,
/// the Mac restarted) is put right by `repair` the next time: back on the old data folder.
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
            case .verify: return redis ? "Compare key counts" : "Compare tables and rows"
            case .switchOver: return "Switch the server over to \(target.version)"
            }
        }
    }

    /// One database's backup, and its tables and rows as the backup holds them.
    public struct Backup: Sendable, Equatable {
        public let file: String, tables: Int, rows: [String: Int]
        public init(file: String, tables: Int, rows: [String: Int]) { self.file = file; self.tables = tables; self.rows = rows }
    }
    /// The files a server's users go to: making them, and (MySQL, MariaDB) their grants.
    public struct Accounts: Sendable, Equatable {
        public let users: String, grants: String?
        public init(users: String, grants: String? = nil) { self.users = users; self.grants = grants }
    }

    /// MySQL 8.4 and later turn off mysql_native_password (9.0 removes it), so accounts using it can't be made there.
    public static func dropsNativePassword(_ plan: Plan) -> Bool {
        plan.server.engine == "mysql" && plan.target.version.compare("8.4", options: .numeric) != .orderedAscending
    }
    /// A MySQL server can show password hashes as hex (`print_identified_with_as_hex`) from 8.0.17; older ones, and
    /// MariaDB, don't have that setting. `version` is what `SELECT VERSION()` says ("8.0.36", "5.7.44-log").
    public static func showsHashesAsHex(_ version: String) -> Bool {
        guard !version.localizedCaseInsensitiveContains("mariadb") else { return false }
        let number = String(version.prefix { $0.isNumber || $0 == "." })
        return !number.isEmpty && number.compare("8.0.17", options: .numeric) != .orderedAscending
    }

    /// One database's tables and rows (or Redis's keys) before and after.
    public struct Check: Sendable, Equatable, Identifiable {
        public let name: String, before: Int
        public var after: Int?
        /// Rows in each table, before and after (empty for Redis).
        public var rowsBefore: [String: Int] = [:]
        public var rowsAfter: [String: Int]?
        public var id: String { name }
        public var rows: Int { rowsBefore.values.reduce(0, +) }
        public var matches: Bool { after == before && (rowsAfter == nil || rowsAfter == rowsBefore) }
        public init(name: String, before: Int, after: Int? = nil, rowsBefore: [String: Int] = [:], rowsAfter: [String: Int]? = nil) {
            self.name = name; self.before = before; self.after = after; self.rowsBefore = rowsBefore; self.rowsAfter = rowsAfter
        }
        /// The tables whose rows differ (the first three), in words.
        public var rowProblem: String? {
            guard let after = rowsAfter else { return nil }
            let differ = Set(rowsBefore.keys).union(after.keys).sorted().filter { rowsBefore[$0] != after[$0] }
            guard !differ.isEmpty else { return nil }
            let said = differ.prefix(3).map { t in "\(t) has \(after[t].map(String.init) ?? "no") rows; it had \(rowsBefore[t].map(String.init) ?? "none")" }
            return "\(name): " + said.joined(separator: "; ") + (differ.count > 3 ? "; and \(differ.count - 3) more tables differ" : "") + "."
        }
    }

    public struct Report: Sendable {
        public var server: OwnServer          // the record as it is now
        public var failed: Step?
        public var error: String?
        public var rollbackProblems: [String] = []
        public var checks: [Check] = []
        /// Other servers of the same formula kept on their version with their own copy of its programs.
        public var keptOthers: [String] = []
        public var ok: Bool { failed == nil }
        public init(server: OwnServer, failed: Step? = nil, error: String? = nil, rollbackProblems: [String] = [], checks: [Check] = [], keptOthers: [String] = []) {
            self.server = server; self.failed = failed; self.error = error; self.rollbackProblems = rollbackProblems; self.checks = checks; self.keptOthers = keptOthers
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
        if s.upgrading != nil { return "An earlier upgrade of \(s.name) didn't finish. Open Services again to put it back on its data first." }
        return nil
    }
    /// Devtop's other servers that run Homebrew's copy of the same formula, so `brew upgrade` would move them too.
    /// The upgrade gives each its own copy of the version it runs now first.
    public static func sharing(_ s: OwnServer, among all: [OwnServer]) -> [OwnServer] {
        all.filter { $0.id != s.id && $0.formula == s.formula && $0.binaries == nil }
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
        if let b = blocker(original) { return Report(server: original, failed: plan.steps.first, error: b) }
        guard OwnServers.beginUpgrade(original.id) else { return Report(server: original, failed: plan.steps.first, error: "\(original.name) is already being upgraded.") }
        defer { OwnServers.endUpgrade(original.id) }

        var old = original
        let wasRunning = runner.running(old)
        var oldStarted = false, oldStopped = false, newStarted = false, pinned = false
        var keptKeg: String?   // the Homebrew folder the old programs were copied from
        var new: OwnServer?
        var checks: [Check] = [], keptOthers: [String] = [], pinnedOthers: [(was: OwnServer, copy: String)] = []
        var mark = OwnServer.Upgrading(formula: old.formula, version: old.version, name: old.name, binaries: old.binaries,
                                       dataFolder: old.dataFolder, wasRunning: wasRunning)
        /// Saves the record, with the mark while the upgrade runs.
        func record(_ s: OwnServer, marked: Bool) { var r = s; r.upgrading = marked ? mark : nil; runner.save(r) }

        func fail(_ step: Step, _ error: String) -> Report {
            var problems: [String] = []
            if let n = new {
                if newStarted, let e = runner.stop(n) { problems.append(e) }
                let folder = OwnServers.data(n)
                if runner.exists(folder) { do { try runner.trash(folder) } catch { problems.append(message(error)) } }
            }
            // Homebrew didn't change the program after all: no need to stay on the copy.
            if let k = keptKeg, runner.keg(original.formula) == k {
                if pinned, let copy = old.binaries { try? runner.trash(copy); old.binaries = original.binaries; pinned = false }
                for o in pinnedOthers { _ = runner.writeAgent(o.was); runner.save(o.was); try? runner.trash(o.copy) }
                keptOthers = []
            }
            // Its LaunchAgent and record as they were (pointing at the kept copy if Homebrew replaced the program).
            if new != nil || pinned, let e = runner.writeAgent(old) { problems.append(e) }
            record(old, marked: false)
            if wasRunning {
                if oldStopped || newStarted || !runner.running(old) { if let e = runner.start(old) { problems.append(e) } }
            } else if oldStarted && !oldStopped {
                if let e = runner.stop(old) { problems.append(e) }
            }
            return Report(server: old, failed: step, error: error, rollbackProblems: problems, checks: checks, keptOthers: keptOthers)
        }

        // Marked before anything changes, so an upgrade cut short can be put right.
        record(old, marked: true)

        // MySQL 8.4 can't make accounts that sign in with mysql_native_password: say which before changing anything,
        // rather than failing halfway through the restore.
        if dropsNativePassword(plan) {
            let first = plan.steps.first ?? .backup
            if !wasRunning {
                if let who = runner.portTaken(old) {
                    return fail(first, "Port \(old.port) is answered by \(who), not by \(old.name), so its users can't be checked. Stop \(who) and try again.")
                }
                oldStarted = true
                if let e = runner.start(old) { return fail(first, "It had to be started to check its users: " + e) }
            }
            do {
                let users = try runner.nativePasswordUsers(old)
                if !users.isEmpty {
                    let who = users.prefix(5).joined(separator: ", ") + (users.count > 5 ? " and \(users.count - 5) more" : "")
                    return fail(first, "\(who) \(users.count == 1 ? "signs" : "sign") in with mysql_native_password, which MySQL \(plan.target.version) turns off, so \(users.count == 1 ? "it" : "they") couldn't be carried over. "
                        + "Switch each to caching_sha2_password first (ALTER USER \(users[0]) IDENTIFIED WITH caching_sha2_password BY '…its password…';) and update the apps' .env if the password changes, then upgrade again. Nothing was changed.")
                }
            } catch { return fail(first, "Couldn't check which users sign in with mysql_native_password: " + message(error)) }
        }

        // Homebrew replaces the program in place (and `brew cleanup` later deletes the old one): keep a copy of the
        // version installed now in the server's own folder, for this server and any other of Devtop's on the formula.
        if plan.sameFormula {
            let others = sharing(old, among: runner.servers())
            if old.binaries == nil || !others.isEmpty {
                guard let k = runner.keg(old.formula) else {
                    return fail(plan.steps.first ?? .install, "Couldn't find the installed \(old.formula) to keep for rolling back.")
                }
                keptKeg = k
                if old.binaries == nil {
                    do { old.binaries = try runner.keep(k, for: old) } catch { return fail(.install, "Couldn't keep a copy of \(old.formula) \(old.version) to roll back to: " + message(error)) }
                    pinned = true
                    mark.binaries = old.binaries
                    record(old, marked: true)
                }
                for o in others {
                    do {
                        var p = o; p.binaries = try runner.keep(k, for: o)
                        if let e = runner.writeAgent(p) { throw DBTools.Failure(e) }
                        runner.save(p); keptOthers.append(o.name); pinnedOthers.append((o, p.binaries!))
                    } catch { return fail(.install, "Couldn't keep \(o.name) on its version before upgrading \(old.formula): " + message(error)) }
                }
            }
        }

        if plan.needsInstall {
            progress(.install, plan.command)
            if let e = runner.install(plan.target.formula, upgrade: plan.sameFormula) { return fail(.install, e) }
        }

        var backups: [(db: String, file: String)] = [], users: Accounts?
        var keysBefore: Int?
        if plan.redis {
            if wasRunning { keysBefore = try? runner.keyCount(old) }
        } else {
            progress(.backup, nil)
            if !wasRunning && !oldStarted {
                // Another server on the port would answer instead, and its databases would be the ones copied.
                if let who = runner.portTaken(old) {
                    return fail(.backup, "Port \(old.port) is answered by \(who), not by \(old.name), so its databases can't be backed up. Stop \(who) and try again.")
                }
                oldStarted = true
                if let e = runner.start(old) { return fail(.backup, "It had to be started to back it up: " + e) }
            }
            do {
                let dbs = try runner.databases(old)
                users = try runner.backupUsers(old)
                for (i, db) in dbs.enumerated() {
                    progress(.backup, "\(db) (\(i + 1) of \(dbs.count))")
                    let b = try runner.backup(old, db)
                    checks.append(Check(name: db, before: b.tables, rowsBefore: b.rows))
                    backups.append((db, b.file))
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
        mark.newDataFolder = n.dataFolder
        record(old, marked: true)

        if plan.redis {
            progress(.copy, nil)
            do { try runner.copyFolder(OwnServers.data(old), to: OwnServers.data(n)) } catch { return fail(.copy, message(error)) }
        } else {
            progress(.initialize, nil)
            if let e = runner.initialize(n) { return fail(.initialize, e) }
        }

        progress(.start, nil)
        if let who = runner.portTaken(n) {
            return fail(.start, "Port \(n.port) is answered by \(who), so \(n.type) \(n.version) couldn't take it. Stop \(who) and try again.")
        }
        newStarted = true
        if let e = runner.start(n) { return fail(.start, e) }

        if !plan.redis {
            progress(.restore, nil)
            do {
                // Users first (databases may name them as owners), grants last (they may name routines and columns).
                if let users { try runner.restoreUsers(n, from: users.users) }
                for (i, b) in backups.enumerated() {
                    progress(.restore, "\(b.db) (\(i + 1) of \(backups.count))")
                    try runner.restore(n, b.db, from: b.file)
                }
                if let g = users?.grants { progress(.restore, "grants"); try runner.restoreGrants(n, from: g) }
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
                for i in checks.indices {
                    checks[i].after = try runner.tableCount(n, checks[i].name)
                    checks[i].rowsAfter = try runner.rowCounts(n, checks[i].name)
                }
                if let c = checks.first(where: { $0.after != $0.before }) {
                    return fail(.verify, "\(c.name) has \(c.after ?? 0) tables; it had \(c.before).")
                }
                if let p = checks.lazy.compactMap(\.rowProblem).first {
                    // The counts before were taken in the backup's own snapshot, so writes during the backup can't
                    // cause this; the restore lost rows, or an app wrote to the new server once it started.
                    return fail(.verify, p + " The rows before were counted in the backup itself, so the restore didn't bring them all back, or an app wrote to the new server once it started. Stop the apps using this server and try again.")
                }
            }
        } catch { return fail(.verify, message(error)) }

        progress(.switchOver, nil)
        if let e = runner.writeAgent(n) { return fail(.switchOver, e) }
        // Keep the old data under its version's name. The record is saved first (still marked), so a stop between
        // the two can be put right; if the folder can't be renamed it stays where it is.
        let kept = old.dataFolder ?? "data"
        let rename = !kept.hasPrefix("data-" + old.version)
        let name = rename ? folderName(old, version: old.version, runner: runner) : kept
        n.previous = .init(formula: old.formula, version: old.version, name: old.name, binaries: old.binaries, dataFolder: name)
        record(n, marked: true)
        if rename {
            do { try runner.move(OwnServers.data(old), to: OwnServers.dir(old) + "/" + name) } catch { n.previous?.dataFolder = kept }
        }
        record(n, marked: false)
        if !wasRunning { _ = runner.stop(n) } // left as it was: stopped
        return Report(server: n, checks: checks, keptOthers: keptOthers)
    }

    // MARK: An upgrade cut short

    /// Puts right a server whose upgrade didn't finish (Devtop was killed or the Mac restarted in the middle): before
    /// the switch it goes back on its old data folder and version (the half-made new folder goes to the Trash);
    /// after the switch only the kept folder's name is checked. Nothing is done while an upgrade of it runs.
    /// Returns the record as it is now and what was done, if anything.
    public static func repair(_ s: OwnServer, runner: UpgradeRunner) -> (server: OwnServer, note: String?) {
        guard let u = s.upgrading, !OwnServers.isUpgrading(s.id) else { return (s, nil) }
        var t = s
        t.upgrading = nil
        if t.version == u.version && t.formula == u.formula {
            // Not switched over: the record is still the old version. The LaunchAgent may run the new one.
            t.binaries = u.binaries; t.dataFolder = u.dataFolder; t.name = u.name
            if runner.running(t) { _ = runner.stop(t) }
            var problems: [String] = []
            if let e = runner.writeAgent(t) { problems.append(e) }
            if let nf = u.newDataFolder, nf != (u.dataFolder ?? "data") {
                let folder = OwnServers.dir(t) + "/" + nf
                if runner.exists(folder) { try? runner.trash(folder) }
            }
            runner.save(t)
            if u.wasRunning, let e = runner.start(t) { problems.append(e) }
            return (t, "The upgrade of \(s.name) didn't finish, so it's back on \(u.version) and its data as before." + (problems.isEmpty ? "" : " " + problems.joined(separator: " ")))
        }
        // Switched over: the old data folder may not have been renamed yet.
        if var p = t.previous, !runner.exists(OwnServers.dir(t) + "/" + p.dataFolder) {
            let before = u.dataFolder ?? "data"
            if runner.exists(OwnServers.dir(t) + "/" + before) { p.dataFolder = before; t.previous = p }
        }
        runner.save(t)
        return (t, nil)
    }

    // MARK: Afterwards

    /// Back to the version before the upgrade, on its own data folder. The newer data folder moves to the Trash.
    /// Started again only if it was running. If the old version won't start, the newer one is brought back.
    /// Refused if the old version's programs no longer run (removed by Homebrew, or a library they need is gone).
    public static func rollBack(_ s: OwnServer, runner: UpgradeRunner) -> (server: OwnServer, error: String?) {
        guard let p = s.previous else { return (s, "There is nothing to roll back to.") }
        var old = s
        old.formula = p.formula; old.version = p.version; old.name = p.name; old.binaries = p.binaries
        old.dataFolder = p.dataFolder; old.previous = nil
        guard runner.exists(OwnServers.data(old)) else { return (s, "The data from \(s.type) \(p.version) is gone: \(OwnServers.data(old))") }
        if let e = runner.works(old) {
            return (s, "\(s.type) \(p.version)'s programs don't run any more (\(e)), so it can't be rolled back. \(s.type) \(s.version) and its data are untouched."
                + (p.binaries == nil ? " Installing \(p.formula) again with Homebrew would bring them back." : ""))
        }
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

    /// Moves the data kept from before the upgrade to the Trash, with the copy of its programs Devtop kept;
    /// rolling back is then no longer possible.
    public static func deleteOldData(_ s: OwnServer, runner: UpgradeRunner) -> (server: OwnServer, error: String?) {
        guard let p = s.previous else { return (s, nil) }
        let path = OwnServers.dir(s) + "/" + p.dataFolder
        guard path != OwnServers.data(s) else { return (s, "That folder is the one the server uses.") }
        if runner.exists(path) {
            do { try runner.trash(path) } catch { return (s, message(error)) }
        }
        if let b = p.binaries, b.hasPrefix(OwnServers.dir(s) + "/"), b != s.binaries, runner.exists(b) { try? runner.trash(b) }
        var t = s; t.previous = nil
        runner.save(t)
        return (t, nil)
    }
}

// MARK: The real thing

/// Runs the upgrade with Homebrew, launchd and each engine's own tools.
public struct LiveUpgradeRunner: UpgradeRunner {
    /// Where this upgrade's backups go when a database's name doesn't suit Devtop's Backups folder, and its users.
    let folder: String
    public init() {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime]).replacingOccurrences(of: ":", with: "-")
        folder = DBTools.folder + "/upgrades/" + stamp + "-" + UUID().uuidString.prefix(4)
    }

    static func db(_ s: OwnServer) -> DBServer {
        var d = DBServer(id: "devtop:" + s.id, name: s.name, type: s.type, version: s.version, port: s.port, running: true, managed: true, binaries: OwnServers.binaries(s))
        d.source = .devtop; d.formula = s.formula
        return d
    }

    public func install(_ formula: String, upgrade: Bool) -> String? {
        // No clean-up, so the old version's folder stays for the server until the upgrade is done.
        guard let r = Brew.run([upgrade ? "upgrade" : "install", formula], timeout: 1800, env: ["HOMEBREW_NO_INSTALL_CLEANUP": "1"]) else { return "Homebrew couldn't be run." }
        return r.status == 0 ? nil : Brew.failure(r.errors, r.output)
    }
    public func keg(_ formula: String) -> String? {
        let path = URL(fileURLWithPath: Brew.prefix + "/opt/" + formula).resolvingSymlinksInPath().path
        return path.contains("/Cellar/") && FileManager.default.fileExists(atPath: path + "/bin") ? path : nil
    }
    /// The whole Cellar/<formula>/<version> folder, copied as it is (links included) to engine-<version> in the
    /// server's folder. Its programs still load the libraries they need (OpenSSL, ICU…) through Homebrew's opt links;
    /// `works` checks they still run before a roll back relies on them.
    public func keep(_ keg: String, for s: OwnServer) throws -> String {
        let fm = FileManager.default
        let dest = OwnServers.dir(s) + "/engine-" + (keg as NSString).lastPathComponent
        if fm.fileExists(atPath: dest + "/bin") { return dest } // kept before
        try fm.createDirectory(atPath: OwnServers.dir(s), withIntermediateDirectories: true)
        let partial = dest + ".partial"
        try? fm.removeItem(atPath: partial)
        do { try fm.copyItem(atPath: keg, toPath: partial); try fm.moveItem(atPath: partial, toPath: dest) }
        catch { try? fm.removeItem(atPath: partial); throw error }
        return dest
    }
    public func works(_ s: OwnServer) -> String? {
        let bin = OwnServers.binaries(s) + "/bin/"
        let exe: String
        switch s.engine {
        case "postgresql": exe = "postgres"
        case "mariadb": exe = FileManager.default.isExecutableFile(atPath: bin + "mariadbd") ? "mariadbd" : "mysqld"
        case "mysql": exe = "mysqld"
        case "redis": exe = "redis-server"
        default: return "Devtop can't run \(s.engine)."
        }
        guard FileManager.default.isExecutableFile(atPath: bin + exe) else { return "\(bin + exe) is missing" }
        let r = OwnServers.run(bin + exe, ["--version"], timeout: 20)
        guard r.0 == 0 else {
            let said = r.1.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            return said ?? "\(exe) --version stopped with code \(r.0)"
        }
        return nil
    }
    public func servers() -> [OwnServer] { OwnServers.load() }
    public func running(_ s: OwnServer) -> Bool { OwnServers.running()[OwnServers.label(s)] != nil }
    public func portTaken(_ s: OwnServer) -> String? { OwnServers.otherOnPort(s) }
    public func start(_ s: OwnServer) -> String? { OwnServers.start(s, wait: 90, upgrade: true) }
    public func stop(_ s: OwnServer) -> String? { OwnServers.stop(s, wait: 90) }
    public func initialize(_ s: OwnServer) -> String? { OwnServers.initialize(s, fresh: true) }
    public func writeAgent(_ s: OwnServer) -> String? { OwnServers.writePlist(s) }
    public func save(_ s: OwnServer) { OwnServers.save(OwnServers.load().map { $0.id == s.id ? s : $0 }) }

    // MARK: Connecting, whatever the database's name

    /// psql/pg_dump arguments for a database by any name: as a connection string, so a name with "=" or a space
    /// isn't read as options.
    static func pg(_ s: OwnServer, _ db: String) -> [String] {
        ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-w", "-d", "dbname='" + db.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"]
    }
    static func my(_ s: OwnServer) -> [String] { ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", "root"] }
    /// A MySQL string literal.
    static func myString(_ v: String) -> String { "'" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'" }
    /// A MySQL identifier, `quoted` with backticks doubled.
    static func myName(_ v: String) -> String { "`" + v.replacingOccurrences(of: "`", with: "``") + "`" }
    /// A PostgreSQL identifier, "quoted" with quotes doubled.
    static func pgName(_ v: String) -> String { "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    public func databases(_ s: OwnServer) throws -> [String] {
        let bin = OwnServers.binaries(s) + "/bin/"
        switch s.engine {
        case "postgresql":
            // A database closed to connections can't be backed up, and would be left behind without a word.
            let closed = try Self.query(bin + "psql", Self.pg(s, "postgres") + ["-Atq", "-c",
                "SELECT datname FROM pg_database WHERE NOT datallowconn AND datname <> 'template0' ORDER BY 1"]).lines
            if let e = Self.closedToConnections(closed) { throw DBTools.Failure(e) }
            // Templates people made are databases too; template0 and template1 come with every server.
            return try Self.query(bin + "psql", Self.pg(s, "postgres") + ["-Atq", "-c",
                "SELECT datname FROM pg_database WHERE datallowconn AND datname NOT IN ('template0', 'template1') ORDER BY 1"]).lines
        case "mysql", "mariadb":
            return try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-e", "SHOW DATABASES"]).lines
                .filter { !["mysql", "sys", "performance_schema", "information_schema"].contains($0) }
        default: throw DBTools.Failure("\(s.type) has no databases to list.")
        }
    }
    /// Why PostgreSQL databases that don't allow connections stop the upgrade, or nil if there are none.
    static func closedToConnections(_ names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        return "\(list) \(names.count == 1 ? "doesn't" : "don't") allow connections, so \(names.count == 1 ? "it" : "they") couldn't be backed up and would be left behind. "
            + "Allow them first (ALTER DATABASE \(pgName(first)) ALLOW_CONNECTIONS true;), upgrade, then turn them off again. Nothing was changed."
    }
    public func tableCount(_ s: OwnServer, _ db: String) throws -> Int { try tableCount(s, db, snapshot: nil) }
    /// PostgreSQL: `snapshot` is an exported snapshot to count in (see `backup`).
    func tableCount(_ s: OwnServer, _ db: String, snapshot: String?) throws -> Int {
        let bin = OwnServers.binaries(s) + "/bin/"
        let out: String
        switch s.engine {
        case "postgresql":
            out = try Self.query(bin + "psql", Self.pg(s, db) + ["-Atq"] + Self.inSnapshot(snapshot) + ["-c",
                "SELECT count(*) FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')"])
        default:
            out = try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-e",
                "SELECT count(*) FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema = \(Self.myString(db))"])
        }
        guard let n = out.lines.last.flatMap({ Int($0) }) else { throw DBTools.Failure("Couldn't count the tables in \(db).") }
        return n
    }
    /// psql arguments that run what follows inside an exported snapshot: a read-only transaction that sees exactly
    /// what the snapshot's own transaction sees.
    static func inSnapshot(_ id: String?) -> [String] {
        guard let id else { return [] }
        return ["-c", "BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY", "-c", "SET TRANSACTION SNAPSHOT '\(id)'"]
    }
    public func rowCounts(_ s: OwnServer, _ db: String) throws -> [String: Int] { try rowCounts(s, db, snapshot: nil) }
    func rowCounts(_ s: OwnServer, _ db: String, snapshot: String?) throws -> [String: Int] {
        let bin = OwnServers.binaries(s) + "/bin/"
        var out: [String: Int] = [:]
        switch s.engine {
        case "postgresql":
            // Every table counted in one query; fields and rows split by control characters no name holds.
            let sql = """
            SELECT format('%I.%I', table_schema, table_name), (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', table_schema, table_name), false, true, '')))[1]::text \
            FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')
            """
            let text = try Self.query(bin + "psql", Self.pg(s, db) + ["-Atq", "-F", "\u{1F}", "-R", "\u{1E}"] + Self.inSnapshot(snapshot) + ["-c", sql], timeout: 600)
            for row in text.split(separator: "\u{1E}") {
                let f = row.split(separator: "\u{1F}", omittingEmptySubsequences: false)
                if f.count == 2, let n = Int(f[1].trimmingCharacters(in: .whitespacesAndNewlines)) { out[String(f[0]).trimmingCharacters(in: .newlines)] = n }
            }
        default:
            let tables = try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-e",
                "SELECT table_name FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema = \(Self.myString(db))"]).lines
            for chunk in stride(from: 0, to: tables.count, by: 100).map({ Array(tables[$0..<min($0 + 100, tables.count)]) }) {
                let sql = chunk.map { "SELECT \(Self.myString($0)), COUNT(*) FROM \(Self.myName(db)).\(Self.myName($0))" }.joined(separator: " UNION ALL ")
                for l in try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-e", sql], timeout: 600).lines {
                    let f = l.split(separator: "\t", omittingEmptySubsequences: false)
                    if f.count == 2, let n = Int(f[1]) { out[String(f[0])] = n }
                }
            }
        }
        return out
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

    /// Where a database's backup goes: Devtop's Backups folder (where its snapshots are listed) when the name suits a
    /// file name, else this upgrade's own folder under a safe name.
    func backupFile(_ s: OwnServer, _ db: String) throws -> String {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
            .replacingOccurrences(of: ":", with: "-")
        let ext = s.engine == "postgresql" ? "dump" : "sql"
        let d: String, name: String
        if DBTools.validName(db) { d = DBTools.dir(Self.db(s), db); name = "\(db)-\(stamp)-before-upgrade.\(ext)" }
        else {
            let hash = SHA256.hash(data: Data(db.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            d = folder; name = String(db.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }.prefix(40)) + "-" + hash + "." + ext
        }
        try fm.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d + "/" + name
    }
    /// pg_dump with --create (the database's owner, encoding and template flag come along) or mysqldump with
    /// --databases (its character set), routines, triggers and events. The tables and rows are counted in the same
    /// data the backup holds, so an app writing meanwhile can't make the check after the restore fail:
    /// - PostgreSQL: a read-only transaction exports its snapshot; the counts import it and pg_dump uses it
    ///   (`--snapshot`). Apps keep working throughout.
    /// - MySQL, MariaDB: mysqldump's own snapshot can't be shared, so writes are paused (FLUSH TABLES WITH READ LOCK,
    ///   held by a session of Devtop's) while the database is counted and backed up. Apps can read meanwhile; a write
    ///   waits until the backup is done. The lock goes with the session, so it can't outlive Devtop.
    public func backup(_ s: OwnServer, _ db: String) throws -> DBUpgrade.Backup {
        let file = try backupFile(s, db), bin = OwnServers.binaries(s) + "/bin/"
        let r: (ok: Bool, err: String)
        let tables: Int, rows: [String: Int]
        switch s.engine {
        case "postgresql":
            let held = try Held(bin + "psql", Self.pg(s, db) + ["-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1"])
            defer { held.finish("COMMIT;\n") }
            let snapFile = NSTemporaryDirectory() + "devtop-snapshot-" + UUID().uuidString
            defer { try? FileManager.default.removeItem(atPath: snapFile) }
            held.send("BEGIN ISOLATION LEVEL REPEATABLE READ, READ ONLY;\nSELECT pg_export_snapshot() \\g '\(snapFile)'\n")
            var snapshot = ""
            try held.wait(timeout: 60, "\(db): couldn't take a snapshot to back up") {
                snapshot = ((try? String(contentsOfFile: snapFile, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return !snapshot.isEmpty
            }
            guard snapshot.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { throw DBTools.Failure("\(db): PostgreSQL gave an unexpected snapshot name.") }
            tables = try tableCount(s, db, snapshot: snapshot)
            rows = try rowCounts(s, db, snapshot: snapshot)
            r = DBTools.exec(bin + "pg_dump", Self.pg(s, db) + ["-Fc", "--create", "--snapshot=" + snapshot, "-f", file], timeout: 1800)
        case "mysql", "mariadb":
            let held = try Held(bin + "mysql", Self.my(s) + ["-N", "-B", "-n"])
            defer { held.finish("UNLOCK TABLES;\n") }
            held.send("SET SESSION lock_wait_timeout = 60;\nFLUSH TABLES WITH READ LOCK;\nSELECT 'devtop-writes-paused';\n")
            try held.wait(timeout: 90, "\(db): couldn't pause writes to back it up (an app may hold a long transaction; stop the apps using this server and try again)") {
                held.output.contains("devtop-writes-paused")
            }
            tables = try tableCount(s, db)
            rows = try rowCounts(s, db)
            let tool = FileManager.default.isExecutableFile(atPath: bin + "mysqldump") ? "mysqldump" : "mariadb-dump"
            r = DBTools.exec(bin + tool, Self.my(s) + ["--single-transaction", "--routines", "--triggers", "--events", "--result-file=" + file, "--databases", db], timeout: 1800)
        default: throw DBTools.Failure("Backups aren't available for \(s.type).")
        }
        guard r.ok else { try? FileManager.default.removeItem(atPath: file); throw DBTools.Failure("\(db): " + r.err) }
        return DBUpgrade.Backup(file: file, tables: tables, rows: rows)
    }

    /// A client session kept open while other tools work (holding a snapshot or a lock), fed statements on its
    /// standard input. Whatever it holds ends with it.
    final class Held: @unchecked Sendable {
        let p = Process()
        let input = Pipe(), out = Pipe(), err = Pipe()
        let lock = NSLock()
        var outData = Data(), errData = Data()
        init(_ exe: String, _ args: [String]) throws {
            guard FileManager.default.isExecutableFile(atPath: exe) else { throw DBTools.Failure("\((exe as NSString).lastPathComponent) wasn't found next to the server.") }
            p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
            var env = ProcessInfo.processInfo.environment; env["PGCONNECT_TIMEOUT"] = "5"; env["MYSQL_PWD"] = nil; p.environment = env
            p.standardInput = input; p.standardOutput = out; p.standardError = err
            // A write after the client has gone fails with EPIPE instead of a signal that would end Devtop.
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            // Empty data means the client closed it: no more calls, rather than one after another.
            out.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil } else { self?.lock.withLock { self?.outData.append(d) } }
            }
            err.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil } else { self?.lock.withLock { self?.errData.append(d) } }
            }
            do { try p.run() } catch { stopReading(); throw DBTools.Failure(error.localizedDescription) }
        }
        var output: String { lock.withLock { String(decoding: outData, as: UTF8.self) } }
        var errors: String { lock.withLock { String(decoding: errData, as: UTF8.self) } }
        func send(_ text: String) {
            let fd = input.fileHandleForWriting.fileDescriptor
            Data(text.utf8).withUnsafeBytes { b in
                var off = 0
                while off < b.count {
                    let n = Darwin.write(fd, b.baseAddress! + off, b.count - off)
                    if n < 0 { if errno == EINTR { continue }; return }
                    off += n
                }
            }
        }
        /// Waits until `done`; throws `failure` with the client's own words if it stops first or time runs out.
        func wait(timeout: Double, _ failure: String, until done: () -> Bool) throws {
            let end = Date().addingTimeInterval(timeout)
            while !done() {
                if !p.isRunning || Date() > end {
                    let said = errors.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
                    throw DBTools.Failure(failure + (said.map { ": " + $0 } ?? (p.isRunning ? ": it took too long." : ".")))
                }
                usleep(50_000)
            }
        }
        /// Sends the last statement, ends its input and waits for it to quit (ended after 30 seconds).
        func finish(_ last: String) {
            if p.isRunning { send(last) }
            try? input.fileHandleForWriting.close()
            let end = Date().addingTimeInterval(30)
            while p.isRunning && Date() < end { usleep(50_000) }
            if p.isRunning { p.terminate(); p.waitUntilExit() }
            stopReading()
        }
        private func stopReading() { out.fileHandleForReading.readabilityHandler = nil; err.fileHandleForReading.readabilityHandler = nil }
    }
    /// PostgreSQL's roles (pg_dumpall --globals-only); MySQL's and MariaDB's users (SHOW CREATE USER) and, in a file
    /// of their own, their grants (SHOW GRANTS), for each one but root and the server's own accounts.
    public func backupUsers(_ s: OwnServer) throws -> DBUpgrade.Accounts? {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let bin = OwnServers.binaries(s) + "/bin/"
        if s.engine == "postgresql" {
            let file = folder + "/roles.sql"
            let r = DBTools.exec(bin + "pg_dumpall", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-w", "--globals-only", "--no-tablespaces", "-f", file], timeout: 120)
            guard r.ok else { throw DBTools.Failure(r.err) }
            return DBUpgrade.Accounts(users: file)
        }
        guard s.engine == "mysql" || s.engine == "mariadb" else { return nil }
        let system = Self.systemAccounts
        let accounts = try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-r", "-e", "SELECT user, host FROM mysql.user"]).lines.compactMap { l -> (String, String)? in
            let f = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count == 2 && !system.contains(f[0]) ? (f[0], f[1]) : nil
        }
        guard !accounts.isEmpty else { return nil }
        // MySQL 8.0.17 and later can show a password hash as hex, so it survives being written to a file; older ones
        // don't have the setting (their mysql_native_password hashes are text), nor does MariaDB (text already).
        let version = (try? Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-e", "SELECT VERSION()"]))?.lines.first ?? s.version
        let hex = s.engine == "mysql" && DBUpgrade.showsHashesAsHex(version) ? "SET SESSION print_identified_with_as_hex = ON; " : ""
        var creates: [String] = [], grants: [String] = [], defaultRoles: [String] = []
        for (u, h) in accounts {
            let who = Self.myString(u) + "@" + Self.myString(h)
            let out = try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-r", "-e", hex + "SHOW CREATE USER \(who); SHOW GRANTS FOR \(who)"]).lines
            guard let first = out.first else { continue }
            // A default role may be made later in the file, and must be granted first: set once the grants are in.
            let (create, roles) = Self.withoutDefaultRole(first)
            creates.append(create.replacingOccurrences(of: "CREATE USER ", with: "CREATE USER IF NOT EXISTS ", options: .anchored) + ";")
            grants += out.dropFirst().map { $0 + ";" }
            if let roles { defaultRoles.append("ALTER USER \(who) DEFAULT ROLE \(roles);") }
        }
        grants += defaultRoles
        let file = folder + "/users.sql", grantFile = folder + "/grants.sql"
        try (creates + ["FLUSH PRIVILEGES;"]).joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        chmod(file, 0o600)
        guard !grants.isEmpty else { return DBUpgrade.Accounts(users: file) }
        try (grants + ["FLUSH PRIVILEGES;"]).joined(separator: "\n").write(toFile: grantFile, atomically: true, encoding: .utf8)
        chmod(grantFile, 0o600)
        return DBUpgrade.Accounts(users: file, grants: grantFile)
    }
    /// SHOW CREATE USER's statement without its DEFAULT ROLE clause, and the roles it named (`r`@`%`,`s`@`%`).
    static func withoutDefaultRole(_ create: String) -> (create: String, roles: String?) {
        let id = "`(?:[^`]|``)*`@`(?:[^`]|``)*`"
        guard let r = create.range(of: " DEFAULT ROLE (\(id)(?:, ?\(id))*)", options: .regularExpression) else { return (create, nil) }
        let roles = String(create[r].dropFirst(" DEFAULT ROLE ".count))
        return (create.replacingCharacters(in: r, with: ""), roles)
    }
    /// Accounts every MySQL or MariaDB server makes itself.
    static let systemAccounts: Set<String> = ["root", "mysql.sys", "mysql.session", "mysql.infoschema", "mariadb.sys", "PUBLIC", ""]
    public func nativePasswordUsers(_ s: OwnServer) throws -> [String] {
        guard s.engine == "mysql" else { return [] }
        let bin = OwnServers.binaries(s) + "/bin/"
        return try Self.query(bin + "mysql", Self.my(s) + ["-N", "-B", "-r", "-e", "SELECT user, host FROM mysql.user WHERE plugin = 'mysql_native_password'"]).lines.compactMap { l in
            let f = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count == 2 && !Self.systemAccounts.contains(f[0]) ? Self.myString(f[0]) + "@" + Self.myString(f[1]) : nil
        }
    }
    public func restoreUsers(_ s: OwnServer, from file: String) throws {
        let bin = OwnServers.binaries(s) + "/bin/"
        if s.engine == "postgresql" {
            // Without stopping at errors: "role postgres already exists" is expected.
            let r = DBTools.exec(bin + "psql", Self.pg(s, "postgres") + ["-q", "-f", file], timeout: 120)
            guard r.ok else { throw DBTools.Failure(r.err) }
            return
        }
        let r = DBTools.exec(bin + "mysql", Self.my(s), stdin: file, timeout: 120)
        guard r.ok else { throw DBTools.Failure("Users: " + r.err) }
    }
    public func restoreGrants(_ s: OwnServer, from file: String) throws {
        guard s.engine == "mysql" || s.engine == "mariadb" else { return }
        var path = file
        if s.engine == "mysql", let text = try? String(contentsOfFile: file, encoding: .utf8) {
            let fixed = Self.grants(text, forMySQL: s.version)
            if fixed != text {
                path = file + "-for-" + s.version
                try fixed.write(toFile: path, atomically: true, encoding: .utf8)
                chmod(path, 0o600)
            }
        }
        let r = DBTools.exec(OwnServers.binaries(s) + "/bin/mysql", Self.my(s), stdin: path, timeout: 120)
        guard r.ok else { throw DBTools.Failure("Grants: " + r.err) }
    }
    /// Grants as a newer MySQL takes them. 8.2 split SET_USER_ID into SET_ANY_DEFINER and ALLOW_NONEXISTENT_DEFINER
    /// and 8.4 removed it, so a grant naming it (every account given ALL PRIVILEGES on 8.0) is a syntax error there;
    /// MySQL's own upgrade swaps it the same way.
    static func grants(_ text: String, forMySQL version: String) -> String {
        guard version.compare("8.2", options: .numeric) != .orderedAscending else { return text }
        return text.replacingOccurrences(of: #"(?<=[ ,])SET_USER_ID(?=[ ,])"#, with: "SET_ANY_DEFINER,ALLOW_NONEXISTENT_DEFINER", options: .regularExpression)
    }
    /// With owners as they were (the roles are restored first). PostgreSQL: the backup creates its database (with its
    /// owner, encoding and template flag), except `postgres`, which every new server has.
    public func restore(_ s: OwnServer, _ db: String, from file: String) throws {
        guard FileManager.default.fileExists(atPath: file) else { throw DBTools.Failure("The backup of \(db) is gone: \(file)") }
        let bin = OwnServers.binaries(s) + "/bin/"
        let r: (ok: Bool, err: String)
        switch s.engine {
        case "postgresql":
            if db == "postgres" {
                r = DBTools.exec(bin + "pg_restore", Self.pg(s, db) + ["--clean", "--if-exists", "--exit-on-error", "--single-transaction", file], timeout: 1800)
            } else {
                r = DBTools.exec(bin + "pg_restore", Self.pg(s, "postgres") + ["--create", "--exit-on-error", file], timeout: 1800)
            }
        case "mysql", "mariadb": r = DBTools.exec(bin + "mysql", Self.my(s), stdin: file, timeout: 1800)
        default: throw DBTools.Failure("Restoring isn't available for \(s.type).")
        }
        guard r.ok else { throw DBTools.Failure("\(db): " + r.err) }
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
        let t = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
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
