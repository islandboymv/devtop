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
    var installed: [(String, Bool)] = []

    func failure(_ key: String) -> String? { log.append(key); return failing[key] }
    func check(_ key: String) throws { if let e = failure(key) { throw DBTools.Failure(e) } }
    func up(_ s: OwnServer) throws {
        guard running?.dataFolder == s.dataFolder, running?.version == s.version else { throw DBTools.Failure("could not connect to server") }
    }

    func install(_ formula: String, upgrade: Bool) -> String? { installed.append((formula, upgrade)); return failure("install") }
    func keg(_ formula: String) -> String? { failing["keg"] == nil ? "/brew/Cellar/\(formula)/7.4.2" : nil }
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
    func save(_ s: OwnServer) { log.append("save \(s.version)"); saved = s }

    func databases(_ s: OwnServer) throws -> [String] {
        try check("databases \(s.version)"); try up(s)
        return folders[OwnServers.data(s)]!.keys.sorted()
    }
    func tableCount(_ s: OwnServer, _ db: String) throws -> Int {
        try up(s)
        guard let n = folders[OwnServers.data(s)]?[db] else { throw DBTools.Failure("database \"\(db)\" does not exist") }
        return n
    }
    func keyCount(_ s: OwnServer) throws -> Int { try up(s); return keys[OwnServers.data(s)] ?? 0 }
    func backup(_ s: OwnServer, _ db: String) throws -> String {
        try check("backup \(db)"); try up(s)
        let file = "/backups/\(db)-\(s.version).dump"
        backups[file] = folders[OwnServers.data(s)]![db]!
        return file
    }
    func backupUsers(_ s: OwnServer) throws -> String? { try check("users"); return s.engine == "postgresql" ? "/backups/roles.sql" : nil }
    func restoreUsers(_ s: OwnServer, from file: String) throws { try check("restore users"); try up(s) }
    func restore(_ s: OwnServer, _ db: String, from file: String) throws {
        try check("restore \(db)"); try up(s)
        folders[OwnServers.data(s)]![db] = backups[file]! - (dropTables && db == "shop" ? 1 : 0)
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
        XCTAssertEqual(f.log.first, "start 17.6")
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
            XCTAssertNil(f.saved, key)                       // the record was never changed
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
        XCTAssertEqual(r.server.previous?.binaries, "/brew/Cellar/redis/7.4.2") // Homebrew's old version, by its own folder
        XCTAssertFalse(f.log.contains { $0.hasPrefix("backup") || $0.hasPrefix("initialize") })
    }

    func testRedisFailureKeepsItOnTheOldProgram() {
        let f = FakeUpgradeRunner()
        f.keys[OwnServers.data(redis)] = 5; f.running = redis
        f.failing["copy"] = "No space left on device"
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertEqual(r.failed, .copy)
        XCTAssertEqual(r.error, "No space left on device")
        // Homebrew has replaced the program by now, so the old version is pinned by its folder.
        XCTAssertEqual(f.running?.binaries, "/brew/Cellar/redis/7.4.2")
        XCTAssertEqual(f.saved?.binaries, "/brew/Cellar/redis/7.4.2")
        XCTAssertEqual(f.running?.version, "7.4.2")
    }

    func testRedisWithoutAnInstalledFolderIsNotUpgraded() {
        let f = FakeUpgradeRunner(); f.keys[OwnServers.data(redis)] = 5; f.running = redis
        f.failing["keg"] = "missing"
        let r = DBUpgrade.run(.init(server: redis, target: redis8), runner: f)
        XCTAssertEqual(r.failed, .install)
        XCTAssertTrue(f.installed.isEmpty)
        XCTAssertNil(f.saved)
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
