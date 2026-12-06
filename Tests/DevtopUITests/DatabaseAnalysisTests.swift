import XCTest
import Engine
@testable import DevtopUI

/// The notes on the Databases screen: what each project's .env expects against the servers there are.
@MainActor final class DatabaseAnalysisTests: XCTestCase {
    private let mb: UInt64 = 1_048_576
    private let mysql = DBServer(id: "m", name: "dev-mysql", type: "MySQL", version: "8.0", port: 3306, running: true, managed: true)
    private let postgres = DBServer(id: "p", name: "dev-postgres", type: "PostgreSQL", version: "17", port: 5432, running: false, managed: true)
    private let redis = DBServer(id: "r", name: "dev-redis", type: "Redis", version: "7", port: 6379, running: true, managed: true)
    private func texts(_ n: [ProjectAnalysis.Note]) -> [String] { n.map(\.text) }

    func testAllGood() {
        let usage = [ProjectDB(project: "shop", engine: "mysql", port: 3306, database: "shop")]
        XCTAssertEqual(texts(DatabaseAnalysis.notes(servers: [mysql], info: [:], usage: usage)), ["Every project's database is running, and no service has failed"])
    }

    func testProjectsOnAStoppedServer() {
        let usage = [ProjectDB(project: "blog", engine: "postgresql", port: 5432, database: "blog"),
                     ProjectDB(project: "web", engine: "postgresql", port: 5432, database: "web"),
                     ProjectDB(project: "admin", engine: "postgresql", port: 5432, database: "admin")]
        let n = DatabaseAnalysis.notes(servers: [mysql, postgres], info: [:], usage: usage)
        XCTAssertEqual(n.first?.text, "admin, blog and web use PostgreSQL on :5432, which is stopped")
        XCTAssertEqual(n.first?.tone, .warning)
    }

    func testOneNotePerPortWhenTwoToolsHaveAServer() {
        var brewPG = DBServer(id: "b", name: "postgresql@16", type: "PostgreSQL", version: "16", port: 5432, running: false, managed: true)
        brewPG.source = .homebrew
        let usage = [ProjectDB(project: "blog", engine: "postgresql", port: 5432, database: "blog")]
        XCTAssertEqual(texts(DatabaseAnalysis.notes(servers: [postgres, brewPG], info: [:], usage: usage)),
                       ["blog uses PostgreSQL on :5432, which is stopped (DBngin and Homebrew each have one)"])
        var running = brewPG; running.running = true
        XCTAssertEqual(texts(DatabaseAnalysis.notes(servers: [postgres, running], info: [:], usage: usage)), ["Every project's database is running, and no service has failed"])
    }

    func testProjectPointingAtNothing() {
        let usage = [ProjectDB(project: "legacy", engine: "mysql", port: 3307, database: "legacy")]
        let t = texts(DatabaseAnalysis.notes(servers: [mysql], info: [:], usage: usage))
        XCTAssertEqual(t, ["legacy expects MySQL on :3307, but none is set up there"])
    }

    func testMariaDBAnswersForMySQL() {
        let maria = DBServer(id: "x", name: "maria", type: "MariaDB", version: "11", port: 3306, running: true, managed: false)
        let usage = [ProjectDB(project: "shop", engine: "mysql", port: 3306, database: "shop")]
        XCTAssertEqual(texts(DatabaseAnalysis.notes(servers: [maria], info: [:], usage: usage)), ["Every project's database is running, and no service has failed"])
    }

    func testUnusedDatabasesAndConnections() {
        let dbs = ["shop", "old_copy", "shop_test_2023", "scratch", "mysql", "sys"].map { DBInfo.Database(name: $0, bytes: 10 * mb) }
        let info = ["m": DBInfo(databases: dbs, connections: 140)]
        let usage = [ProjectDB(project: "shop", engine: "mysql", port: 3306, database: "shop")]
        let t = texts(DatabaseAnalysis.notes(servers: [mysql], info: info, usage: usage))
        XCTAssertTrue(t.contains("MySQL has 140 open connections"), "\(t)")
        XCTAssertTrue(t.contains("3 databases on MySQL aren't named in any project's .env (30 MB)"), "\(t)")
        XCTAssertEqual(DatabaseAnalysis.unused(mysql, info["m"], usage).map(\.name), ["old_copy", "shop_test_2023", "scratch"])
        XCTAssertTrue(DatabaseAnalysis.unused(redis, DBInfo(databases: [.init(name: "db0", bytes: nil)]), []).isEmpty)
    }

    func testFailedServicesComeFirst() {
        let n = DatabaseAnalysis.notes(servers: [mysql], info: [:], usage: [],
                                       services: [BrewService(name: "nginx", status: "error", running: false, exitCode: 1), BrewService(name: "dnsmasq", status: "started", running: true)])
        XCTAssertEqual(n.map(\.text), ["nginx failed to start (exit 1); its log says why"])
        XCTAssertEqual(n.first?.tone, .critical)
    }

    func testLists() {
        XCTAssertEqual(DatabaseAnalysis.list(["a"]), "a")
        XCTAssertEqual(DatabaseAnalysis.list(["a", "b"]), "a and b")
        XCTAssertEqual(DatabaseAnalysis.list(["a", "b", "c"]), "a, b and c")
    }
}
