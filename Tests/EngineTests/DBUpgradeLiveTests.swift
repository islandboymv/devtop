import XCTest
@testable import Engine

/// The real upgrade, end to end: Homebrew's builds, launchd, each engine's own tools, on spare ports, with Devtop's
/// folder in a temporary one. Opt-in (DEVTOP_LIVE_UPGRADE=1) because it needs the builds installed and takes minutes:
/// PostgreSQL 16 and 17; MySQL 8.0 and 8.4 for the MySQL test.
///
/// The runner is the app's own `LiveUpgradeRunner`, with two things changed: what goes to the Trash goes to a
/// temporary folder instead (so the person's Trash isn't filled), and the same-formula test leaves `brew upgrade` out
/// (it would change the Mac's installed PostgreSQL).
final class DBUpgradeLiveTests: XCTestCase {
    var support = "", backups = "", scratch = ""

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["DEVTOP_LIVE_UPGRADE"] == "1" else { throw XCTSkip("Set DEVTOP_LIVE_UPGRADE=1 to upgrade real servers.") }
        support = Paths.support; backups = DBTools.folder
        scratch = NSTemporaryDirectory() + "dbup-live-\(UUID().uuidString.prefix(6))"
        Paths.support = scratch + "/support"
        DBTools.folder = scratch + "/backups"
        try FileManager.default.createDirectory(atPath: scratch + "/trash", withIntermediateDirectories: true)
    }
    override func tearDown() {
        guard !scratch.isEmpty else { return }
        for s in OwnServers.load() {
            _ = OwnServers.stop(s)
            for p in [OwnServers.dir(s) + "/\(OwnServers.label(s)).plist", NSHomeDirectory() + "/Library/LaunchAgents/\(OwnServers.label(s)).plist"] { try? FileManager.default.removeItem(atPath: p) }
        }
        if ProcessInfo.processInfo.environment["DEVTOP_LIVE_KEEP"] == "1" { print("Kept: \(scratch)") } else { try? FileManager.default.removeItem(atPath: scratch) }
        Paths.support = support; DBTools.folder = backups
    }

    // MARK: Tools

    /// The app's runner, trashing into the scratch folder, and optionally leaving Homebrew alone or stalling a step.
    struct Runner: UpgradeRunner {
        let live = LiveUpgradeRunner()
        let trashFolder: String
        var skipInstall = false
        /// Called before each restore; may never return (an upgrade cut short).
        var beforeRestore: (@Sendable () -> Void)?
        /// Called before the old data folder is renamed; may never return.
        var beforeMove: (@Sendable () -> Void)?

        func install(_ formula: String, upgrade: Bool) -> String? { skipInstall ? nil : live.install(formula, upgrade: upgrade) }
        func keg(_ formula: String) -> String? { live.keg(formula) }
        func keep(_ keg: String, for s: OwnServer) throws -> String { try live.keep(keg, for: s) }
        func works(_ s: OwnServer) -> String? { live.works(s) }
        func servers() -> [OwnServer] { live.servers() }
        func running(_ s: OwnServer) -> Bool { live.running(s) }
        func portTaken(_ s: OwnServer) -> String? { live.portTaken(s) }
        func start(_ s: OwnServer) -> String? { live.start(s) }
        func stop(_ s: OwnServer) -> String? { live.stop(s) }
        func initialize(_ s: OwnServer) -> String? { live.initialize(s) }
        func writeAgent(_ s: OwnServer) -> String? { live.writeAgent(s) }
        func save(_ s: OwnServer) { live.save(s) }
        func databases(_ s: OwnServer) throws -> [String] { try live.databases(s) }
        func tableCount(_ s: OwnServer, _ db: String) throws -> Int { try live.tableCount(s, db) }
        func rowCounts(_ s: OwnServer, _ db: String) throws -> [String: Int] { try live.rowCounts(s, db) }
        func keyCount(_ s: OwnServer) throws -> Int { try live.keyCount(s) }
        func backup(_ s: OwnServer, _ db: String) throws -> DBUpgrade.Backup { try live.backup(s, db) }
        func backupUsers(_ s: OwnServer) throws -> DBUpgrade.Accounts? { try live.backupUsers(s) }
        func restoreUsers(_ s: OwnServer, from file: String) throws { try live.restoreUsers(s, from: file) }
        func restoreGrants(_ s: OwnServer, from file: String) throws { try live.restoreGrants(s, from: file) }
        func nativePasswordUsers(_ s: OwnServer) throws -> [String] { try live.nativePasswordUsers(s) }
        func restore(_ s: OwnServer, _ db: String, from file: String) throws { beforeRestore?(); try live.restore(s, db, from: file) }
        func exists(_ path: String) -> Bool { live.exists(path) }
        func copyFolder(_ from: String, to: String) throws { try live.copyFolder(from, to: to) }
        func move(_ from: String, to: String) throws { beforeMove?(); try live.move(from, to: to) }
        func trash(_ path: String) throws {
            try FileManager.default.moveItem(atPath: path, toPath: trashFolder + "/" + UUID().uuidString.prefix(6) + "-" + (path as NSString).lastPathComponent)
        }
    }
    var runner: Runner { Runner(trashFolder: scratch + "/trash") }

    /// `mayInstall`: with DEVTOP_LIVE_INSTALL=1, a version Homebrew hasn't installed yet is fine: the upgrade installs it.
    func offer(_ formula: String, mayInstall: Bool = false) throws -> OwnServers.Offer {
        let install = mayInstall && ProcessInfo.processInfo.environment["DEVTOP_LIVE_INSTALL"] == "1"
        guard let all = OwnServers.offers(), let o = all.values.joined().first(where: { $0.formula == formula }), o.installed || install else {
            throw XCTSkip("\(formula) isn't installed with Homebrew.")
        }
        return o
    }
    func freePort(_ p: UInt16) throws -> UInt16 {
        guard !ProjectService.listening(p) else { throw XCTSkip("Port \(p) is in use.") }
        return p
    }

    /// As the New Server sheet makes one: set up, saved, started.
    func make(_ o: OwnServers.Offer, engine: String, port: UInt16, version: String? = nil) throws -> OwnServer {
        let s = OwnServer(engine: engine, formula: o.formula, version: version ?? o.version, name: "\(engine == "postgresql" ? "PostgreSQL" : "MySQL") \(OwnServers.major(version ?? o.version, engine: engine))", port: port)
        XCTAssertNil(OwnServers.initialize(s))
        OwnServers.save(OwnServers.load().filter { $0.id != s.id } + [s])
        if let e = OwnServers.start(s, wait: 90) { XCTFail(e); throw XCTSkip("couldn't start") }
        return s
    }
    func record(_ s: OwnServer) -> OwnServer { OwnServers.load().first { $0.id == s.id }! }

    @discardableResult
    func run(_ exe: String, _ args: [String], stdin: String? = nil, ok: Bool = true, file: StaticString = #filePath, line: UInt = #line) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = stdin == nil ? FileHandle.nullDevice : inp
        try! p.run()
        if let stdin { inp.fileHandleForWriting.write(Data(stdin.utf8)); try? inp.fileHandleForWriting.close() }
        final class Box: @unchecked Sendable { var d = Data() }
        let e = Box(), g = DispatchGroup(); g.enter()
        DispatchQueue.global().async { e.d = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let d = out.fileHandleForReading.readDataToEndOfFile(); g.wait(); p.waitUntilExit()
        let text = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if ok, p.terminationStatus != 0 { XCTFail("\((exe as NSString).lastPathComponent) \(args.suffix(2)): \(String(decoding: e.d, as: UTF8.self))", file: file, line: line) }
        return text
    }
    @discardableResult
    func psql(_ s: OwnServer, _ sql: String, file: StaticString = #filePath, line: UInt = #line) -> String { psql(s, "postgres", sql, file: file, line: line) }
    @discardableResult
    func psql(_ s: OwnServer, _ db: String, _ sql: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        run(OwnServers.binaries(s) + "/bin/psql", ["-h", "127.0.0.1", "-p", "\(s.port)", "-U", "postgres", "-w", "-X", "-Atq", "-v", "ON_ERROR_STOP=1", "-d", "dbname='" + db.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"], stdin: sql, file: file, line: line)
    }
    @discardableResult
    func mysql(_ s: OwnServer, _ sql: String, user: String = "root", password: String? = nil, ok: Bool = true, file: StaticString = #filePath, line: UInt = #line) -> String {
        run(OwnServers.binaries(s) + "/bin/mysql", ["-h", "127.0.0.1", "-P", "\(s.port)", "-u", user] + (password.map { ["-p" + $0] } ?? []) + ["-N", "-B"], stdin: sql, ok: ok, file: file, line: line)
    }

    // MARK: PostgreSQL

    func fillPostgres(_ s: OwnServer) {
        psql(s, """
        CREATE ROLE app LOGIN PASSWORD 'app-secret';
        CREATE ROLE reader NOLOGIN;
        CREATE DATABASE "shop-api" OWNER app;
        CREATE DATABASE tpl;
        """)
        psql(s, "tpl", "CREATE TABLE base (x int); INSERT INTO base SELECT generate_series(1, 3);")
        psql(s, "ALTER DATABASE tpl IS_TEMPLATE true; CREATE DATABASE fromtpl TEMPLATE tpl; GRANT CONNECT ON DATABASE \"shop-api\" TO reader;")
        psql(s, "shop-api", """
        SET ROLE app;
        CREATE TABLE orders (id bigserial PRIMARY KEY, note text, at timestamptz DEFAULT now());
        CREATE SEQUENCE invoice_no START 1000;
        SELECT nextval('invoice_no') FROM generate_series(1, 5);
        INSERT INTO orders (note) SELECT 'order ' || i FROM generate_series(1, 10000) i;
        CREATE TABLE "line-items" (order_id bigint REFERENCES orders, qty int);
        INSERT INTO "line-items" SELECT i, i % 7 FROM generate_series(1, 500) i;
        GRANT SELECT ON orders TO reader;
        GRANT USAGE ON SEQUENCE invoice_no TO reader;
        RESET ROLE;
        """)
    }
    /// What the data looks like, to compare before and after.
    func postgresState(_ s: OwnServer) -> [String] {
        [
            psql(s, "SELECT string_agg(datname || ':' || pg_get_userbyid(datdba) || ':' || datistemplate, ',' ORDER BY datname) FROM pg_database"),
            psql(s, "SELECT string_agg(rolname || ':' || rolcanlogin || ':' || (rolpassword IS NOT NULL), ',' ORDER BY rolname) FROM pg_authid WHERE rolname IN ('app', 'reader')"),
            psql(s, "SELECT has_database_privilege('reader', 'shop-api', 'CONNECT')"),
            psql(s, "shop-api", "SELECT tableowner FROM pg_tables WHERE tablename = 'orders'"),
            psql(s, "shop-api", "SELECT has_table_privilege('reader', 'orders', 'SELECT'), has_table_privilege('reader', 'orders', 'INSERT'), has_sequence_privilege('reader', 'invoice_no', 'USAGE')"),
            psql(s, "shop-api", "SELECT last_value FROM invoice_no"),
            psql(s, "shop-api", "SELECT count(*) FROM \"line-items\""),
            psql(s, "fromtpl", "SELECT count(*) FROM base"),
            psql(s, "tpl", "SELECT count(*) FROM base"),
        ]
    }
    func orders(_ s: OwnServer) -> Int { Int(psql(s, "shop-api", "SELECT count(*) FROM orders")) ?? -1 }

    func testPostgres16To17() throws {
        let o16 = try offer("postgresql@16"), o17 = try offer("postgresql@17", mayInstall: true)
        let s = try make(o16, engine: "postgresql", port: try freePort(5499))
        fillPostgres(s)
        let before = postgresState(s)
        XCTAssertEqual(before[0], "fromtpl:postgres:false,postgres:postgres:false,shop-api:app:false,template0:postgres:true,template1:postgres:true,tpl:postgres:true")

        // An app writes all through the backup; it stops when the server does.
        final class Writer: @unchecked Sendable { var on = true; var wrote = 0 }
        let w = Writer(), done = DispatchSemaphore(value: 0)
        let psqlPath = OwnServers.binaries(s) + "/bin/psql", port = s.port
        DispatchQueue.global().async {
            while w.on {
                let p = Process(); p.executableURL = URL(fileURLWithPath: psqlPath)
                p.arguments = ["-h", "127.0.0.1", "-p", "\(port)", "-U", "app", "-w", "-d", "shop-api", "-c", "INSERT INTO orders (note) SELECT 'live' FROM generate_series(1, 25)"]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                p.environment = ["PGPASSWORD": "app-secret"]
                try? p.run(); p.waitUntilExit()
                if p.terminationStatus == 0 { w.wrote += 25 }
            }
            done.signal()
        }
        while w.wrote < 100 { usleep(50_000) }
        let plan = DBUpgrade.Plan(server: record(s), target: o17)
        XCTAssertEqual(plan.needsInstall, !o17.installed)
        let r = DBUpgrade.run(plan, runner: runner) { step, _ in if step == .stop { w.on = false } }
        w.on = false; done.wait()
        XCTAssertTrue(r.ok, "\(r.failed.map(\.rawValue) ?? ""): \(r.error ?? "")")
        XCTAssertGreaterThan(w.wrote, 100)
        guard r.ok else { return }

        let n = record(s)
        XCTAssertEqual(n.version, o17.version)
        XCTAssertEqual(n.formula, "postgresql@17")
        XCTAssertEqual(n.name, "PostgreSQL 17")
        XCTAssertNil(n.upgrading)
        XCTAssertEqual(n.previous?.version, o16.version)
        XCTAssertEqual(n.previous?.dataFolder, "data-" + o16.version)
        XCTAssertEqual(n.dataFolder, "data-" + o17.version)
        XCTAssertTrue(FileManager.default.fileExists(atPath: OwnServers.dir(n) + "/data-\(o16.version)/PG_VERSION"), "the old data is kept")
        XCTAssertTrue(runner.running(n))
        XCTAssertTrue(psql(n, "SHOW server_version").hasPrefix("17."))
        XCTAssertEqual(postgresState(n), before)
        let carried = orders(n)
        XCTAssertGreaterThanOrEqual(carried, 10000)
        XCTAssertEqual(r.checks.first { $0.name == "shop-api" }?.rowsBefore["public.orders"], carried, "counted in the backup's own snapshot")
        // The app's user signs in with its password on the new version.
        let login = Process(); login.executableURL = URL(fileURLWithPath: OwnServers.binaries(n) + "/bin/psql")
        login.arguments = ["-h", "127.0.0.1", "-p", "\(n.port)", "-U", "app", "-w", "-d", "shop-api", "-c", "SELECT 1"]
        login.environment = ["PGPASSWORD": "app-secret"]; login.standardOutput = FileHandle.nullDevice
        try login.run(); login.waitUntilExit()
        XCTAssertEqual(login.terminationStatus, 0)
        // The backups were made in the redirected folder.
        XCTAssertTrue(FileManager.default.fileExists(atPath: DBTools.folder))

        // Roll back: 16 again, on its own data, with what the app wrote up to the stop.
        let rb = DBUpgrade.rollBack(n, runner: runner)
        XCTAssertNil(rb.error)
        let back = record(s)
        XCTAssertEqual(back, rb.server)
        XCTAssertEqual(back.version, o16.version)
        XCTAssertNil(back.previous)
        XCTAssertEqual(back.dataFolder, "data-" + o16.version)
        XCTAssertTrue(runner.running(back))
        XCTAssertTrue(psql(back, "SHOW server_version").hasPrefix("16."))
        let onOld = orders(back)
        XCTAssertGreaterThanOrEqual(onOld, carried, "with what the app wrote after the backup, up to the stop")
        XCTAssertEqual(postgresState(back), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: OwnServers.dir(back) + "/data-" + o17.version))

        // Upgrade again, stopped this time: it's started to be backed up and left stopped.
        XCTAssertNil(OwnServers.stop(back))
        let r2 = DBUpgrade.run(.init(server: back, target: try offer("postgresql@17")), runner: runner)
        XCTAssertTrue(r2.ok, r2.error ?? "")
        let n2 = record(s)
        XCTAssertEqual(n2.version, o17.version)
        XCTAssertEqual(n2.previous?.dataFolder, "data-" + o16.version)
        XCTAssertFalse(runner.running(n2))
        XCTAssertNil(OwnServers.start(n2, wait: 90))
        XCTAssertEqual(postgresState(n2), before)

        // Delete the old data: rolling back is no longer possible.
        let del = DBUpgrade.deleteOldData(n2, runner: runner)
        XCTAssertNil(del.error)
        XCTAssertNil(record(s).previous)
        XCTAssertFalse(FileManager.default.fileExists(atPath: OwnServers.dir(n2) + "/data-" + o16.version))
        XCTAssertEqual(OwnServers.otherDataFolders(record(s)), [])
        XCTAssertNotNil(DBUpgrade.rollBack(record(s), runner: runner).error)
        XCTAssertEqual(orders(record(s)), onOld)
    }

    /// What people do to their servers that a plain dump and restore can trip over.
    func testPostgresAwkwardThings() throws {
        let o16 = try offer("postgresql@16"), o17 = try offer("postgresql@17")
        let s = try make(o16, engine: "postgresql", port: try freePort(5495))
        fillPostgres(s)
        psql(s, """
        GRANT reader TO app;
        ALTER ROLE app SET statement_timeout = '5min';
        ALTER DATABASE "shop-api" SET search_path = shop, public;
        ALTER ROLE reader IN DATABASE "shop-api" SET work_mem = '8MB';
        CREATE DATABASE "o'neil db=x" OWNER app;
        CREATE DATABASE latin TEMPLATE template0 ENCODING 'LATIN1' LOCALE 'C';
        COMMENT ON DATABASE "shop-api" IS 'the shop';
        CREATE EXTENSION citext;
        CREATE TABLE notes (t citext);
        ALTER TABLE notes OWNER TO app;
        INSERT INTO notes SELECT 'n' || i FROM generate_series(1, 42) i;
        CREATE SCHEMA ops;
        CREATE TABLE ops.jobs (id int);
        INSERT INTO ops.jobs VALUES (1), (2);
        """)
        psql(s, "o'neil db=x", "CREATE TABLE t (x int); INSERT INTO t VALUES (7);")
        psql(s, "latin", "CREATE TABLE t (x text); INSERT INTO t VALUES ('caf' || chr(233));")
        psql(s, "shop-api", """
        CREATE EXTENSION pgcrypto;
        CREATE SCHEMA shop AUTHORIZATION app;
        SET ROLE app;
        ALTER DEFAULT PRIVILEGES IN SCHEMA shop GRANT SELECT ON TABLES TO reader;
        CREATE TABLE shop.events (id int, at date NOT NULL) PARTITION BY RANGE (at);
        CREATE TABLE shop.events_2026 PARTITION OF shop.events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
        INSERT INTO shop.events SELECT i, '2026-03-01' FROM generate_series(1, 300) i;
        CREATE MATERIALIZED VIEW shop.busy AS SELECT count(*) AS n FROM shop.events;
        CREATE FUNCTION shop.hash(t text) RETURNS text LANGUAGE sql AS $$ SELECT encode(public.digest(t, 'sha256'), 'hex') $$;
        RESET ROLE;
        """)
        let state = { (s: OwnServer) -> [String] in
            self.postgresState(s) + [
                self.psql(s, "SELECT string_agg(r.rolname || '>' || m.rolname, ',') FROM pg_auth_members a JOIN pg_roles r ON r.oid = a.roleid JOIN pg_roles m ON m.oid = a.member WHERE m.rolname = 'app'"),
                self.psql(s, "SELECT string_agg(coalesce(d.datname, '-') || ':' || r.rolname || ':' || array_to_string(setconfig, ';'), ',' ORDER BY 1) FROM pg_db_role_setting x LEFT JOIN pg_database d ON d.oid = x.setdatabase LEFT JOIN pg_roles r ON r.oid = x.setrole"),
                self.psql(s, "SELECT string_agg(datname || ':' || pg_encoding_to_char(encoding) || ':' || datcollate || ':' || pg_get_userbyid(datdba), ',' ORDER BY datname) FROM pg_database"),
                self.psql(s, "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = 'shop-api'"),
                self.psql(s, "SELECT count(*) || ':' || pg_get_userbyid((SELECT relowner FROM pg_class WHERE relname = 'notes')) FROM notes"),
                self.psql(s, "SELECT extname FROM pg_extension ORDER BY 1"),
                self.psql(s, "SELECT count(*) FROM ops.jobs"),
                self.psql(s, "o'neil db=x", "SELECT x FROM t"),
                self.psql(s, "latin", "SELECT x = 'caf' || chr(233) FROM t"),
                self.psql(s, "shop-api", "SELECT count(*) FROM shop.events_2026"),
                self.psql(s, "shop-api", "SELECT n FROM shop.busy"),
                self.psql(s, "shop-api", "SELECT length(shop.hash('x'))"),
                self.psql(s, "shop-api", "SELECT string_agg(defaclrole::regrole || ':' || array_to_string(defaclacl, ';'), ',') FROM pg_default_acl"),
                self.psql(s, "shop-api", "SHOW search_path"),
            ]
        }
        let before = state(s)
        let r = DBUpgrade.run(.init(server: record(s), target: o17), runner: runner)
        XCTAssertTrue(r.ok, "\(r.failed.map(\.rawValue) ?? ""): \(r.error ?? "")")
        guard r.ok else { return }
        let after = state(record(s))
        for (b, a) in zip(before, after) { XCTAssertEqual(a, b) }
    }

    /// A database that doesn't allow connections can't be backed up: the upgrade is refused before anything changes,
    /// rather than leaving it behind.
    func testPostgresDatabaseClosedToConnectionsIsNamed() throws {
        let o16 = try offer("postgresql@16"), o17 = try offer("postgresql@17")
        let s = try make(o16, engine: "postgresql", port: try freePort(5494))
        psql(s, "CREATE DATABASE archive; ")
        psql(s, "archive", "CREATE TABLE old (x int); INSERT INTO old VALUES (1);")
        psql(s, "ALTER DATABASE archive ALLOW_CONNECTIONS false;")
        let saved = record(s)
        let r = DBUpgrade.run(.init(server: saved, target: o17), runner: runner)
        XCTAssertFalse(r.ok)
        XCTAssertTrue(r.error?.contains("archive") == true, r.error ?? "")
        XCTAssertEqual(record(s), saved)
        XCTAssertEqual(OwnServers.otherDataFolders(saved), [])
        XCTAssertTrue(psql(saved, "SHOW server_version").hasPrefix("16."))
    }

    /// Devtop stops while the new version is being restored: the new server runs on a half-made folder and the
    /// record still carries its mark. Opening Services again (repair) puts the old version back on its data.
    func testPostgresUpgradeCutShortIsRepaired() throws {
        let o16 = try offer("postgresql@16"), o17 = try offer("postgresql@17")
        let s = try make(o16, engine: "postgresql", port: try freePort(5498))
        fillPostgres(s)
        let before = postgresState(s), saved = record(s)

        // The upgrade runs until the first restore, then hangs there for good, as if Devtop had been killed.
        let reached = DispatchSemaphore(value: 0), never = DispatchSemaphore(value: 0)
        var r = runner
        r.beforeRestore = { reached.signal(); never.wait() }
        let plan = DBUpgrade.Plan(server: s, target: o17), stalled = r
        Thread.detachNewThread { _ = DBUpgrade.run(plan, runner: stalled) }
        XCTAssertEqual(reached.wait(timeout: .now() + 600), .success)
        // The on-disk state a killed Devtop leaves behind.
        let cut = record(s)
        XCTAssertNotNil(cut.upgrading)
        XCTAssertEqual(cut.version, o16.version)
        XCTAssertEqual(cut.upgrading?.newDataFolder, "data-" + o17.version)
        XCTAssertTrue(FileManager.default.fileExists(atPath: OwnServers.dir(s) + "/data-" + o17.version))
        XCTAssertTrue(psql(cut, "SHOW server_version").hasPrefix("17."), "the LaunchAgent runs the new version")
        XCTAssertNotNil(DBUpgrade.blocker(cut))
        XCTAssertTrue(OwnServers.start(cut)?.contains("being upgraded") == true)

        // A new Devtop: nothing is being upgraded in this process.
        OwnServers.endUpgrade(s.id)
        let fixed = DBUpgrade.repair(cut, runner: runner)
        XCTAssertNotNil(fixed.note)
        XCTAssertTrue(fixed.note?.contains("back on \(o16.version)") == true, fixed.note ?? "")
        let now = record(s)
        XCTAssertNil(now.upgrading)
        XCTAssertEqual(now, saved, "the record is as it was")
        XCTAssertTrue(runner.running(now))
        XCTAssertTrue(psql(now, "SHOW server_version").hasPrefix("16."))
        XCTAssertEqual(postgresState(now), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: OwnServers.dir(s) + "/data-" + o17.version), "the half-made folder is gone")
        XCTAssertNil(DBUpgrade.repair(now, runner: runner).note, "nothing more to do")

        // Cut short again, this time after the switch was saved but before the old folder got its version's name.
        let reached2 = DispatchSemaphore(value: 0), never2 = DispatchSemaphore(value: 0)
        var r2 = runner
        r2.beforeMove = { reached2.signal(); never2.wait() }
        let plan2 = DBUpgrade.Plan(server: now, target: o17), stalled2 = r2
        Thread.detachNewThread { _ = DBUpgrade.run(plan2, runner: stalled2) }
        XCTAssertEqual(reached2.wait(timeout: .now() + 600), .success)
        let cut2 = record(s)
        XCTAssertEqual(cut2.version, o17.version)
        XCTAssertEqual(cut2.previous?.dataFolder, "data-" + o16.version, "the name it was about to get")
        XCTAssertNotNil(cut2.upgrading)
        OwnServers.endUpgrade(s.id)
        let fixed2 = DBUpgrade.repair(cut2, runner: runner)
        XCTAssertNil(fixed2.note)
        let now2 = record(s)
        XCTAssertNil(now2.upgrading)
        XCTAssertEqual(now2.previous?.dataFolder, "data", "the old data is where it was")
        XCTAssertTrue(runner.running(now2))
        XCTAssertEqual(postgresState(now2), before)
        // Rolling back finds the old data there.
        let rb = DBUpgrade.rollBack(now2, runner: runner)
        XCTAssertNil(rb.error)
        XCTAssertEqual(record(s).dataFolder, "data")
        XCTAssertTrue(psql(record(s), "SHOW server_version").hasPrefix("16."))
        XCTAssertEqual(postgresState(record(s)), before)
    }

    /// Two of Devtop's servers on Homebrew's postgresql@16: upgrading one with the same formula keeps the other on a
    /// copy of the programs it runs now. `brew upgrade` itself is left out (the Mac's postgresql@16 stays as it is), so
    /// the first server is recorded as an older 16 to have something to upgrade to.
    func testSameFormulaKeepsTheOtherServerWorking() throws {
        let o16 = try offer("postgresql@16")
        let a = try make(o16, engine: "postgresql", port: try freePort(5497), version: "16.1")
        let b = try make(o16, engine: "postgresql", port: try freePort(5496))
        psql(a, "CREATE DATABASE shop; "); psql(a, "shop", "CREATE TABLE t AS SELECT generate_series(1, 1234) x;")
        psql(b, "CREATE DATABASE blog;"); psql(b, "blog", "CREATE TABLE p AS SELECT generate_series(1, 77) x;")

        var r = runner; r.skipInstall = true
        let plan = DBUpgrade.Plan(server: a, target: o16)
        XCTAssertTrue(plan.sameFormula)
        XCTAssertEqual(DBUpgrade.sharing(a, among: OwnServers.load()).map(\.id), [b.id])
        let report = DBUpgrade.run(plan, runner: r)
        XCTAssertTrue(report.ok, report.error ?? "")
        XCTAssertEqual(report.keptOthers, [b.name])

        let keg = r.keg("postgresql@16")!
        let kept = "/engine-" + (keg as NSString).lastPathComponent
        let na = record(a), nb = record(b)
        XCTAssertNil(na.binaries)
        XCTAssertEqual(na.previous?.binaries, OwnServers.dir(a) + kept)
        XCTAssertEqual(nb.binaries, OwnServers.dir(b) + kept)
        XCTAssertNil(r.works(nb), "the copied programs run")
        XCTAssertEqual(psql(na, "shop", "SELECT count(*) FROM t"), "1234")
        // The other server still answers, and starts again from its copy.
        XCTAssertEqual(psql(nb, "blog", "SELECT count(*) FROM p"), "77")
        XCTAssertNil(OwnServers.stop(nb))
        XCTAssertNil(OwnServers.start(nb, wait: 90))
        XCTAssertEqual(psql(nb, "blog", "SELECT count(*) FROM p"), "77")
        let cmd = run("/bin/ps", ["-o", "command=", "-p", "\(OwnServers.running()[OwnServers.label(nb)]!)"])
        XCTAssertTrue(cmd.hasPrefix(OwnServers.dir(b) + kept + "/bin/postgres"), cmd)

        // Rolling back runs the first server from its copy; deleting the old data deletes that copy.
        let rb = DBUpgrade.rollBack(na, runner: r)
        XCTAssertNil(rb.error)
        XCTAssertEqual(psql(rb.server, "shop", "SELECT count(*) FROM t"), "1234")
        let again = DBUpgrade.run(.init(server: rb.server, target: o16), runner: r)
        XCTAssertTrue(again.ok, again.error ?? "")
        XCTAssertNil(DBUpgrade.deleteOldData(record(a), runner: r).error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: OwnServers.dir(a) + kept))
        XCTAssertTrue(FileManager.default.fileExists(atPath: OwnServers.dir(b) + kept + "/bin/postgres"))
    }

    // MARK: MySQL

    func mysqlState(_ s: OwnServer) -> [String] {
        let grants = ["'app'@'%'", "'legacy'@'%'", "'reporter'@'localhost'"].map { mysql(s, "SHOW GRANTS FOR \($0)").split(separator: "\n").sorted().joined(separator: "\n") }
        return grants + [
            mysql(s, "SELECT user, host, plugin, account_locked FROM mysql.user WHERE user IN ('app', 'legacy', 'reporter') ORDER BY user"),
            mysql(s, "SELECT COUNT(*) FROM `shop-api`.orders"),
            mysql(s, "SELECT routine_name, routine_type, definer FROM information_schema.routines WHERE routine_schema = 'shop-api' ORDER BY 1"),
            mysql(s, "SELECT event_name, definer, status FROM information_schema.events WHERE event_schema = 'shop-api'"),
            mysql(s, "SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema = 'shop-api'"),
            mysql(s, "SELECT table_name, table_type FROM information_schema.tables WHERE table_schema = 'shop-api' ORDER BY 1"),
            mysql(s, "SELECT `shop-api`.order_total(3)"),
            mysql(s, "SELECT DEFAULT_CHARACTER_SET_NAME FROM information_schema.schemata WHERE schema_name = 'shop-api'"),
        ]
    }

    func testMySQL80To84() throws {
        let o80 = try offer("mysql@8.0"), o84 = try offer("mysql@8.4")
        let s = try make(o80, engine: "mysql", port: try freePort(3399))
        mysql(s, """
        CREATE DATABASE `shop-api` CHARACTER SET utf8mb4;
        CREATE TABLE `shop-api`.orders (id INT AUTO_INCREMENT PRIMARY KEY, note VARCHAR(50), secret VARCHAR(50), total INT);
        SET SESSION cte_max_recursion_depth = 10000;
        INSERT INTO `shop-api`.orders (note, secret, total) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5000) SELECT CONCAT('order ', i), 'x', i FROM n;
        CREATE TABLE `shop-api`.log (id INT AUTO_INCREMENT PRIMARY KEY, what VARCHAR(50));
        CREATE VIEW `shop-api`.big AS SELECT id FROM `shop-api`.orders WHERE total > 4000;
        CREATE USER 'app'@'%' IDENTIFIED WITH caching_sha2_password BY 'app-Secret1';
        CREATE USER 'legacy'@'%' IDENTIFIED WITH mysql_native_password BY 'legacy-Secret1';
        CREATE USER 'reporter'@'localhost' IDENTIFIED BY 'rep-Secret1' ACCOUNT LOCK;
        GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON `shop-api`.* TO 'app'@'%';
        GRANT SELECT (id, note), UPDATE (note) ON `shop-api`.orders TO 'legacy'@'%';
        GRANT SELECT ON `shop-api`.big TO 'reporter'@'localhost';
        """)
        mysql(s, """
        USE `shop-api`;
        DELIMITER //
        CREATE DEFINER = 'app'@'%' FUNCTION order_total(n INT) RETURNS INT DETERMINISTIC READS SQL DATA BEGIN RETURN (SELECT total FROM orders WHERE id = n); END//
        CREATE PROCEDURE add_log(w VARCHAR(50)) BEGIN INSERT INTO log (what) VALUES (w); END//
        CREATE TRIGGER orders_log AFTER INSERT ON orders FOR EACH ROW BEGIN INSERT INTO log (what) VALUES ('new'); END//
        CREATE EVENT tidy ON SCHEDULE EVERY 1 DAY DISABLE DO DELETE FROM log WHERE id < 0//
        DELIMITER ;
        GRANT EXECUTE ON PROCEDURE `shop-api`.add_log TO 'reporter'@'localhost';
        GRANT EXECUTE ON FUNCTION `shop-api`.order_total TO 'legacy'@'%';
        """)
        let before = mysqlState(s)
        XCTAssertTrue(before[3].contains("legacy\t%\tmysql_native_password"), before[3])

        // MySQL 8.4 turns mysql_native_password off: refused up front, naming the account, and nothing changes.
        let files = try FileManager.default.contentsOfDirectory(atPath: OwnServers.dir(s)), saved = record(s)
        let refused = DBUpgrade.run(.init(server: record(s), target: o84), runner: runner)
        XCTAssertFalse(refused.ok)
        XCTAssertTrue(refused.error?.contains("'legacy'@'%'") == true, refused.error ?? "")
        XCTAssertTrue(refused.error?.contains("Nothing was changed") == true)
        XCTAssertEqual(record(s), saved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: OwnServers.dir(s)), files)
        XCTAssertTrue(runner.running(s))
        XCTAssertEqual(mysqlState(s), before)

        // Stopped, it's started to check its users and left stopped.
        XCTAssertNil(OwnServers.stop(s))
        let refusedStopped = DBUpgrade.run(.init(server: record(s), target: o84), runner: runner)
        XCTAssertTrue(refusedStopped.error?.contains("'legacy'@'%'") == true, refusedStopped.error ?? "")
        XCTAssertFalse(runner.running(s))
        XCTAssertEqual(record(s), saved)
        XCTAssertNil(OwnServers.start(s, wait: 90))

        mysql(s, "ALTER USER 'legacy'@'%' IDENTIFIED WITH caching_sha2_password BY 'legacy-Secret1'; CREATE TABLE `shop-api`.live (id INT AUTO_INCREMENT PRIMARY KEY, at DATETIME(6));")
        let switched = mysqlState(s)

        // An app writes all through the backup (each write waits while writes are paused); it stops when the server does.
        final class Writer: @unchecked Sendable { var on = true; var wrote = 0 }
        let w = Writer(), done = DispatchSemaphore(value: 0)
        let client = OwnServers.binaries(s) + "/bin/mysql", port = s.port
        DispatchQueue.global().async {
            while w.on {
                let p = Process(); p.executableURL = URL(fileURLWithPath: client)
                p.arguments = ["-h", "127.0.0.1", "-P", "\(port)", "-u", "app", "-papp-Secret1", "-e", "INSERT INTO `shop-api`.live (at) VALUES (NOW(6)), (NOW(6)), (NOW(6))"]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                try? p.run(); p.waitUntilExit()
                if p.terminationStatus == 0 { w.wrote += 3 }
            }
            done.signal()
        }
        while w.wrote < 30 { usleep(50_000) }
        let r = DBUpgrade.run(.init(server: record(s), target: o84), runner: runner) { step, _ in if step == .stop { w.on = false } }
        w.on = false; done.wait()
        XCTAssertTrue(r.ok, "\(r.failed.map(\.rawValue) ?? ""): \(r.error ?? "")")
        guard r.ok else { return }
        let n = record(s)
        XCTAssertEqual(n.formula, "mysql@8.4")
        XCTAssertEqual(n.name, "MySQL 8.4")
        XCTAssertTrue(mysql(n, "SELECT VERSION()").hasPrefix("8.4."))
        XCTAssertEqual(mysqlState(n), switched)
        let live = Int(mysql(n, "SELECT COUNT(*) FROM `shop-api`.live")) ?? -1
        XCTAssertGreaterThanOrEqual(live, 30)
        XCTAssertEqual(r.checks.first { $0.name == "shop-api" }?.rowsBefore["live"], live, "counted while writes were paused")
        XCTAssertTrue(FileManager.default.fileExists(atPath: OwnServers.dir(n) + "/data-" + o80.version))
        // The users sign in with their passwords, and their grants work.
        XCTAssertEqual(mysql(n, "SELECT COUNT(*) FROM `shop-api`.orders", user: "app", password: "app-Secret1"), "5000")
        XCTAssertEqual(mysql(n, "SELECT `shop-api`.order_total(10)", user: "legacy", password: "legacy-Secret1"), "10")
        XCTAssertEqual(mysql(n, "SELECT note FROM `shop-api`.orders WHERE id = 2", user: "legacy", password: "legacy-Secret1"), "order 2")
        _ = mysql(n, "SELECT secret FROM `shop-api`.orders LIMIT 1", user: "legacy", password: "legacy-Secret1", ok: false)
        XCTAssertTrue(mysql(n, "SELECT COUNT(*) FROM mysql.user WHERE user = 'root' AND host = '127.0.0.1'") == "1")

        // Roll back to 8.0 and its data.
        let rb = DBUpgrade.rollBack(n, runner: runner)
        XCTAssertNil(rb.error)
        XCTAssertTrue(mysql(rb.server, "SELECT VERSION()").hasPrefix("8.0."))
        XCTAssertEqual(mysqlState(rb.server), switched)
    }

    /// Roles, an all-powerful admin, and account settings, as people set them up.
    func testMySQLAwkwardThings() throws {
        let o80 = try offer("mysql@8.0"), o84 = try offer("mysql@8.4")
        let s = try make(o80, engine: "mysql", port: try freePort(3398))
        mysql(s, """
        CREATE DATABASE `Shop.Data`;
        CREATE TABLE `Shop.Data`.`we``ird` (id INT PRIMARY KEY);
        INSERT INTO `Shop.Data`.`we``ird` VALUES (1), (2), (3);
        CREATE ROLE 'zz_readers';
        GRANT SELECT ON `Shop.Data`.* TO 'zz_readers';
        CREATE USER 'aa_viewer'@'%' IDENTIFIED BY 'v$\\\\''"x1' PASSWORD EXPIRE INTERVAL 90 DAY FAILED_LOGIN_ATTEMPTS 4 PASSWORD_LOCK_TIME 2;
        GRANT 'zz_readers' TO 'aa_viewer'@'%';
        SET DEFAULT ROLE 'zz_readers' TO 'aa_viewer'@'%';
        CREATE USER 'admin'@'%' IDENTIFIED BY 'Admin-Secret1';
        GRANT ALL PRIVILEGES ON *.* TO 'admin'@'%' WITH GRANT OPTION;
        CREATE USER 'nopass'@'localhost';
        GRANT USAGE ON *.* TO 'nopass'@'localhost';
        """)
        let state = { (s: OwnServer) -> [String] in
            ["'aa_viewer'@'%'", "'zz_readers'@'%'", "'nopass'@'localhost'"].map { self.mysql(s, "SHOW GRANTS FOR \($0)") } + [
                self.mysql(s, "SHOW CREATE USER 'aa_viewer'@'%'").replacingOccurrences(of: #"AS '.*?' "#, with: "", options: .regularExpression),
                self.mysql(s, "SELECT COUNT(*) FROM `Shop.Data`.`we``ird`"),
                self.mysql(s, "SELECT user, host, plugin FROM mysql.user WHERE user IN ('aa_viewer', 'zz_readers', 'admin', 'nopass') ORDER BY 1"),
            ]
        }
        let before = state(s)
        let r = DBUpgrade.run(.init(server: record(s), target: o84), runner: runner)
        XCTAssertTrue(r.ok, "\(r.failed.map(\.rawValue) ?? ""): \(r.error ?? "")")
        guard r.ok else { return }
        let n = record(s)
        for (b, a) in zip(before, state(n)) { XCTAssertEqual(a, b) }
        XCTAssertEqual(mysql(n, "SELECT COUNT(*) FROM `Shop.Data`.`we``ird`", user: "aa_viewer", password: "v$\\'\"x1"), "3")
        XCTAssertEqual(mysql(n, "CREATE DATABASE made_by_admin; SELECT 1", user: "admin", password: "Admin-Secret1"), "1")
    }
}
