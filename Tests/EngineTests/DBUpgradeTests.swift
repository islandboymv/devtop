import XCTest
@testable import Engine

/// A Mac with no real servers: one LaunchAgent slot per server (as launchd has, by label), data folders holding
/// databases with a table count each, backups as files that remember what they held. Any operation can be told to fail.
final class FakeUpgradeRunner: UpgradeRunner, @unchecked Sendable {
    var running: OwnServer?             // what the server's LaunchAgent runs now
    var agent: OwnServer?               // what its LaunchAgent was last written for
    var saved: OwnServer?               // the record last saved
    var folders: [String: [String: Int]] = [:]  // data folder → database → tables
    var keys: [String: Int] = [:]       // Redis data folder → keys
    var backups: [String: Int] = [:]    // backup file → tables
    var trashed: [String] = []
    var log: [String] = []
    var failing: [String: String] = [:] // "start 18.1", "install", "restore shop"… → the tool's error
    var dropTables = false              // a restore that loses a table
    var loseRows = false                // a restore that loses a row of shop's orders
    var installed: [(String, Bool)] = []
    var kegs: [String: String] = [:]    // formula → the version Homebrew has installed now
    var kept: [String] = []             // copies of a keg made into a server's folder
    var others: [OwnServer] = []        // Devtop's other servers
    var savedByID: [String: OwnServer] = [:]
    var otherOnPort: String?            // another server answering on the port
    var broken: Set<String> = []        // binaries folders whose programs no longer run
    var accounts: DBUpgrade.Accounts?   // MySQL: the users and grants backupUsers finds (PostgreSQL: roles.sql)
    var nativeUsers: [String] = []      // MySQL accounts on mysql_native_password
    var writesDuringBackup = false      // an app adds a row to shop's orders right after its backup

    func failure(_ key: String) -> String? { log.append(key); return failing[key] }
    func check(_ key: String) throws { if let e = failure(key) { throw DBTools.Failure(e) } }
    func up(_ s: OwnServer) throws {
        guard running?.dataFolder == s.dataFolder, running?.version == s.version else { throw DBTools.Failure("could not connect to server") }
    }

    func install(_ formula: String, upgrade: Bool) -> String? {
        installed.append((formula, upgrade))
        if let e = failure("install") { return e }
        if upgrade { kegs[formula] = "/brew/Cellar/\(formula)/new" }
        return nil
    }
    func keg(_ formula: String) -> String? { failing["keg"] == nil ? kegs[formula] ?? "/brew/Cellar/\(formula)/7.4.2" : nil }
    func keep(_ keg: String, for s: OwnServer) throws -> String {
        try check("keep \(s.id)")
        let copy = OwnServers.dir(s) + "/engine-" + (keg as NSString).lastPathComponent
        kept.append(copy); return copy
    }
    func works(_ s: OwnServer) -> String? { broken.contains(OwnServers.binaries(s)) ? "dyld: Library not loaded" : nil }
    func servers() -> [OwnServer] { others }
    func portTaken(_ s: OwnServer) -> String? { running == nil ? otherOnPort : nil }
    func running(_ s: OwnServer) -> Bool { running != nil }
    func start(_ s: OwnServer) -> String? {
        if let e = failure("start \(s.version)") { return e }
        guard folders[OwnServers.data(s)] != nil || keys[OwnServers.data(s)] != nil else { return "no data folder" }
        running = s; agent = s; return nil
    }
    func stop(_ s: OwnServer) -> String? {
        if let e = failure("stop \(s.version)") { return e }
        running = nil; return nil
    }
    func initialize(_ s: OwnServer) -> String? {
        if let e = failure("initialize \(s.version)") { return e }
        folders[OwnServers.data(s)] = ["postgres": 0]; return nil
    }
    func writeAgent(_ s: OwnServer) -> String? {
        if let e = failure("agent \(s.version)") { return e }
        agent = s; return nil
    }
    func save(_ s: OwnServer) {
        log.append("save \(s.version)" + (s.upgrading == nil ? "" : " marked"))
        savedByID[s.id] = s
        if s.id == (saved?.id ?? s.id) || saved == nil { saved = s }
    }

    func databases(_ s: OwnServer) throws -> [String] {
        try check("databases \(s.version)"); try up(s)
        return folders[OwnServers.data(s)]!.keys.sorted()
    }
    func tableCount(_ s: OwnServer, _ db: String) throws -> Int {
        try up(s)
        guard let n = folders[OwnServers.data(s)]?[db] else { throw DBTools.Failure("database \"\(db)\" does not exist") }
        return n
    }
    func rowCounts(_ s: OwnServer, _ db: String) throws -> [String: Int] {
        try up(s)
        guard let n = folders[OwnServers.data(s)]?[db] else { throw DBTools.Failure("database \"\(db)\" does not exist") }
        // Each table has ten rows; one goes missing from shop's orders in a lossy restore.
        var r = Dictionary(uniqueKeysWithValues: (0..<n).map { ("t\($0)", 10) })
        if db == "shop", n > 0, rowsLost[OwnServers.data(s)] == true { r["t0"] = 9 }
        if db == "shop", n > 0, rowsAdded[OwnServers.data(s)] == true { r["t0"] = 11 }
        return r
    }
    var rowsLost: [String: Bool] = [:]
    func keyCount(_ s: OwnServer) throws -> Int { try up(s); return keys[OwnServers.data(s)] ?? 0 }
    func backup(_ s: OwnServer, _ db: String) throws -> DBUpgrade.Backup {
        try check("backup \(db)"); try up(s)
        let file = "/backups/\(db)-\(s.version).dump"
        backups[file] = folders[OwnServers.data(s)]![db]!
        // Counted in the backup's own data, whatever is written to the server afterwards.
        let b = DBUpgrade.Backup(file: file, tables: try tableCount(s, db), rows: try rowCounts(s, db))
        if writesDuringBackup && db == "shop" { rowsAdded[OwnServers.data(s)] = true }
        return b
    }
    var rowsAdded: [String: Bool] = [:]
    func backupUsers(_ s: OwnServer) throws -> DBUpgrade.Accounts? {
        try check("users"); return s.engine == "postgresql" ? .init(users: "/backups/roles.sql") : accounts
    }
    func restoreUsers(_ s: OwnServer, from file: String) throws { try check("restore users"); try up(s) }
    func restoreGrants(_ s: OwnServer, from file: String) throws {
        try check("restore grants"); try up(s)
        // Grants on a routine or column fail unless its database is there already.
        guard folders[OwnServers.data(s)]?["shop"] != nil else { throw DBTools.Failure("FUNCTION shop.total does not exist") }
    }
    func nativePasswordUsers(_ s: OwnServer) throws -> [String] { try check("native users"); try up(s); return nativeUsers }
    func restore(_ s: OwnServer, _ db: String, from file: String) throws {
        try check("restore \(db)"); try up(s)
        folders[OwnServers.data(s)]![db] = backups[file]! - (dropTables && db == "shop" ? 1 : 0)
        if loseRows && db == "shop" { rowsLost[OwnServers.data(s)] = true }
    }

    func exists(_ path: String) -> Bool { folders[path] != nil || keys[path] != nil }
    func copyFolder(_ from: String, to: String) throws {
        try check("copy")
        keys[to] = keys[from]; folders[to] = folders[from]
    }
    func move(_ from: String, to: String) throws {
        try check("move")
        keys[to] = keys.removeValue(forKey: from); folders[to] = folders.removeValue(forKey: from)
    }
    func trash(_ path: String) throws {
        try check("trash")
        trashed.append(path); folders[path] = nil; keys[path] = nil
    }
}

final class DBUpgradeTests: XCTestCase {
    let pg = OwnServer(engine: "postgresql", formula: "postgresql@17", version: "17.6", name: "PostgreSQL 17", port: 5433)
    let pg18 = OwnServers.Offer(formula: "postgresql@18", version: "18.1", installed: false, deprecated: false)

    /// A PostgreSQL 17 server with two projects' databases, running or not.
    func fake(_ s: OwnServer, running: Bool = true) -> FakeUpgradeRunner {
        let f = FakeUpgradeRunner()
        f.folders[OwnServers.data(s)] = ["postgres": 0, "shop": 14, "blog_app": 3]
        if running { f.running = s; f.agent = s }
        return f
    }

    func testUpgradeMovesEveryDatabaseToTheNewVersion() {
        let f = fake(pg)
        final class Seen: @unchecked Sendable { var steps: [DBUpgrade.Step] = [] }
        let seen = Seen()
        let plan = DBUpgrade.Plan(server: pg, target: pg18)
        XCTAssertEqual(plan.steps, [.install, .backup, .stop, .initialize, .start, .restore, .verify, .switchOver])
        XCTAssertEqual(plan.command, "brew install postgresql@18")
        let r = DBUpgrade.run(plan, runner: f) { step, _ in if seen.steps.last != step { seen.steps.append(step) } }

        XCTAssertTrue(r.ok, r.error ?? "")
        XCTAssertEqual(seen.steps, plan.steps)
        XCTAssertEqual(f.installed.map(\.0), ["postgresql@18"])
        XCTAssertEqual(f.installed.first?.1, false)
        let s = r.server
        XCTAssertEqual(s.id, pg.id)                // same LaunchAgent label and folder
        XCTAssertEqual(s.port, 5433)               // projects' .env keep working
        XCTAssertEqual(s.version, "18.1"); XCTAssertEqual(s.formula, "postgresql@18"); XCTAssertNil(s.binaries)
        XCTAssertEqual(s.name, "PostgreSQL 18")
        XCTAssertEqual(s.dataFolder, "data-18.1")
        XCTAssertEqual(f.folders[OwnServers.data(s)], ["postgres": 0, "shop": 14, "blog_app": 3])
        // The old data is kept under its version's name, for rolling back.
        XCTAssertEqual(s.previous?.version, "17.6"); XCTAssertEqual(s.previous?.formula, "postgresql@17")
        XCTAssertEqual(s.previous?.dataFolder, "data-17.6"); XCTAssertEqual(s.previous?.name, "PostgreSQL 17")
        XCTAssertEqual(f.folders[OwnServers.dir(pg) + "/data-17.6"]?["shop"], 14)
        XCTAssertNil(f.folders[OwnServers.data(pg)])
        XCTAssertEqual(f.saved, s)
        var bare = s; bare.previous = nil // the LaunchAgent and the running server only need the new version
        XCTAssertEqual(f.agent, bare); XCTAssertEqual(f.running, bare)
        XCTAssertEqual(r.checks.map(\.name), ["blog_app", "postgres", "shop"])
        XCTAssertTrue(r.checks.allSatisfy(\.matches))
        XCTAssertTrue(f.log.contains("restore users"))
        XCTAssertTrue(f.trashed.isEmpty)
        // Backups were taken with the old version, before it stopped.
        XCTAssertLessThan(f.log.firstIndex(of: "backup shop")!, f.log.firstIndex(of: "stop 17.6")!)
    }

    func testAStoppedServerIsStartedToBackUpAndLeftStopped() {
        let f = fake(pg, running: false)
        let r = DBUpgrade.run(.init(server: pg, target: .init(formula: "postgresql@18", version: "18.1", installed: true, deprecated: false)), runner: f)
        XCTAssertTrue(r.ok, r.error ?? "")
        XCTAssertFalse(f.installed.count > 0)  // installed already: nothing to install
        XCTAssertNil(f.running)
        XCTAssertEqual(f.log.first { !$0.hasPrefix("save") }, "start 17.6")
        XCTAssertEqual(f.agent?.version, "18.1")
    }

    /// Every step that can fail: the step is named with the tool's own words, the new server is stopped, its half-made
    /// folder goes to the Trash and the old one runs again exactly as it was.
    func testEveryFailureBringsTheOldServerBack() {
        let cases: [(String, DBUpgrade.Step)] = [
            ("install", .install), ("databases 17.6", .backup), ("users", .backup), ("backup shop", .backup),
            ("stop 17.6", .stop), ("initialize 18.1", .initialize), ("start 18.1", .start),
            ("restore users", .restore), ("restore shop", .restore), ("databases 18.1", .verify), ("agent 18.1", .switchOver),
        ]
        for (key, step) in cases {
            let f = fake(pg)
            f.failing[key] = "boom: \(key)"
            let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
            XCTAssertEqual(r.failed, step, key)
            XCTAssertEqual(r.error, "boom: \(key)", key)
            XCTAssertEqual(r.server, pg, key)
            XCTAssertEqual(f.saved, pg, key)                 // the record is as it was, without the upgrade's mark
            XCTAssertEqual(f.folders[OwnServers.data(pg)]?["shop"], 14, key)  // old data untouched, in place
            XCTAssertNil(f.folders[OwnServers.dir(pg) + "/data-18.1"], key)   // nothing half-made left behind
            if key == "stop 17.6" {
                XCTAssertEqual(f.running, pg, key)           // it never stopped
            } else {
                XCTAssertEqual(f.running, pg, key)
                XCTAssertEqual(f.agent, pg, key)
                XCTAssertTrue(r.rollbackProblems.isEmpty, key)
            }
        }
    }

    func testATableMissingAfterTheRestoreFailsTheCheck() {
        let f = fake(pg); f.dropTables = true
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertEqual(r.failed, .verify)
        XCTAssertEqual(r.error, "shop has 13 tables; it had 14.")
        XCTAssertEqual(f.running, pg)
        XCTAssertEqual(f.trashed, [OwnServers.dir(pg) + "/data-18.1"])
        XCTAssertEqual(r.checks.first { $0.name == "shop" }?.after, 13)
    }

    func testAFailedRollbackIsReportedToo() {
        let f = fake(pg)
        f.failing["start 18.1"] = "port in use"
        f.failing["start 17.6"] = "lock file exists"
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertEqual(r.failed, .start)
        XCTAssertEqual(r.rollbackProblems, ["lock file exists"])
    }

    func testAFailureOnAStoppedServerLeavesItStopped() {
        let f = fake(pg, running: false)
        f.failing["backup blog_app"] = "permission denied"
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertEqual(r.failed, .backup)
        XCTAssertNil(f.running)
    }

    func testAnUpgradeWaitsUntilTheOldDataIsDealtWith() {
        var s = pg
        s.previous = .init(formula: "postgresql@16", version: "16.9", name: "PostgreSQL 16", binaries: nil, dataFolder: "data-16.9")
        let f = fake(s)
        let r = DBUpgrade.run(.init(server: s, target: pg18), runner: f)
        XCTAssertFalse(r.ok)
        XCTAssertTrue(f.log.isEmpty)
        XCTAssertNotNil(DBUpgrade.blocker(s))
    }

    // MARK: Another server on the port

    /// A stopped server whose port another server answers (Homebrew's PostgreSQL, Postgres.app): starting it to back
    /// it up would "work" against the other one, so nothing is started and nothing changes.
    func testAStoppedServerWhosePortIsTakenIsNotUpgraded() {
        let f = fake(pg, running: false)
        f.otherOnPort = "postgres (process 812)"
        let r = DBUpgrade.run(.init(server: pg, target: .init(formula: "postgresql@18", version: "18.1", installed: true, deprecated: false)), runner: f)
        XCTAssertEqual(r.failed, .backup)
        XCTAssertTrue(r.error?.contains("postgres (process 812)") == true, r.error ?? "")
        XCTAssertFalse(f.log.contains { $0.hasPrefix("start") || $0.hasPrefix("backup") || $0.hasPrefix("stop") })
        XCTAssertEqual(f.saved, pg)
        XCTAssertEqual(f.folders[OwnServers.data(pg)]?["shop"], 14)
    }

    // MARK: Keeping the old programs

    func testSameFormulaKeepsACopyOfTheOldProgramsAndOtherServersOnIt() {
        let other = OwnServer(engine: "redis", formula: "redis", version: "7.4.2", name: "Redis cache", port: 6390)
        var pinnedAlready = OwnServer(engine: "redis", formula: "redis", version: "7.2.0", name: "Redis old", port: 6391)
        pinnedAlready.binaries = "/somewhere/redis-7.2"
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 3; f.running = redis
        f.others = [redis, other, pinnedAlready]
        XCTAssertEqual(DBUpgrade.sharing(redis, among: f.others).map(\.name), ["Redis cache"])
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertTrue(r.ok, r.error ?? "")
        XCTAssertEqual(r.keptOthers, ["Redis cache"])
        XCTAssertEqual(f.savedByID[other.id]?.binaries, OwnServers.dir(other) + "/engine-7.4.2", "the other server stays on its version")
        XCTAssertNil(f.savedByID[pinnedAlready.id], "a server with its own programs is left alone")
        // Copies were made before Homebrew changed anything.
        XCTAssertLessThan(f.log.firstIndex(of: "keep \(other.id)")!, f.log.firstIndex(of: "install")!)
    }

    func testAFailedInstallThatChangedNothingDoesNotPin() {
        let other = OwnServer(engine: "redis", formula: "redis", version: "7.4.2", name: "Redis cache", port: 6390)
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 3; f.running = redis; f.others = [other]
        f.failing["install"] = "Error: Download failed"
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertEqual(r.failed, .install)
        XCTAssertEqual(f.saved, redis, "still on Homebrew's program, which didn't change")
        XCTAssertNil(f.savedByID[other.id]?.binaries)
        XCTAssertEqual(Set(f.trashed), Set(f.kept), "the unneeded copies are removed")
    }

    func testRollBackRefusesWhenTheOldProgramsNoLongerRun() {
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 3; f.running = redis
        let up = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertTrue(up.ok)
        f.broken = [OwnServers.dir(redis) + "/engine-7.4.2"]
        let r = DBUpgrade.rollBack(up.server, runner: f)
        XCTAssertEqual(r.server, up.server)
        XCTAssertTrue(r.error?.contains("don't run any more") == true, r.error ?? "")
        XCTAssertTrue(f.trashed.isEmpty, "the newer data stays")
        XCTAssertEqual(f.running, { var b = up.server; b.previous = nil; return b }())
    }

    func testDeleteOldDataRemovesTheKeptProgramsToo() {
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 3; f.running = redis
        let up = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        let copy = OwnServers.dir(redis) + "/engine-7.4.2"
        f.keys[copy] = 0 // the fake knows folders it holds data for
        let r = DBUpgrade.deleteOldData(up.server, runner: f)
        XCTAssertNil(r.error)
        XCTAssertEqual(f.trashed, [OwnServers.dir(redis) + "/data-7.4.2", copy])
    }

    // MARK: Rows

    func testALostRowFailsTheCheck() {
        let f = fake(pg); f.loseRows = true
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertEqual(r.failed, .verify)
        XCTAssertEqual(r.error?.hasPrefix("shop: t0 has 9 rows; it had 10. The rows before were counted in the backup itself"), true, r.error ?? "")
        XCTAssertEqual(f.running, pg)
        XCTAssertEqual(r.checks.first { $0.name == "shop" }?.rows, 140)
        XCTAssertFalse(r.checks.first { $0.name == "shop" }!.matches)
    }

    func testWritesDuringTheBackupDontFailTheCheck() {
        // The rows are counted in the backup's own snapshot, so a row added after it isn't expected after the restore.
        let f = fake(pg); f.writesDuringBackup = true
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertTrue(r.ok, r.error ?? "")
        XCTAssertFalse(f.log.contains { $0.hasPrefix("rowCounts") })
    }

    func testManyDifferingTablesAreNamed() {
        let c = DBUpgrade.Check(name: "shop", before: 5, after: 5, rowsBefore: ["a": 1, "b": 2, "c": 3, "d": 4, "e": 5], rowsAfter: ["a": 0, "b": 0, "c": 0, "d": 0, "e": 5])
        XCTAssertEqual(c.rowProblem, "shop: a has 0 rows; it had 1; b has 0 rows; it had 2; c has 0 rows; it had 3; and 1 more tables differ.")
    }

    // MARK: MySQL users and grants

    let my80 = OwnServer(engine: "mysql", formula: "mysql@8.0", version: "8.0.40", name: "MySQL 8", port: 3311)

    func testGrantsAreAppliedAfterTheDatabases() {
        let f = fake(my80)
        f.accounts = .init(users: "/backups/users.sql", grants: "/backups/grants.sql")
        let r = DBUpgrade.run(.init(server: my80, target: .init(formula: "mysql@8.0", version: "8.0.44", installed: true, deprecated: false)), runner: f)
        XCTAssertTrue(r.ok, r.error ?? "")
        let users = f.log.firstIndex(of: "restore users")!, shop = f.log.firstIndex(of: "restore shop")!, grants = f.log.firstIndex(of: "restore grants")!
        XCTAssertLessThan(users, shop); XCTAssertLessThan(shop, grants)
        // A failing grant still rolls back, named as part of the restore.
        let g = fake(my80); g.accounts = .init(users: "/backups/users.sql", grants: "/backups/grants.sql"); g.failing["restore grants"] = "boom"
        let r2 = DBUpgrade.run(.init(server: my80, target: .init(formula: "mysql@8.0", version: "8.0.44", installed: true, deprecated: false)), runner: g)
        XCTAssertEqual(r2.failed, .restore); XCTAssertEqual(g.running?.version, "8.0.40"); XCTAssertEqual(g.running?.dataFolder, nil)
    }

    func testNativePasswordUsersStopAnUpgradeTo84BeforeAnythingChanges() {
        let mysql84 = OwnServers.Offer(formula: "mysql@8.4", version: "8.4.7", installed: false, deprecated: false)
        let plan = DBUpgrade.Plan(server: my80, target: mysql84)
        XCTAssertTrue(DBUpgrade.dropsNativePassword(plan))
        XCTAssertFalse(DBUpgrade.dropsNativePassword(.init(server: my80, target: .init(formula: "mysql@8.0", version: "8.0.44", installed: true, deprecated: false))))
        XCTAssertFalse(DBUpgrade.dropsNativePassword(.init(server: pg, target: pg18)))

        for running in [true, false] {
            let f = fake(my80, running: running)
            f.nativeUsers = ["'shop_app'@'localhost'", "'blog'@'%'"]
            let r = DBUpgrade.run(plan, runner: f)
            XCTAssertEqual(r.failed, .install)
            XCTAssertTrue(r.error?.contains("'shop_app'@'localhost', 'blog'@'%' sign in with mysql_native_password") == true, r.error ?? "")
            XCTAssertTrue(r.error?.contains("ALTER USER 'shop_app'@'localhost' IDENTIFIED WITH caching_sha2_password") == true, r.error ?? "")
            XCTAssertTrue(f.installed.isEmpty, "nothing installed")
            XCTAssertFalse(f.log.contains { $0.hasPrefix("backup") })
            XCTAssertEqual(f.saved, my80)
            XCTAssertEqual(f.running, running ? my80 : nil, "left as it was")
        }
        // Without such users it goes ahead.
        let f = fake(my80)
        XCTAssertTrue(DBUpgrade.run(plan, runner: f).ok)
        XCTAssertTrue(f.log.contains("native users"))
    }

    func testPasswordHashesAsHexOnlyWhereTheServerHasIt() {
        XCTAssertFalse(DBUpgrade.showsHashesAsHex("5.7.44-log"))
        XCTAssertFalse(DBUpgrade.showsHashesAsHex("8.0.16"))
        XCTAssertTrue(DBUpgrade.showsHashesAsHex("8.0.17"))
        XCTAssertTrue(DBUpgrade.showsHashesAsHex("8.0.40"))
        XCTAssertTrue(DBUpgrade.showsHashesAsHex("8.4.3"))
        XCTAssertTrue(DBUpgrade.showsHashesAsHex("9.1.0"))
        XCTAssertFalse(DBUpgrade.showsHashesAsHex("10.11.6-MariaDB"))
        XCTAssertFalse(DBUpgrade.showsHashesAsHex(""))
    }

    // MARK: Cut short

    func testTheRecordIsMarkedThroughoutAndSavedBeforeTheOldFolderIsRenamed() {
        let f = fake(pg)
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertTrue(r.ok)
        XCTAssertEqual(f.log.first, "save 17.6 marked")
        XCTAssertLessThan(f.log.firstIndex(of: "save 18.1 marked")!, f.log.firstIndex(of: "move")!)
        XCTAssertEqual(f.log.last { $0.hasPrefix("save") }, "save 18.1")
        XCTAssertNil(f.saved?.upgrading)
        XCTAssertFalse(OwnServers.isUpgrading(pg.id))
    }

    /// Devtop stopped after the new version was started but before the switch: the record still names the old
    /// version, the LaunchAgent runs the new one. Repair puts the old one back on its data.
    func testRepairBeforeTheSwitch() {
        let f = fake(pg)
        var marked = pg
        marked.upgrading = .init(formula: pg.formula, version: pg.version, name: pg.name, binaries: nil, dataFolder: nil, wasRunning: true, newDataFolder: "data-18.1")
        var n = pg; n.version = "18.1"; n.formula = "postgresql@18"; n.dataFolder = "data-18.1"
        f.folders[OwnServers.data(n)] = ["postgres": 0, "shop": 3] // half restored
        f.running = n
        let r = DBUpgrade.repair(marked, runner: f)
        XCTAssertNotNil(r.note)
        XCTAssertEqual(r.server, pg)
        XCTAssertEqual(f.saved, pg)
        XCTAssertEqual(f.running, pg, "the old version runs again, on its own data")
        XCTAssertEqual(f.agent, pg)
        XCTAssertEqual(f.trashed, [OwnServers.data(n)])
        XCTAssertNil(DBUpgrade.blocker(r.server))
        XCTAssertNotNil(DBUpgrade.blocker(marked))
    }

    /// Stopped after the switch was saved but before the old folder was renamed: the kept folder is the old name.
    func testRepairAfterTheSwitch() {
        let f = fake(pg)
        var n = pg; n.version = "18.1"; n.formula = "postgresql@18"; n.dataFolder = "data-18.1"
        n.previous = .init(formula: pg.formula, version: pg.version, name: pg.name, binaries: nil, dataFolder: "data-17.6")
        n.upgrading = .init(formula: pg.formula, version: pg.version, name: pg.name, binaries: nil, dataFolder: nil, wasRunning: true, newDataFolder: "data-18.1")
        f.folders[OwnServers.dir(pg) + "/data-18.1"] = ["shop": 14]
        let r = DBUpgrade.repair(n, runner: f)
        XCTAssertNil(r.server.upgrading)
        XCTAssertEqual(r.server.previous?.dataFolder, "data", "the old data is where it was")
        XCTAssertEqual(r.server.dataFolder, "data-18.1")
        XCTAssertTrue(f.trashed.isEmpty)
    }

    func testRepairLeavesARunningUpgradeAlone() {
        var marked = pg
        marked.upgrading = .init(formula: pg.formula, version: pg.version, name: pg.name, binaries: nil, dataFolder: nil, wasRunning: true)
        XCTAssertTrue(OwnServers.beginUpgrade(pg.id))
        defer { OwnServers.endUpgrade(pg.id) }
        XCTAssertTrue(OwnServers.anyUpgrading)
        let f = fake(pg)
        XCTAssertNil(DBUpgrade.repair(marked, runner: f).note)
        XCTAssertTrue(f.log.isEmpty)
        // Starting it from elsewhere waits for the upgrade; a second upgrade is refused.
        XCTAssertTrue(OwnServers.start(pg)?.contains("being upgraded") == true)
        XCTAssertEqual(DBUpgrade.run(.init(server: pg, target: pg18), runner: f).error, "PostgreSQL 17 is already being upgraded.")
    }

    func testNoEmptyDataFolderBesideKeptData() throws {
        let support = Paths.support
        Paths.support = NSTemporaryDirectory() + "dbup-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(atPath: Paths.support); Paths.support = support }
        var s = OwnServer(engine: "redis", formula: "redis", version: "8.2.1", name: "Redis", port: 6399)
        s.dataFolder = "data-8.2.1"
        try FileManager.default.createDirectory(atPath: OwnServers.dir(s) + "/data-7.4.2", withIntermediateDirectories: true)
        XCTAssertTrue(OwnServers.initialize(s)?.contains("data-7.4.2") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: OwnServers.data(s)))
        XCTAssertNil(OwnServers.initialize(s, fresh: true), "the upgrade itself may")
        XCTAssertTrue(FileManager.default.fileExists(atPath: OwnServers.data(s)))
    }

    // MARK: Names

    func testNamesAreQuotedNotRefused() {
        XCTAssertEqual(LiveUpgradeRunner.pgName("shop-api"), "\"shop-api\"")
        XCTAssertEqual(LiveUpgradeRunner.pgName("a\"b"), "\"a\"\"b\"")
        XCTAssertEqual(LiveUpgradeRunner.myName("we`ird"), "`we``ird`")
        XCTAssertEqual(LiveUpgradeRunner.myString("it's\\"), "'it\\'s\\\\'")
        XCTAssertEqual(LiveUpgradeRunner.pg(pg, "2024 shop=x").last, "dbname='2024 shop=x'")
        XCTAssertEqual(LiveUpgradeRunner.pg(pg, "o'neil").last, "dbname='o\\'neil'")
        XCTAssertFalse(DBTools.validName("2024-shop"))
    }

    /// PostgreSQL databases closed to connections are named, not left behind.
    func testDatabasesClosedToConnectionsAreNamed() {
        XCTAssertNil(LiveUpgradeRunner.closedToConnections([]))
        let one = LiveUpgradeRunner.closedToConnections(["old-shop"])!
        XCTAssertTrue(one.hasPrefix("\"old-shop\" doesn't allow connections"))
        XCTAssertTrue(one.contains("ALTER DATABASE \"old-shop\" ALLOW_CONNECTIONS true;"))
        XCTAssertTrue(LiveUpgradeRunner.closedToConnections(["a", "b"])!.hasPrefix("\"a\", \"b\" don't allow connections, so they"))
    }

    /// A default role is set once the grants are in: the role may be made later in the file, and must be granted first.
    func testDefaultRolesAreSetAfterTheGrants() {
        let line = "CREATE USER `aa_viewer`@`%` IDENTIFIED WITH 'caching_sha2_password' AS 0x2441 DEFAULT ROLE `zz_readers`@`%`,`we``ird`@`localhost` REQUIRE NONE PASSWORD EXPIRE INTERVAL 90 DAY ACCOUNT UNLOCK"
        let (create, roles) = LiveUpgradeRunner.withoutDefaultRole(line)
        XCTAssertEqual(create, "CREATE USER `aa_viewer`@`%` IDENTIFIED WITH 'caching_sha2_password' AS 0x2441 REQUIRE NONE PASSWORD EXPIRE INTERVAL 90 DAY ACCOUNT UNLOCK")
        XCTAssertEqual(roles, "`zz_readers`@`%`,`we``ird`@`localhost`")
        let plain = "CREATE USER `app`@`%` IDENTIFIED WITH 'caching_sha2_password' AS 0x2441 REQUIRE NONE"
        XCTAssertNil(LiveUpgradeRunner.withoutDefaultRole(plain).roles)
        XCTAssertEqual(LiveUpgradeRunner.withoutDefaultRole(plain).create, plain)
    }

    /// MySQL 8.4 has no SET_USER_ID: an account given ALL PRIVILEGES on 8.0 gets what replaced it.
    func testGrantsNamingSetUserIDAreTranslatedFor84() {
        let text = "GRANT SELECT ON `shop`.* TO `app`@`%`;\nGRANT BACKUP_ADMIN,SET_USER_ID,SHOW_ROUTINE ON *.* TO `admin`@`%` WITH GRANT OPTION;\nGRANT SET_USER_ID ON *.* TO `x`@`%`;"
        XCTAssertEqual(LiveUpgradeRunner.grants(text, forMySQL: "8.4.13.1"),
                       "GRANT SELECT ON `shop`.* TO `app`@`%`;\nGRANT BACKUP_ADMIN,SET_ANY_DEFINER,ALLOW_NONEXISTENT_DEFINER,SHOW_ROUTINE ON *.* TO `admin`@`%` WITH GRANT OPTION;\nGRANT SET_ANY_DEFINER,ALLOW_NONEXISTENT_DEFINER ON *.* TO `x`@`%`;")
        XCTAssertEqual(LiveUpgradeRunner.grants(text, forMySQL: "8.0.46"), text)
        XCTAssertEqual(LiveUpgradeRunner.grants("GRANT SELECT ON `SET_USER_ID`.* TO `a`@`%`;", forMySQL: "9.1"), "GRANT SELECT ON `SET_USER_ID`.* TO `a`@`%`;")
    }

    // MARK: Redis

    let redis = OwnServer(engine: "redis", formula: "redis", version: "7.4.2", name: "Redis 7.4", port: 6380)
    let redis8 = OwnServers.Offer(formula: "redis", version: "8.2.1", installed: true, deprecated: false)

    func testRedisCopiesItsDataFolderAndKeepsTheOldProgram() {
        let f = FakeUpgradeRunner()
        f.keys[OwnServers.data(redis)] = 1200; f.running = redis
        let plan = DBUpgrade.Plan(server: redis, target: redis8)
        XCTAssertEqual(plan.steps, [.install, .stop, .copy, .start, .verify, .switchOver])
        XCTAssertEqual(plan.command, "brew upgrade redis")
        let r = DBUpgrade.run(plan, runner: f)
        XCTAssertTrue(r.ok, r.error ?? "")
        XCTAssertEqual(f.installed.first?.1, true)     // brew upgrade, not install
        XCTAssertEqual(r.server.version, "8.2.1"); XCTAssertEqual(r.server.name, "Redis 8.2")
        XCTAssertEqual(f.keys[OwnServers.data(r.server)], 1200)
        XCTAssertEqual(r.checks, [.init(name: "Keys", before: 1200, after: 1200)])
        // Homebrew's old version, copied into the server's own folder where `brew cleanup` can't reach it.
        XCTAssertEqual(r.server.previous?.binaries, OwnServers.dir(redis) + "/engine-7.4.2")
        XCTAssertEqual(f.kept, [OwnServers.dir(redis) + "/engine-7.4.2"])
        XCTAssertFalse(f.log.contains { $0.hasPrefix("backup") || $0.hasPrefix("initialize") })
    }

    func testRedisFailureKeepsItOnTheOldProgram() {
        let f = FakeUpgradeRunner()
        f.keys[OwnServers.data(redis)] = 5; f.running = redis
        f.failing["copy"] = "No space left on device"
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertEqual(r.failed, .copy)
        XCTAssertEqual(r.error, "No space left on device")
        // Homebrew has replaced the program by now, so the old version runs from the copy kept of it.
        XCTAssertEqual(f.running?.binaries, OwnServers.dir(redis) + "/engine-7.4.2")
        XCTAssertEqual(f.saved?.binaries, OwnServers.dir(redis) + "/engine-7.4.2")
        XCTAssertNil(f.saved?.upgrading)
        XCTAssertEqual(f.running?.version, "7.4.2")
    }

    func testRedisWithoutAnInstalledFolderIsNotUpgraded() {
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 5; f.running = redis
        f.failing["keg"] = "missing"
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertEqual(r.failed, .install)
        XCTAssertTrue(f.installed.isEmpty)
        XCTAssertEqual(f.saved, redis)
    }

    // MARK: Afterwards

    func upgraded() -> (FakeUpgradeRunner, OwnServer) {
        let f = fake(pg)
        let r = DBUpgrade.run(.init(server: pg, target: pg18), runner: f)
        XCTAssertTrue(r.ok)
        f.folders[OwnServers.data(r.server)]!["shop"] = 15 // used since
        return (f, r.server)
    }

    func testRollBackReturnsToTheOldVersionAndData() {
        let (f, s) = upgraded()
        let r = DBUpgrade.rollBack(s, runner: f)
        XCTAssertNil(r.error)
        XCTAssertEqual(r.server.version, "17.6"); XCTAssertEqual(r.server.formula, "postgresql@17"); XCTAssertEqual(r.server.name, "PostgreSQL 17")
        XCTAssertEqual(r.server.dataFolder, "data-17.6"); XCTAssertNil(r.server.previous)
        XCTAssertEqual(r.server.port, 5433)
        XCTAssertEqual(f.running, r.server); XCTAssertEqual(f.saved, r.server)
        XCTAssertEqual(f.folders[OwnServers.data(r.server)]?["shop"], 14)
        XCTAssertEqual(f.trashed, [OwnServers.dir(s) + "/data-18.1"])
    }

    func testRollBackThatCantStartTheOldVersionKeepsTheNewOne() {
        let (f, s) = upgraded()
        f.failing["start 17.6"] = "incompatible data"
        let r = DBUpgrade.rollBack(s, runner: f)
        XCTAssertEqual(r.server, s)
        XCTAssertTrue(r.error?.contains("incompatible data") == true)
        XCTAssertEqual(f.running, s)
        XCTAssertTrue(f.trashed.isEmpty)
        XCTAssertEqual(f.saved, s)
    }

    func testRollBackOfAStoppedServerOnlyRewritesItsAgent() {
        let (f, s) = upgraded()
        f.running = nil
        let r = DBUpgrade.rollBack(s, runner: f)
        XCTAssertNil(r.error)
        XCTAssertNil(f.running)
        XCTAssertEqual(f.agent, r.server)
    }

    func testDeleteOldData() {
        let (f, s) = upgraded()
        let r = DBUpgrade.deleteOldData(s, runner: f)
        XCTAssertNil(r.error)
        XCTAssertNil(r.server.previous)
        XCTAssertEqual(f.trashed, [OwnServers.dir(s) + "/data-17.6"])
        XCTAssertEqual(f.folders[OwnServers.data(s)]?["shop"], 15)
        XCTAssertNil(DBUpgrade.blocker(r.server))
        f.failing["trash"] = "Operation not permitted"
        var again = s; again.previous = s.previous
        XCTAssertEqual(DBUpgrade.deleteOldData(again, runner: f).error, nil) // already gone: nothing to trash
    }

    // MARK: Pieces

    func testNewerVersions() {
        let offers: [String: [OwnServers.Offer]] = ["postgresql": [pg18, .init(formula: "postgresql@17", version: "17.6", installed: true, deprecated: false),
                                                                   .init(formula: "postgresql@16", version: "16.10", installed: false, deprecated: false)]]
        XCTAssertEqual(DBUpgrade.newer(offers, than: pg).map(\.formula), ["postgresql@18"])
        XCTAssertTrue(DBUpgrade.newer(offers, than: redis).isEmpty)
    }

    func testOldRecordsStillLoadAndUseTheirDataFolder() throws {
        let json = #"[{"id":"mysql-8.4-3310","engine":"mysql","formula":"mysql@8.4","version":"8.4.6","name":"MySQL","port":3310,"atLogin":false,"created":"2026-01-02T03:04:05Z"}]"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let s = try dec.decode([OwnServer].self, from: Data(json.utf8))[0]
        XCTAssertNil(s.dataFolder); XCTAssertNil(s.previous)
        XCTAssertTrue(OwnServers.data(s).hasSuffix("/mysql-8.4-3310/data"))
        var t = s; t.dataFolder = "data-9.4.0"
        XCTAssertTrue(OwnServers.data(t).hasSuffix("/mysql-8.4-3310/data-9.4.0"))
        XCTAssertTrue(OwnServers.arguments(t).contains("--datadir=" + OwnServers.data(t)))
    }

    func testRedisKeyspace() {
        XCTAssertEqual(LiveUpgradeRunner.keys("# Keyspace\r\ndb0:keys=12,expires=0,avg_ttl=0\r\ndb3:keys=5,expires=1,avg_ttl=9\r\n"), 17)
        XCTAssertEqual(LiveUpgradeRunner.keys("# Keyspace\r\n"), 0)
    }
}
