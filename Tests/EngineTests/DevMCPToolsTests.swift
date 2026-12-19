import XCTest
@testable import Engine

/// The MCP tools for working in a project: tests, dumps, health, jobs and databases. Made-up projects in a temporary
/// folder; Devtop's own files, the database servers and artisan are all stand-ins.
final class DevMCPToolsTests: XCTestCase {
    var dir = "", root = ""
    var env = DevtopTools.Env()
    var saved: (support: String, commands: String, results: String, tasks: String, runs: String)!
    var savedHooks: (servers: ([Proc]) -> [DBServer], names: (DBServer) -> [String]?, query: (DBServer, String, String) throws -> DBBrowser.Result, artisan: (String, String) -> String)!
    var stack: Stack!

    override func setUp() {
        dir = NSTemporaryDirectory() + "devmcp-\(UUID().uuidString.prefix(8))"
        root = dir + "/orchard"
        try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        saved = (Paths.support, TestFile.path, TestFile.resultsPath, TaskFile.path, TaskFile.runsPath)
        savedHooks = (DevtopTools.dbServers, DevtopTools.dbNames, DevtopTools.dbQuery, DevtopTools.artisan)
        Paths.support = dir + "/support"
        TestFile.path = dir + "/support/test-commands.json"; TestFile.resultsPath = dir + "/support/test-results.json"
        TaskFile.path = dir + "/support/tasks.json"; TaskFile.runsPath = dir + "/support/task-runs.json"
        DevtopTools.dbServers = { _ in [] }
        DevtopTools.dbNames = { _ in nil }
        DevtopTools.dbQuery = { _, _, _ in throw ToolFailure("no database in tests") }
        DevtopTools.artisan = { _, _ in "" }
        stack = Stack(root: root, parts: [StackPart(name: "web", command: "php artisan serve", port: 4100), StackPart(name: "queue", command: "php artisan queue:work")])
        let st = stack!, procsDir = dir
        env.stacks = { [st] }; env.procs = { [] }; env.routes = { [] }; env.registry = { nil }; env.running = { [] }
        env.problems = ProblemWatch(ProblemWatch.Sources(support: procsDir + "/watch"))
    }
    override func tearDown() {
        Paths.support = saved.support; TestFile.path = saved.commands; TestFile.resultsPath = saved.results
        TaskFile.path = saved.tasks; TaskFile.runsPath = saved.runs
        DevtopTools.dbServers = savedHooks.servers; DevtopTools.dbNames = savedHooks.names; DevtopTools.dbQuery = savedHooks.query; DevtopTools.artisan = savedHooks.artisan
        try? FileManager.default.removeItem(atPath: dir)
    }

    func tool(_ name: String) -> MCPTool { DevtopTools.devTools(env).first { $0.name == name }! }
    func run(_ name: String, _ args: [String: Any], call: MCPCall = MCPCall()) throws -> String { try tool(name).run(args, call) }
    func write(_ path: String, _ text: String, executable: Bool = false) {
        let p = root + "/" + path
        try! FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! text.write(toFile: p, atomically: true, encoding: .utf8)
        if executable { chmod(p, 0o755) }
    }

    func testOffersEachTool() {
        let tools = DevtopTools.devTools(env)
        XCTAssertEqual(tools.map(\.name), ["run_tests", "last_test_results", "read_dumps", "project_health", "list_jobs", "retry_failed_jobs", "list_databases", "query_database"])
        XCTAssertEqual(tools.filter(\.changes).map(\.name), ["retry_failed_jobs"])
        XCTAssertTrue(DevtopTools.all(env).contains { $0.name == "query_database" })
    }

    // MARK: Tests

    /// A stand-in for PHPUnit: writes a JUnit report with a passing and a failing test, honouring --filter. The failing
    /// one passes once a file called "fixed" exists.
    func fakePHPUnit() {
        write("phpunit", #"""
        #!/bin/sh
        report=""; filter=""
        while [ $# -gt 0 ]; do case "$1" in --log-junit) report="$2"; shift;; --filter) filter="$2"; shift;; esac; shift; done
        total='<testcase name="test_total" class="OrderTest" file="tests/OrderTest.php" line="5"/>'
        if [ -f fixed ]; then tax='<testcase name="test_tax" class="OrderTest" file="tests/OrderTest.php" line="12"/>'
        else tax='<testcase name="test_tax" class="OrderTest" file="tests/OrderTest.php" line="12"><failure type="x">Failed asserting that 5 matches expected 7.</failure></testcase>'; fi
        case "$filter" in *tax*) cases="$tax";; *total*) cases="$total";; "") cases="$total$tax";; *) cases="";; esac
        echo "<?xml version=\"1.0\"?><testsuites><testsuite name=\"all\">$cases</testsuite></testsuites>" > "$report"
        echo "ran $filter"
        case "$cases" in *failure*) exit 1;; esac
        exit 0
        """#, executable: true)
        write("tests/OrderTest.php", "<?php\n")
        TestFile.setCommand("./phpunit", root: root, folder: "")
    }

    func testRunsTestsAndListsFailures() throws {
        fakePHPUnit()
        let first = try run("run_tests", ["project": "orchard"])
        XCTAssertTrue(first.contains("orchard: FAILED — 1 passed, 1 failed"), first)
        XCTAssertTrue(first.contains("✗ OrderTest › test_tax"), first)
        XCTAssertTrue(first.contains("tests/OrderTest.php:12"), first)
        XCTAssertTrue(first.contains("Failed asserting that 5 matches expected 7."), first)
        XCTAssertEqual(TestFile.results()[root]?.report?.failed, 1)

        // A filter runs only matching tests and leaves the saved result alone.
        let filtered = try run("run_tests", ["folder": root, "filter": "total"])
        XCTAssertTrue(filtered.contains("PASSED — 1 passed"), filtered)
        XCTAssertTrue(filtered.contains("only tests matching \"total\""), filtered)
        XCTAssertEqual(TestFile.results()[root]?.report?.failed, 1)

        // Fixed: failed_only re-runs just the failure and counts it with the run before.
        write("fixed", "")
        let again = try run("run_tests", ["project": "orchard", "failed_only": true])
        XCTAssertTrue(again.contains("PASSED — 2 passed"), again)
        XCTAssertTrue(again.contains("--filter"), again)
        XCTAssertEqual(TestFile.results()[root]?.report?.failed, 0)
        XCTAssertTrue(try run("last_test_results", ["project": "orchard"]).contains("PASSED — 2 passed"))
        XCTAssertTrue(try run("run_tests", ["project": "orchard", "failed_only": true]).contains("no failures from the last run"))
        XCTAssertThrowsError(try run("run_tests", ["project": "orchard", "failed_only": true, "filter": "x"]))
    }

    func testRunnersThatCantPickTestsAndRunsThatFailToStart() throws {
        TestFile.setCommand("echo 'boom: config missing'; exit 3", root: root, folder: "")
        XCTAssertTrue(try run("run_tests", ["project": "orchard", "filter": "x"]).contains("can't run single tests"))
        let r = try run("run_tests", ["project": "orchard"])
        XCTAssertTrue(r.contains("FAILED"), r)
        XCTAssertTrue(r.contains("boom: config missing"), "its last output says why: \(r)")
    }

    func testNoTestsAndUnknownApps() throws {
        XCTAssertThrowsError(try run("run_tests", ["project": "orchard"])) { XCTAssertTrue($0.localizedDescription.contains("No tests found")) }
        fakePHPUnit()
        XCTAssertThrowsError(try run("run_tests", ["project": "orchard", "part": "mobile"])) { XCTAssertTrue($0.localizedDescription.contains("no app called mobile")) }
        XCTAssertTrue(try run("last_test_results", ["project": "orchard"]).contains("haven't been run"))
    }

    func testStopsAtTheTimeoutAndWhenCancelled() throws {
        TestFile.setCommand("sleep 30", root: root, folder: "")
        let t = Date()
        let r = try run("run_tests", ["project": "orchard", "timeout_seconds": 1])
        XCTAssertTrue(r.contains("stopped after 1 seconds"), r)
        XCTAssertLessThan(Date().timeIntervalSince(t), 10)

        let call = MCPCall()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { call.cancel() }
        XCTAssertThrowsError(try run("run_tests", ["project": "orchard"], call: call)) { XCTAssertEqual($0.localizedDescription, "Cancelled.") }
        XCTAssertNil(TestFile.results()[root], "a stopped run isn't saved")
    }

    // MARK: Dumps

    func testReadsTheLatestDumpsForAProject() throws {
        XCTAssertTrue(try run("read_dumps", ["project": "orchard"]).contains("No dumps caught from orchard"))
        try FileManager.default.createDirectory(atPath: PHPDev.folder, withIntermediateDirectories: true)
        func line(_ t: Double, _ text: String, _ file: String, uri: String? = nil) -> String {
            var o: [String: Any] = ["time": t, "text": text, "file": file, "line": 14]
            if let uri { o["method"] = "GET"; o["uri"] = uri }
            return String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
        }
        try ([line(100, "\"earliest-dump\"", root + "/app/Cart.php")].joined(separator: "\n") + "\n").write(toFile: PHPDev.dumpLogOlder, atomically: true, encoding: .utf8)
        try ([line(200, "array:1 [\n  \"id\" => 7\n]", root + "/app/Http/OrderController.php", uri: "http://orchard.test/orders?page=2"),
              line(300, "\"elsewhere\"", dir + "/lantern/index.php"), "{\"ready\":true}"].joined(separator: "\n") + "\n")
            .write(toFile: PHPDev.dumpLog, atomically: true, encoding: .utf8)
        let r = try run("read_dumps", ["project": "orchard"])
        XCTAssertFalse(r.contains("elsewhere"))
        XCTAssertTrue(r.contains("GET /orders\napp/Http/OrderController.php:14\narray:1 ["), r)
        XCTAssertLessThan(r.range(of: "OrderController")!.lowerBound, r.range(of: "earliest-dump")!.lowerBound, "newest first")
        XCTAssertTrue(try run("read_dumps", [:]).contains("elsewhere"))
        let one = try run("read_dumps", ["count": 1])
        XCTAssertTrue(one.contains("elsewhere")); XCTAssertFalse(one.contains("earliest-dump"))
    }

    // MARK: Health

    func testMigrationStatusFromArtisan() {
        let laravel11 = """
          Migration name .............................................. Batch / Status
          0001_01_01_000000_create_users_table ............................... [1] Ran
          2024_05_01_000000_create_orders_table ................................ Pending
        """
        let c = DevtopTools.migrationCheck(laravel11)
        XCTAssertFalse(c.ok); XCTAssertEqual(c.detail, "1 pending: 2024_05_01_000000_create_orders_table"); XCTAssertEqual(c.fix, .command("php artisan migrate"))
        XCTAssertTrue(DevtopTools.migrationCheck("  0001_01_01_000000_create_users_table .... [1] Ran\n").ok)
        let old = "+------+--------------------------------+-------+\n| Ran? | Migration | Batch |\n| Yes  | 2014_10_12_000000_create_users_table | 1 |\n| No   | 2020_01_01_000000_create_items_table |  |\n"
        XCTAssertEqual(DevtopTools.migrationCheck(old).detail, "1 pending: 2020_01_01_000000_create_items_table")
        XCTAssertEqual(DevtopTools.migrationCheck("\n   ERROR  Migration table not found.\n").detail, "None run yet")
        let down = DevtopTools.migrationCheck("\n   Illuminate\\Database\\QueryException\n\n  SQLSTATE[HY000] [2002] Connection refused (Connection: pgsql)\n")
        XCTAssertFalse(down.ok); XCTAssertTrue(down.detail.hasPrefix("Couldn't check: SQLSTATE[HY000] [2002]"))
    }

    func testHealthListsProblemsWithFixesAndNoSecrets() throws {
        write("artisan", "<?php\n")
        write("vendor/autoload.php", "<?php\n")
        write("package.json", "{\"name\":\"orchard\",\"devDependencies\":{\"vite\":\"8\"}}")
        write("resources/views/app.blade.php", "@vite('resources/js/app.js')")
        write(".env.example", "APP_KEY=\nKEY_A=\nKEY_B=\nDB_CONNECTION=pgsql\n")
        write(".env", "APP_KEY=\nKEY_A=1\nDB_CONNECTION=pgsql\nDB_PORT=5999\nDB_DATABASE=orchard_app\nDB_PASSWORD=supersecret\n")
        DevtopTools.dbServers = { _ in [DBServer(id: "t1", name: "PostgreSQL", type: "PostgreSQL", version: "16", port: 5999, running: true, managed: true)] }
        DevtopTools.dbNames = { _ in ["postgres", "other"] }
        env.connects = { $0 == 5999 } // the made-up server above accepts connections
        let asked = Box()
        DevtopTools.artisan = { _, args in asked.add(args); return args == "migrate:status" ? "  2024_05_01_000000_create_orders_table .... Pending\n" : "" }
        // Port 4100, saved for orchard's web part, held by another project's server.
        env.procs = { [Proc(key: .init(pid: 42, start: 1), ppid: 1, uid: 501, name: "node", label: "Vite dev", cwd: "/w/lantern", projectRoot: "/w/lantern",
                            listeners: [Listener(port: 4100, address: "127.0.0.1")])] }
        let r = try run("project_health", ["project": "orchard"])
        XCTAssertTrue(r.hasPrefix("orchard: "), r)
        XCTAssertTrue(r.contains("✗ .env: 1 setting from .env.example missing: KEY_B"), r)
        XCTAssertTrue(r.contains("Fix: add KEY_B to .env in the project folder"), r)
        XCTAssertTrue(r.contains("node_modules is missing"), r)
        XCTAssertTrue(r.contains("Fix: run `npm install` in the project folder"), r)
        XCTAssertTrue(r.contains("APP_KEY is empty"), r)
        XCTAssertTrue(r.contains("Database orchard_app: Not created on PostgreSQL :5999"), r)
        XCTAssertTrue(r.contains("Migrations: 1 pending"), r)
        XCTAssertTrue(r.contains("Port 4100: web needs it; Vite dev (PID 42) has it"), r)
        XCTAssertFalse(r.contains("supersecret"))
        XCTAssertEqual(asked.all, ["migrate:status"])
    }

    // MARK: Jobs

    func testListsLaravelJobsAndDevtopTasks() throws {
        write("artisan", "<?php\n"); write("vendor/autoload.php", "<?php\n")
        DevtopTools.artisan = { _, args in
            switch args {
            case "queue:failed": return "\n  2026-12-08 10:15:00 7c1e2f .......... redis@default App\\Jobs\\SendInvoice\n"
            case "schedule:list": return "  0 * * * *  php artisan orders:prune ........ Next Due: 15 minutes from now\n"
            default: return ""
            }
        }
        env.running = { [StackRunner.Started(root: self.root, part: "queue", pid: 9, start: 1, log: "")] }
        TaskFile.save([ScheduledTask(root: root, name: "Nightly export", command: "php artisan export", every: .daily(hour: 2, minute: 0))])
        let r = try run("list_jobs", ["project": "orchard"])
        XCTAssertTrue(r.contains("Queue worker: part queue, running"), r)
        XCTAssertTrue(r.contains("Scheduler: none."), r)
        XCTAssertTrue(r.contains("id 7c1e2f · App\\Jobs\\SendInvoice · redis@default"), r)
        XCTAssertTrue(r.contains("0 * * * *  orders:prune · next 15 minutes from now"), r)
        XCTAssertTrue(r.contains("Nightly export: Daily at 02:00"), r)
    }

    func testRetriesFailedJobs() throws {
        XCTAssertThrowsError(try run("retry_failed_jobs", ["project": "orchard"])) { XCTAssertTrue($0.localizedDescription.contains("isn't a Laravel app")) }
        write("artisan", "<?php\n")
        let asked = Box()
        DevtopTools.artisan = { _, args in asked.add(args); return "" }
        XCTAssertEqual(try run("retry_failed_jobs", ["project": "orchard", "id": "7c1e2f"]), "Sent job 7c1e2f back to the queue.")
        _ = try run("retry_failed_jobs", ["project": "orchard"])
        XCTAssertEqual(asked.all, ["queue:retry 7c1e2f", "queue:retry all"])
        XCTAssertThrowsError(try run("retry_failed_jobs", ["project": "orchard", "id": "1; rm -rf /"]))
    }

    // MARK: Databases

    func testListsDatabasesWithoutPasswords() throws {
        XCTAssertTrue(try run("list_databases", ["project": "orchard"]).contains("don't name a database"))
        write(".env", "DB_CONNECTION=mysql\nDB_PORT=3999\nDB_DATABASE=orchard_app\nDB_PASSWORD=supersecret\nREDIS_PORT=6999\n")
        DevtopTools.dbServers = { _ in [DBServer(id: "t2", name: "MySQL", type: "MySQL", version: "8.4", port: 3999, running: true, managed: true)] }
        DevtopTools.dbNames = { _ in ["orchard_app"] }
        let r = try run("list_databases", ["project": "orchard"])
        XCTAssertTrue(r.contains("orchard_app (mysql) on :3999 — MySQL 8.4 (DBngin), running · exists; query it with query_database"), r)
        XCTAssertTrue(r.contains("redis on :6999 — no redis server set up on that port"), r)
        XCTAssertFalse(r.contains("supersecret"))
    }

    func testQueriesReadOnlyAndCapsRows() throws {
        write(".env", "DB_CONNECTION=pgsql\nDB_PORT=5999\nDB_DATABASE=orchard_app\n")
        for sql in ["DELETE FROM users", "SELECT 1; DROP TABLE users", "UPDATE users SET name = 'x'", "SELECT pg_sleep(10)", "select * from users -- hi"] {
            XCTAssertThrowsError(try run("query_database", ["project": "orchard", "sql": sql]), sql)
        }
        XCTAssertThrowsError(try run("query_database", ["project": "orchard", "sql": "SELECT 1"])) { XCTAssertTrue($0.localizedDescription.contains("No postgresql server"), $0.localizedDescription) }
        let server = DBServer(id: "t3", name: "PostgreSQL", type: "PostgreSQL", version: "16", port: 5999, running: false, managed: true)
        DevtopTools.dbServers = { _ in [server] }
        XCTAssertThrowsError(try run("query_database", ["project": "orchard", "sql": "SELECT 1"])) { XCTAssertTrue($0.localizedDescription.contains("isn't running")) }
        var up = server; up.running = true
        DevtopTools.dbServers = { _ in [up] }
        let seen = Box()
        DevtopTools.dbQuery = { _, db, sql in
            seen.add(db + ": " + sql)
            return DBBrowser.Result(columns: ["id", "note"], rows: [["1", nil], ["2", "two\nlines"], ["3", "c"]])
        }
        let r = try run("query_database", ["project": "orchard", "sql": "SELECT id, note FROM notes", "limit": 2])
        XCTAssertEqual(r, "id | note\n1 | NULL\n2 | two\\nlines\nShowing the first 2 rows; there are more. Add a WHERE or LIMIT to narrow it.")
        XCTAssertEqual(seen.all, ["orchard_app: SELECT id, note FROM notes"])
        XCTAssertTrue(try run("query_database", ["project": "orchard", "sql": "SELECT 1"]).hasSuffix("3 rows from orchard_app on PostgreSQL :5999."))
        XCTAssertThrowsError(try run("query_database", ["project": "orchard", "sql": "SELECT 1", "database": "other"])) { XCTAssertTrue($0.localizedDescription.contains("Its databases: orchard_app")) }
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var items: [String] = []
        func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }
}
